import Foundation

/*
 * "Perheen muisti": what Tasan! knows about this family that does
 * not belong to any one task. Routines ("Eetun musiikkitunti
 * tiistaisin 16.00"), preferences ("Liisa ei pidä villasta") and
 * diets ("Eetu: pähkinäallergia").
 *
 * Adults write facts themselves or say them in "Sano se". Tasan!
 * also learns: a task or a subscribed calendar event that comes
 * back on the same weekday at least three weeks becomes a routine,
 * and a diet word that keeps coming back in the shopping becomes a
 * diet. Learned facts are only suggestions until an adult keeps
 * them, and a fact an adult turned down is kept as dismissed so it
 * is never suggested again.
 *
 * Each fact is its own record, so two phones adding facts at the
 * same time never overwrite each other.
 */

public enum MemoryKind: String, Codable, CaseIterable, Sendable {
  case routine
  case preference
  case diet
  case other

  public var finnishTitle: String {
    switch self {
    case .routine: return "Rutiinit"
    case .preference: return "Mieltymykset"
    case .diet: return "Ruokavaliot ja allergiat"
    case .other: return "Muuta muistettavaa"
    }
  }

  public var title: String { CoreText.text(finnishTitle) }

  public var symbolName: String {
    switch self {
    case .routine: return "arrow.triangle.2.circlepath"
    case .preference: return "heart.fill"
    case .diet: return "fork.knife"
    case .other: return "lightbulb.fill"
    }
  }
}

public enum MemoryOrigin: String, Codable, Sendable {
  /// Written in "Perheen muisti".
  case manual
  /// Said in "Sano se".
  case voice
  /// Noticed by Tasan! from tasks, calendars or shopping.
  case learned
}

public enum MemoryStatus: String, Codable, Sendable {
  /// Learned, waiting for an adult to keep or turn it down.
  case suggested
  case confirmed
  /// Turned down: kept so the same thing is not suggested again.
  case dismissed
}

/// A weekly event Tasan! has seen come back.
public struct RoutinePattern: Codable, Equatable, Sendable {
  public var title: String
  /// ISO weekday, 1 = Monday.
  public var weekday: Int
  /// Usual start, minutes after midnight; nil = all-day or varies.
  public var minutes: Int?
  public var durationMinutes: Int?
  public var subjectMemberID: UUID?
  /// The adult who has looked after it most often.
  public var usualResponsibleID: UUID?
  /// Weeks it was seen in, when it was learned.
  public var weeks: Int

  public init(
    title: String,
    weekday: Int,
    minutes: Int? = nil,
    durationMinutes: Int? = nil,
    subjectMemberID: UUID? = nil,
    usualResponsibleID: UUID? = nil,
    weeks: Int
  ) {
    self.title = title
    self.weekday = weekday
    self.minutes = minutes
    self.durationMinutes = durationMinutes
    self.subjectMemberID = subjectMemberID
    self.usualResponsibleID = usualResponsibleID
    self.weeks = weeks
  }
}

public struct MemoryFact: FamilyRecord {
  public static let recordType = "MemoryFact"

  public var id: UUID
  public var kind: MemoryKind
  /// The fact as written or said. Learned facts store a Finnish text and are shown from `routine` / `learnedValue`.
  public var text: String
  /// Who the fact is about; empty = the whole family.
  public var memberIDs: [UUID]
  public var origin: MemoryOrigin
  public var status: MemoryStatus
  /// "routine|<title>|<weekday>|<member>" or "diet|<word>" for learned facts, so each is learned once.
  public var learnedKey: String?
  public var routine: RoutinePattern?
  /// The diet word a learned diet fact is about ("laktoositon").
  public var learnedValue: String?
  public var createdByID: UUID?
  public var createdAt: Date
  public var modifiedAt: Date

