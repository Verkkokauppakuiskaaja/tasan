import Foundation
import TasanCore
import UIKit

/*
 * "Kuvasta tapahtumaksi": Apple Vision reads the text on the phone,
 * and only that text goes to Tasan!'s own Cloudflare Worker
 * (Worker/), which asks Claude for the events in it, the family
 * area and what to prepare. The photo itself never leaves the phone.
 */
struct ImportedEvent: Identifiable, Equatable {
  let id = UUID()
  var title: String
  var start: Date?
  var end: Date?
  var isAllDay: Bool
  var location: String?
  var notes: String?
  /// Claude's guess of the family area; nil when it fits none.
  var areaKind: AreaKind?
  /// What to do or bring beforehand, when the source says so.
  var preparation: String?
  var isComplete: Bool
  /// Whose event it is, as the note names them ("Eetu"), or "@me".
  var person: String? = nil
  /// From a photo, rather than a spoken or typed note.
  var fromPhoto = true
}

/// A to-do found in a photo or a spoken note ("Kuvasta tehtävä", "Sano se").
struct ImportedTask: Identifiable, Equatable {
  let id = UUID()
  var title: String
  var dueDay: Day?
  var dueMinutes: Int?
  var notes: String?
  var areaKind: AreaKind?
  /// Who should do it, as the note names them ("Eetu"), or "@me".
  var person: String?
  var fromPhoto: Bool
}

/// Something lasting a spoken note asked Tasan! to remember ("Eetu on allerginen pähkinöille").
struct ImportedFact: Identifiable, Equatable {
  let id = UUID()
  var kind: MemoryKind
  var text: String
  /// Who it is about, as the note names them.
  var person: String?
}

/// Everything found in one photo or spoken note.
struct CapturedItems: Equatable {
  var events: [ImportedEvent] = []
  var tasks: [ImportedTask] = []
  var shopping: [String] = []
  var facts: [ImportedFact] = []

  var isEmpty: Bool { events.isEmpty && tasks.isEmpty && shopping.isEmpty && facts.isEmpty }
  var count: Int { events.count + tasks.count + shopping.count + facts.count }
}

/// Where a spoken or photographed note comes from, as the service is told.
enum CaptureSource: String {
  case voice
  case photo
  case text
}

/// The people a note names, matched to the family on the phone: an adult does the task, a child is who it is about.
struct CapturedPeople: Equatable {
  var responsibleID: UUID?
  var subjectID: UUID?

  init(responsibleID: UUID? = nil, subjectID: UUID? = nil) {
    self.responsibleID = responsibleID
    self.subjectID = subjectID
  }

  init(person: String?, in state: FamilyState, meID: UUID?) {
    if person == "@me" {
      self.init(responsibleID: meID)
      return
    }
    guard let member = state.member(matchingName: person) else {
      self.init()
      return
    }
    if member.role.canTakeResponsibility && member.role.isAdult {
      self.init(responsibleID: member.id)
    } else {
      self.init(subjectID: member.id)
    }
  }
}

/// A homework assignment or exam read from the school-home app, before the user checks it.
struct ImportedHomework: Identifiable, Equatable {
  let id = UUID()
  var kind: HomeworkKind
  var subject: String?
  var text: String
  var assignedDay: Day?
  /// nil when the source did not say; the app then picks the next school day.
  var dueDay: Day?
}

/// "Läksyapu": what the task asks, how to help, and for an exam a revision plan and practice questions.
struct HomeworkHelp: Decodable, Equatable {
  struct Step: Decodable, Equatable, Hashable {
    /// 0 = today.
    let dayOffset: Int
    let task: String
  }

  let summary: String
  let parentTips: [String]
  let studyPlan: [Step]
  let practiceQuestions: [String]
}

final class EventExtractionService {
  /*
   * Host and key come from Config/Tasan.xcconfig through Info.plist.
   * The key ships inside the app, so it is a speed bump against
   * bots, not a secret.
   */
  private static func endpoint(_ path: String) -> URL? {
    guard let host = infoValue("TASAN_AI_HOST") else { return nil }
    return URL(string: "https://\(host)/\(path)")
  }

  private static let appKey = infoValue("TASAN_AI_KEY")

  private static func infoValue(_ key: String) -> String? {
    let value = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return value.isEmpty || value.hasPrefix("$(") ? nil : value
  }

  private let ocr = OCRService()
  private let session: URLSession = {
    let configuration = URLSessionConfiguration.default
    configuration.timeoutIntervalForRequest = 60
    configuration.timeoutIntervalForResource = 75
    configuration.waitsForConnectivity = true
    return URLSession(configuration: configuration)
  }()

