import Foundation
import TasanCore

/*
 * "Ennakoiva Tasan!": the coming events this adult looks after go
 * to Tasan!'s own Worker (/suggest-prep) with the family's memory
 * and the tasks already around them, and come back as a few
 * preparation ideas. Children go as "Lapsi 1" with age and sizes,
 * and their names are replaced in memory facts, so no child's name
 * leaves the phone. Same host and key as photo import.
 */
struct PrepIdea: Equatable {
  var taskID: UUID
  var title: String
  var detail: String?
  var daysBefore: Int
  var reason: String?
}

final class ProactiveService {
  private static let endpoint: URL? = {
    guard let host = infoValue("TASAN_AI_HOST") else { return nil }
    return URL(string: "https://\(host)/suggest-prep")
  }()

  private static let appKey = infoValue("TASAN_AI_KEY")

  private static func infoValue(_ key: String) -> String? {
    let value = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return value.isEmpty || value.hasPrefix("$(") ? nil : value
  }

  static var isAvailable: Bool { endpoint != nil && appKey != nil }

  private let session: URLSession = {
    let configuration = URLSessionConfiguration.default
    configuration.timeoutIntervalForRequest = 55
    configuration.timeoutIntervalForResource = 70
    return URLSession(configuration: configuration)
  }()

  func ideas(for events: [FamilyTask], state: FamilyState, today: Day) async throws -> [PrepIdea] {
    guard let endpoint = Self.endpoint, let appKey = Self.appKey else { throw ExtractionError.notConfigured }
    guard !events.isEmpty else { return [] }
    let labels = MemoryContext(state: state)

    let first = events.compactMap(\.eventDay).min() ?? today
    let last = events.compactMap(\.eventDay).max() ?? today
    let existing = state.tasks
      .filter { task in
        guard task.status != .skipped, let day = task.actionDay else { return false }
        return day >= today && day <= last && (day >= first.adding(days: -30) || task.parentTaskID != nil)
      }
      .map { labels.anonymized(state.displayTitle(of: $0)) }

    let body = Request(
      language: AppLanguage.current,
      today: today.description,
      events: events.map { task in
        let child = state.member(task.subjectMemberID).flatMap { member -> Request.Child? in
          guard !member.role.isAdult else { return nil }
          return Request.Child(
            label: labels.label(for: member.id) ?? "",
            age: member.birthday.map { birthday in
              let age = today.year - birthday.year
              return (today.month, today.day) < (birthday.month, birthday.day) ? age - 1 : age
            },
            clothingSize: member.clothingSize,
            shoeSize: member.shoeSize,
            schoolClass: member.schoolClass
          )
        }
        return Request.Event(
          id: task.id.uuidString,
          title: labels.anonymized(state.displayTitle(of: task)),
          date: task.eventDay?.description ?? "",
          time: task.eventMinutes.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) },
          daysLeft: today.days(until: task.eventDay ?? today),
          area: state.area(task.areaID)?.displayName,
          location: task.location,
          notes: state.displayNotes(of: task).map(labels.anonymized),
          child: child
        )
      },
      memory: labels.memory(about: nil),
      existing: Array(existing.prefix(60))
    )

    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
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
    case 200...299: break
    case 404: throw ExtractionError.notSupported
    case 429: throw ExtractionError.busy
    default: throw ExtractionError.serviceUnavailable
    }

    let decoded = try JSONDecoder().decode(Response.self, from: data)
    return decoded.suggestions.compactMap { item in
      guard let id = UUID(uuidString: item.eventId) else { return nil }
      return PrepIdea(
        taskID: id,
        title: labels.restored(item.title),
        detail: item.detail.map(labels.restored),
        daysBefore: item.daysBefore,
        reason: item.reason.map(labels.restored)
      )
    }
  }

  private struct Request: Encodable {
    struct Child: Encodable {
      let label: String
      let age: Int?
      let clothingSize: String?
      let shoeSize: String?
      let schoolClass: String?
    }

    struct Event: Encodable {
      let id: String
      let title: String
      let date: String
      let time: String?
      let daysLeft: Int
      let area: String?
      let location: String?
      let notes: String?
      let child: Child?
    }

    let language: String
    let today: String
    let events: [Event]
    let memory: [MemoryContext.Fact]
    let existing: [String]
  }

  private struct Response: Decodable {
    struct Item: Decodable {
      let eventId: String
      let title: String
      let detail: String?
      let daysBefore: Int
      let reason: String?
    }

    let suggestions: [Item]
  }
}

/*
 * The family's memory as it goes to the AI service: kept facts
 * only, with each child's name swapped for "Lapsi 1", "Lapsi 2"…
 * and swapped back in what comes back.
 */
struct MemoryContext {
  struct Fact: Encodable {
    let kind: String
    let about: String?
    let text: String
  }

  let state: FamilyState
  private let labels: [UUID: String]

  init(state: FamilyState) {
    self.state = state
    var labels: [UUID: String] = [:]
    for (index, child) in state.children.enumerated() {
      labels[child.id] = String(localized: "Lapsi \(index + 1)")
    }
    self.labels = labels
  }

  func label(for memberID: UUID) -> String? { labels[memberID] }

  /// A child's name, in any of its Finnish case forms that start with the name, becomes its label.
  func anonymized(_ text: String) -> String {
    var result = text
    for child in state.children {
      guard let label = labels[child.id], !child.name.isEmpty else { continue }
      result = result.replacingOccurrences(of: child.name, with: label, options: [.caseInsensitive])
    }
    return result
  }

  func restored(_ text: String) -> String {
    var result = text
    // Longest labels first, so "Lapsi 1" does not eat the start of "Lapsi 10".
    for child in state.children.sorted(by: { (labels[$0.id]?.count ?? 0) > (labels[$1.id]?.count ?? 0) }) {
      guard let label = labels[child.id] else { continue }
      result = result.replacingOccurrences(of: label, with: child.name)
    }
    return result
  }

  /// Kept facts, about everyone or about the given members. With `named`, people keep their names.
  func memory(about memberIDs: [UUID]?, named: Bool = false) -> [Fact] {
    state.keptMemory(about: memberIDs).prefix(40).map { fact in
      let about = fact.memberIDs.map { id in
        if named { return state.member(id)?.name ?? "" }
        return labels[id] ?? (state.member(id)?.role.isAdult == true ? String(localized: "aikuinen") : "")
      }
        .filter { !$0.isEmpty }
        .joined(separator: ", ")
      let text = fact.displayText(in: state, time: DateText.time(minutes:))
      return Fact(kind: fact.kind.rawValue, about: about.isEmpty ? nil : about, text: named ? text : anonymized(text))
    }
  }

  /// One line per fact with names, for "Pilko askeliin", which already names the child.
  func lines(about memberIDs: [UUID]?) -> [String] {
    memory(about: memberIDs, named: true).map { fact in
      [fact.about, fact.text].compactMap { $0 }.joined(separator: ": ")
    }
  }
}