  public init(
    id: UUID = UUID(),
    kind: MemoryKind,
    text: String,
    memberIDs: [UUID] = [],
    origin: MemoryOrigin = .manual,
    status: MemoryStatus = .confirmed,
    learnedKey: String? = nil,
    routine: RoutinePattern? = nil,
    learnedValue: String? = nil,
    createdByID: UUID? = nil,
    createdAt: Date = Date(),
    modifiedAt: Date = Date()
  ) {
    self.id = id
    self.kind = kind
    self.text = text
    self.memberIDs = memberIDs
    self.origin = origin
    self.status = status
    self.learnedKey = learnedKey
    self.routine = routine
    self.learnedValue = learnedValue
    self.createdByID = createdByID
    self.createdAt = createdAt
    self.modifiedAt = modifiedAt
  }

  public var isKept: Bool { status == .confirmed }
}

// MARK: - Learning

/// One time something happened, as the learner sees it: a task, or an event in a subscribed calendar.
public struct RoutineObservation: Equatable, Sendable {
  public var title: String
  public var day: Day
  public var minutes: Int?
  public var durationMinutes: Int?
  public var subjectMemberID: UUID?
  public var responsibleID: UUID?

  public init(title: String, day: Day, minutes: Int? = nil, durationMinutes: Int? = nil, subjectMemberID: UUID? = nil, responsibleID: UUID? = nil) {
    self.title = title
    self.day = day
    self.minutes = minutes
    self.durationMinutes = durationMinutes
    self.subjectMemberID = subjectMemberID
    self.responsibleID = responsibleID
  }
}

public enum MemoryLearner {
  /// A thing is a routine once it has happened on the same weekday in this many different weeks.
  public static let minimumWeeks = 3
  /// How far back and ahead the learner looks.
  public static let lookbackDays = 84
  public static let lookaheadDays = 21
  /// A diet word becomes a suggestion after this many shopping trips.
  public static let minimumDietPurchases = 3

  /// Diet words looked for in what the family buys, in the three app languages.
  public static let dietWords = [
    "laktoositon", "gluteeniton", "maidoton", "munaton", "vegaaninen", "vegaani", "kasvis", "sokeriton", "pähkinätön",
    "laktosfri", "glutenfri", "mjölkfri", "vegansk", "sockerfri",
    "lactose-free", "gluten-free", "dairy-free", "vegan", "sugar-free",
  ]