  func events(in image: UIImage) async throws -> [ImportedEvent] {
    let context = DeviceContext.current
    let text = try await ocr.extractText(from: image, preferredLanguages: context.preferredOCRLanguages)
    return try await events(inText: text, context: context)
  }

  func events(inText text: String, context: DeviceContext = .current) async throws -> [ImportedEvent] {
    let data = try await post("extract-event", text: text, context: context)
    let decoded = try JSONDecoder().decode(Response.self, from: data)
    let events = decoded.events ?? decoded.event.map { [$0] } ?? []
    guard !events.isEmpty else { throw ExtractionError.noEvents }

    return events.map { event in
      let start = Self.parse(event.startDate)
      let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return ImportedEvent(
        title: title,
        start: start,
        end: Self.parse(event.endDate),
        isAllDay: event.isAllDay ?? false,
        location: event.location,
        notes: event.notes,
        areaKind: event.areaKind.flatMap(AreaKind.init(rawValue:)),
        preparation: event.preparation,
        isComplete: event.status == "ready" && start != nil && !title.isEmpty
      )
    }
  }

  // MARK: Notes and photos

  /*
   * "Kuvasta tapahtuma tai tehtävä": the photo's text goes to the
   * event reader and, at the same time, to the reader for to-dos
   * and shopping, which is told to leave the events alone. An old
   * service without the second reader still gives the events.
   */
  func capture(in image: UIImage) async throws -> CapturedItems {
    let context = DeviceContext.current
    let text = try await ocr.extractText(from: image, preferredLanguages: context.preferredOCRLanguages)

    async let eventsResult: Result<[ImportedEvent], Error> = Self.result { try await self.events(inText: text, context: context) }
    async let itemsResult: Result<CapturedItems, Error> = Self.result {
      try await self.items(inText: text, source: .photo, kinds: ["tasks", "shopping"], context: context)
    }

    var found = CapturedItems()
    var firstError: Error?
    switch await eventsResult {
    case let .success(events): found.events = events
    case let .failure(error): if !Self.meansNothingFound(error) { firstError = error }
    }
    switch await itemsResult {
    case let .success(items):
      found.tasks = items.tasks
      found.shopping = items.shopping
    case let .failure(error):
      if !Self.meansNothingFound(error), firstError == nil { firstError = error }
    }
    if found.isEmpty {
      throw firstError ?? ExtractionError.nothingFound
    }
    return found
  }

  /// "Sano se": a spoken or typed note becomes events, to-dos and shopping items in one go.
  func items(
    inText text: String,
    source: CaptureSource,
    kinds: [String] = ["events", "tasks", "shopping", "facts"],
    context: DeviceContext = .current
  ) async throws -> CapturedItems {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw ExtractionError.noText }
    guard trimmed.count <= 10_000 else { throw ExtractionError.tooLong }
    let data: Data
    do {
      data = try await send(
        "extract-items",
        body: ItemsRequest(ocrText: trimmed, deviceContext: context, source: source.rawValue, kinds: kinds)
      )
    } catch ExtractionError.serviceUnavailable where kinds.contains("facts") {
      // A service from before "Perheen muisti" refuses facts; ask it for the rest.
      return try await items(inText: text, source: source, kinds: kinds.filter { $0 != "facts" }, context: context)
    }
    let decoded = try JSONDecoder().decode(ItemsResponse.self, from: data)
    let fromPhoto = source == .photo
    let timeZone = TimeZone(identifier: context.timeZoneIdentifier) ?? .current

    let events = (decoded.events ?? []).map { event -> ImportedEvent in
      let day = event.date.flatMap(Day.init(isoString:))
      let startMinutes = event.startTime.flatMap(Self.minutes)
      let endMinutes = event.endTime.flatMap(Self.minutes)
      let start = day.map { Self.date($0, minutes: startMinutes ?? 0, timeZone: timeZone) }
      let end = day.flatMap { day in endMinutes.map { Self.date(day, minutes: $0, timeZone: timeZone) } }
      return ImportedEvent(
        title: event.title,
        start: start,
        end: end,
        isAllDay: startMinutes == nil,
        location: event.location,
        notes: event.notes,
        areaKind: event.areaKind.flatMap(AreaKind.init(rawValue:)),
        preparation: event.preparation,
        isComplete: day != nil,
        person: event.person,
        fromPhoto: fromPhoto
      )
    }
    let tasks = (decoded.tasks ?? []).map { task in
      ImportedTask(
        title: task.title,
        dueDay: task.dueDate.flatMap(Day.init(isoString:)),
        dueMinutes: task.dueTime.flatMap(Self.minutes),
        notes: task.notes,
        areaKind: task.areaKind.flatMap(AreaKind.init(rawValue:)),
        person: task.person,
        fromPhoto: fromPhoto
      )
    }
    let facts = (decoded.facts ?? []).compactMap { fact -> ImportedFact? in
      let text = fact.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { return nil }
      return ImportedFact(kind: MemoryKind(rawValue: fact.kind) ?? .other, text: text, person: fact.person)
    }
    return CapturedItems(events: events, tasks: tasks, shopping: decoded.shopping ?? [], facts: facts)
  }

  // MARK: Timetable

  /*
   * "Lukujärjestys kuvasta": the text of the picture goes with each
   * line's position, so the service can put the grid back together.
   * An empty list means the picture was not a timetable.
   */
  func timetable(in image: UIImage) async throws -> [Lesson] {
    let context = DeviceContext.current
    let text = try await ocr.extractPositionedText(from: image, preferredLanguages: context.preferredOCRLanguages)
    guard text.count <= 10_000 else { throw ExtractionError.tooLong }
    let data = try await send("extract-timetable", body: Request(ocrText: text, deviceContext: context))
    let decoded = try JSONDecoder().decode(TimetableResponse.self, from: data)
    return (decoded.lessons ?? []).compactMap { lesson in
      let subject = lesson.subject.trimmingCharacters(in: .whitespacesAndNewlines)
      guard (1...7).contains(lesson.weekday), !subject.isEmpty else { return nil }
      return Lesson(
        weekday: lesson.weekday,
        startMinutes: lesson.startTime.flatMap(Self.minutes),
        endMinutes: lesson.endTime.flatMap(Self.minutes),
        subject: subject,
        room: lesson.room
      )
    }
  }

  private static func result<T>(_ work: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await work()) } catch { return .failure(error) }
  }

  /// The event reader answers an error when a photo has no event; with tasks found that is no failure.
  private static func meansNothingFound(_ error: Error) -> Bool {
    switch error as? ExtractionError {
    case .noEvents?, .nothingFound?, .notSupported?, .serviceUnavailable?: return true
    default: return false
    }
  }

  /// "14:30" → 870.
  static func minutes(_ time: String) -> Int? {
    let parts = time.split(separator: ":").compactMap { Int($0) }
    guard parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
    return parts[0] * 60 + parts[1]
  }

  private static func date(_ day: Day, minutes: Int, timeZone: TimeZone) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return day.date(minutes: minutes, calendar: calendar)
  }

  private struct ItemsRequest: Encodable {
    let ocrText: String
    let deviceContext: DeviceContext
    let source: String
    let kinds: [String]
  }

  private struct ItemsResponse: Decodable {
    struct Event: Decodable {
      let title: String
      let date: String?
      let startTime: String?
      let endTime: String?
      let location: String?
      let notes: String?
      let areaKind: String?
      let preparation: String?
      let person: String?
    }

    struct TaskItem: Decodable {
      let title: String
      let dueDate: String?
      let dueTime: String?
      let notes: String?
      let areaKind: String?
      let person: String?
    }

    struct Fact: Decodable {
      let kind: String
      let text: String
      let person: String?
    }

    let events: [Event]?
    let tasks: [TaskItem]?
    let shopping: [String]?
    let facts: [Fact]?
  }

  private struct TimetableResponse: Decodable {
    struct Item: Decodable {
      let weekday: Int
      let startTime: String?
      let endTime: String?
      let subject: String
      let room: String?
    }

    let lessons: [Item]?
  }

  // MARK: Homework

  /// Homework and exams in a screenshot of the school-home app. An empty list means the text had nothing to do.
  func homework(in image: UIImage) async throws -> [ImportedHomework] {
    let context = DeviceContext.current
    let text = try await ocr.extractText(from: image, preferredLanguages: context.preferredOCRLanguages)
    return try await homework(inText: text, context: context)
  }

  func homework(inText text: String, context: DeviceContext = .current) async throws -> [ImportedHomework] {
    let data = try await post("extract-homework", text: text, context: context)
    let decoded = try JSONDecoder().decode(HomeworkResponse.self, from: data)
    return (decoded.items ?? []).compactMap { item in
      let description = item.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      guard !description.isEmpty else { return nil }
      return ImportedHomework(
        kind: item.kind.flatMap(HomeworkKind.init(rawValue:)) ?? .homework,
        subject: item.subject,
        text: description,
        assignedDay: item.assignedDate.flatMap(Day.init(isoString:)),
        dueDay: item.dueDate.flatMap(Day.init(isoString:))
      )
    }
  }

  // MARK: Homework help

  /// "Läksyapu" for the parent. Sends the subject, the task, the grade and the days left; no names.
  func help(for item: Homework, grade: Int?, today: Day = .today()) async throws -> HomeworkHelp {
    let request = HelpRequest(
      homework: HelpRequest.Item(
        kind: item.kind.rawValue,
        subject: item.subject,
        text: item.text,
        daysLeft: max(0, today.days(until: item.dueDay)),
        grade: grade
      ),
      deviceContext: .current
    )
    let data = try await send("homework-help", body: request)
    guard let help = try JSONDecoder().decode(HelpResponse.self, from: data).help else { throw ExtractionError.invalidResponse }
    return help
  }

  private struct HelpRequest: Encodable {
    struct Item: Encodable {
      let kind: String
      let subject: String?
      let text: String
      let daysLeft: Int
      let grade: Int?
    }

    let homework: Item
    let deviceContext: DeviceContext
  }

  private struct HelpResponse: Decodable {
    let help: HomeworkHelp?
  }

  // MARK: Service call

  private func post(_ path: String, text: String, context: DeviceContext) async throws -> Data {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw ExtractionError.noText }
    guard trimmed.count <= 10_000 else { throw ExtractionError.tooLong }
    return try await send(path, body: Request(ocrText: trimmed, deviceContext: context))
  }

  private func send(_ path: String, body: some Encodable) async throws -> Data {
    guard let endpoint = Self.endpoint(path), let appKey = Self.appKey else { throw ExtractionError.notConfigured }

    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue(appKey, forHTTPHeaderField: "X-Tasan-Key")
    request.httpBody = try JSONEncoder().encode(body)

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch let error as URLError where error.code == .timedOut {
      throw ExtractionError.timedOut
    } catch is URLError {
      throw ExtractionError.network
    }

    guard let http = response as? HTTPURLResponse else { throw ExtractionError.invalidResponse }
    switch http.statusCode {
    case 200...299: return data
    case 429: throw ExtractionError.busy
    case 413: throw ExtractionError.tooLong
    case 404: throw ExtractionError.notSupported
    default: throw ExtractionError.serviceUnavailable
    }
  }

  private static func parse(_ value: String?) -> Date? {
    guard let value, !value.isEmpty else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: value) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: value)
  }

  private struct Request: Encodable {
    let ocrText: String
    let deviceContext: DeviceContext
  }

  private struct Response: Decodable {
    let ok: Bool?
    let event: Event?
    let events: [Event]?
  }

  private struct HomeworkResponse: Decodable {
    let items: [HomeworkItem]?
  }

  private struct HomeworkItem: Decodable {
    let kind: String?
    let subject: String?
    let description: String?
    let assignedDate: String?
    let dueDate: String?
  }

  private struct Event: Decodable {
    let status: String?
    let title: String?
    let startDate: String?
    let endDate: String?
    let isAllDay: Bool?
    let location: String?
    let notes: String?
    let areaKind: String?
    let preparation: String?
  }
}