  /// "Musiikkitunti", "musiikkitunti " and "MUSIIKKITUNTI!" are the same thing.
  public static func normalizedTitle(_ title: String) -> String {
    title.lowercased()
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  public static func routineKey(title: String, weekday: Int, subjectMemberID: UUID?) -> String {
    "routine|\(normalizedTitle(title))|\(weekday)|\(subjectMemberID?.uuidString ?? "-")"
  }

  /// Weekly routines in what happened, one per title, weekday and child.
  public static func routines(in observations: [RoutineObservation], today: Day) -> [String: RoutinePattern] {
    let first = today.adding(days: -lookbackDays)
    let last = today.adding(days: lookaheadDays)
    var groups: [String: [RoutineObservation]] = [:]
    for observation in observations where observation.day >= first && observation.day <= last {
      let normalized = normalizedTitle(observation.title)
      guard normalized.count >= 3 else { continue }
      let key = routineKey(title: observation.title, weekday: observation.day.isoWeekday(), subjectMemberID: observation.subjectMemberID)
      groups[key, default: []].append(observation)
    }

    var result: [String: RoutinePattern] = [:]
    for (key, group) in groups {
      let weeks = Set(group.map { $0.day.year * 100 + $0.day.isoWeek() })
      guard weeks.count >= minimumWeeks else { continue }
      let latest = group.max { $0.day < $1.day }!
      result[key] = RoutinePattern(
        title: latest.title.trimmingCharacters(in: .whitespacesAndNewlines),
        weekday: latest.day.isoWeekday(),
        minutes: mostCommon(group.map(\.minutes), share: 0.5) ?? nil,
        durationMinutes: mostCommon(group.map(\.durationMinutes), share: 0.5) ?? nil,
        subjectMemberID: latest.subjectMemberID,
        usualResponsibleID: mostCommon(group.compactMap(\.responsibleID), share: 0.6),
        weeks: weeks.count
      )
    }
    return result
  }

  /// Diet words bought on at least `minimumDietPurchases` different days, with how often.
  public static func dietWords(in purchases: [String: [Day]]) -> [String: Int] {
    var counts: [String: Set<Day>] = [:]
    for (name, days) in purchases {
      let words = Set(name.lowercased().components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-")).inverted))
      // "vegaani" is part of "vegaaninen"; count the longer word only.
      guard let word = dietWords.first(where: { words.contains($0) }) else { continue }
      counts[word, default: []].formUnion(days)
    }
    return counts.filter { $0.value.count >= minimumDietPurchases }.mapValues(\.count)
  }

  /// The value that most observations agree on, if at least `share` of them do.
  static func mostCommon<T: Hashable>(_ values: [T], share: Double) -> T? {
    guard !values.isEmpty else { return nil }
    let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
    guard let best = counts.max(by: { $0.value < $1.value }) else { return nil }
    return Double(best.value) / Double(values.count) >= share ? best.key : nil
  }
}

// MARK: - Family state

public extension FamilyState {
  func memoryFact(_ id: UUID?) -> MemoryFact? {
    guard let id else { return nil }
    return memoryFacts.first { $0.id == id }
  }

  /// What the family keeps in memory, about everyone or about one of `memberIDs`.
  func keptMemory(about memberIDs: [UUID]? = nil) -> [MemoryFact] {
    memoryFacts
      .filter(\.isKept)
      .filter { fact in
        guard let memberIDs else { return true }
        return fact.memberIDs.isEmpty || !Set(fact.memberIDs).isDisjoint(with: memberIDs)
      }
      .sorted { ($0.kind.sortOrder, $0.createdAt) < ($1.kind.sortOrder, $1.createdAt) }
  }

  /// Learned facts waiting for an adult.
  var suggestedMemory: [MemoryFact] {
    memoryFacts.filter { $0.status == .suggested }.sorted { $0.createdAt < $1.createdAt }
  }

  /// Tasks and subscribed events as the learner sees them. Year clock tasks and help sub-tasks are not routines.
  func routineObservations(subscribed: [UUID: [CalendarOccurrence]] = [:], calendar: Calendar = .finnish) -> [RoutineObservation] {
    var observations = tasks.compactMap { task -> RoutineObservation? in
      guard let day = task.eventDay, task.status != .skipped, task.source != .yearClock, task.parentTaskID == nil else { return nil }
      return RoutineObservation(
        title: task.title,
        day: day,
        minutes: task.eventMinutes,
        durationMinutes: task.eventDurationMinutes,
        subjectMemberID: task.subjectMemberID,
        responsibleID: task.completedByID ?? task.responsibleID
      )
    }
    for (subscriptionID, occurrences) in subscribed {
      guard let subscription = subscriptions.first(where: { $0.id == subscriptionID }), subscription.enabled else { continue }
      for occurrence in occurrences {
        let day = Day(date: occurrence.start, calendar: calendar)
        let components = calendar.dateComponents([.hour, .minute], from: occurrence.start)
        let minutes = occurrence.isAllDay ? nil : (components.hour ?? 0) * 60 + (components.minute ?? 0)
        let duration = occurrence.isAllDay ? nil : Int(occurrence.end.timeIntervalSince(occurrence.start) / 60)
        // A task made from the event is counted already.
        let key = "\(subscriptionID.uuidString)|\(occurrence.key)"
        guard !tasks.contains(where: { $0.externalKey == key }) else { continue }
        observations.append(RoutineObservation(title: occurrence.title, day: day, minutes: minutes, durationMinutes: duration, subjectMemberID: subscription.subjectMemberID))
      }
    }
    return observations
  }

  /*
   * Saves what Tasan! has newly learned as suggestions, and keeps
   * a learned routine's time and usual adult up to date. Facts an
   * adult turned down are left alone. Returns the new suggestions.
   */
  @discardableResult
  mutating func learnMemory(
    subscribed: [UUID: [CalendarOccurrence]] = [:],
    purchases: [String: [Day]]? = nil,
    today: Day,
    now: Date = Date()
  ) -> [MemoryFact] {
    guard let familyID = family?.id else { return [] }
    var learned: [MemoryFact] = []

    for (key, pattern) in MemoryLearner.routines(in: routineObservations(subscribed: subscribed), today: today) {
      if var existing = memoryFacts.first(where: { $0.learnedKey == key }) {
        guard existing.status != .dismissed, var routine = existing.routine else { continue }
        let changed = routine.minutes != pattern.minutes || routine.usualResponsibleID != pattern.usualResponsibleID
        guard changed else { continue }
        routine.minutes = pattern.minutes
        routine.durationMinutes = pattern.durationMinutes
        routine.usualResponsibleID = pattern.usualResponsibleID
        routine.weeks = max(routine.weeks, pattern.weeks)
        existing.routine = routine
        existing.text = MemoryText.finnishRoutine(pattern)
        save(existing, now: now)
        continue
      }
      let fact = MemoryFact(
        id: UUID(deterministic: "\(familyID)|memory|\(key)"),
        kind: .routine,
        text: MemoryText.finnishRoutine(pattern),
        memberIDs: pattern.subjectMemberID.map { [$0] } ?? [],
        origin: .learned,
        status: .suggested,
        learnedKey: key,
        routine: pattern,
        createdAt: now,
        modifiedAt: now
      )
      save(fact, now: now)
      learned.append(fact)
    }

    let shopping = purchases ?? shoppingKnowledge.purchases
    for (word, _) in MemoryLearner.dietWords(in: shopping) {
      let key = "diet|\(word)"
      guard !memoryFacts.contains(where: { $0.learnedKey == key }) else { continue }
      let fact = MemoryFact(
        id: UUID(deterministic: "\(familyID)|memory|\(key)"),
        kind: .diet,
        text: "Perhe ostaa usein: \(word)",
        origin: .learned,
        status: .suggested,
        learnedKey: key,
        learnedValue: word,
        createdAt: now,
        modifiedAt: now
      )
      save(fact, now: now)
      learned.append(fact)
    }
    return learned
  }

  /// The routine a task looks like, if the family keeps one.
  func routine(matching task: FamilyTask) -> MemoryFact? {
    guard let day = task.eventDay else { return nil }
    let key = MemoryLearner.routineKey(title: task.title, weekday: day.isoWeekday(), subjectMemberID: task.subjectMemberID)
    return memoryFacts.first { $0.learnedKey == key && $0.status != .dismissed }
  }
}

extension MemoryKind {
  var sortOrder: Int {
    switch self {
    case .diet: return 0
    case .routine: return 1
    case .preference: return 2
    case .other: return 3
    }
  }
}

// MARK: - Text

public enum MemoryText {
  static let finnishWeekdays = ["maanantaisin", "tiistaisin", "keskiviikkoisin", "torstaisin", "perjantaisin", "lauantaisin", "sunnuntaisin"]

  /// "Musiikkitunti tiistaisin klo 16.00", stored so the fact reads well even where it is not rebuilt.
  static func finnishRoutine(_ routine: RoutinePattern) -> String {
    var text = "\(routine.title) \(finnishWeekdays[(routine.weekday - 1) % 7])"
    if let minutes = routine.minutes {
      text += String(format: " klo %d.%02d", minutes / 60, minutes % 60)
    }
    return text
  }

  /// "tiistaisin" in the current language.
  public static func weekdayPlural(_ isoWeekday: Int) -> String {
    CoreText.text(finnishWeekdays[(isoWeekday - 1) % 7])
  }
}

public extension MemoryFact {
  /// The fact in the current language: learned facts are rebuilt, written ones are shown as written.
  func displayText(in state: FamilyState, time: (Int) -> String) -> String {
    if let routine, origin == .learned {
      var text = "\(routine.title) \(MemoryText.weekdayPlural(routine.weekday))"
      if let minutes = routine.minutes { text += " " + CoreText.format("klo %@", time(minutes)) }
      return text
    }
    if let learnedValue, origin == .learned, kind == .diet {
      return CoreText.format("Perhe ostaa usein: %@", learnedValue)
    }
    return text
  }

  /// Names of the people the fact is about, or nil for the whole family.
  func aboutText(in state: FamilyState) -> String? {
    let names = memberIDs.compactMap { state.member($0)?.name }
    return names.isEmpty ? nil : names.joined(separator: ", ")
  }
}