enum ExtractionError: LocalizedError {
  case noText
  case tooLong
  case noEvents
  case network
  case timedOut
  case busy
  case serviceUnavailable
  case invalidResponse
  case notConfigured
  case nothingFound
  case notSupported

  var errorDescription: String? {
    switch self {
    case .noText: return String(localized: "Kuvasta ei löytynyt luettavaa tekstiä.")
    case .tooLong: return String(localized: "Kuvassa on liikaa tekstiä. Rajaa kuva tapahtuman kohtaan.")
    case .noEvents: return String(localized: "Kuvasta ei löytynyt tapahtumaa. Voit lisätä sen käsin.")
    case .network: return String(localized: "Palveluun ei saatu yhteyttä. Tarkista verkkoyhteys.")
    case .timedOut: return String(localized: "Lukeminen kesti liian kauan. Yritä uudelleen.")
    case .busy: return String(localized: "Palvelu on ruuhkainen. Odota hetki ja yritä uudelleen.")
    case .serviceUnavailable: return String(localized: "Palvelu ei ole juuri nyt käytettävissä.")
    case .invalidResponse: return String(localized: "Palvelu palautti odottamattoman vastauksen.")
    case .notConfigured: return String(localized: "Kuvasta tapahtumaksi -palvelua ei ole määritetty tähän versioon (TASAN_AI_HOST puuttuu).")
    case .nothingFound: return String(localized: "Tapahtumia, tehtäviä tai ostoksia ei löytynyt. Voit lisätä ne käsin.")
    case .notSupported: return String(localized: "Tasan!-palvelu ei vielä osaa tätä. Palvelu pitää päivittää.")
    }
  }
}
