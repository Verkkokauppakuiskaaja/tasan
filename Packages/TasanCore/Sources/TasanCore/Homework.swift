import Foundation

// MARK: - Homework and exams

public enum HomeworkKind: String, Codable, CaseIterable, Sendable {
  case homework
  case exam
}

/*
 * A homework assignment or an exam, usually read from a screenshot
 * of the school-home app. It sits on the list of the adult who
 * brought it in (`ownerID`), so that adult's phone reminds them at
 * the afternoon check. It is kept apart from family tasks: it is
 * the child's work, so it does not count in the adults' load split
 * or go to the calendar.
 */
public struct Homework: FamilyRecord {
  public static let recordType = "Homework"

  public var id: UUID
  public var kind: HomeworkKind
  /// The child the homework belongs to.
  public var childID: UUID?
  /// The adult whose list it is on.
  public var ownerID: UUID?
  /// The school subject as the source writes it, e.g. "Matematiikka" or "MA".
  public var subject: String?
  public var text: String
  /// The day it must be done by, or the day of the exam.
  public var dueDay: Day
  /// The lesson it was given on, when known.
  public var assignedDay: Day?
  public var doneAt: Date?
  public var createdAt: Date
  public var modifiedAt: Date

  public init(
    id: UUID = UUID(),
    kind: HomeworkKind = .homework,
    childID: UUID?,
    ownerID: UUID?,
    subject: String? = nil,
    text: String,
    dueDay: Day,
    assignedDay: Day? = nil,
    doneAt: Date? = nil,
    createdAt: Date = Date(),
    modifiedAt: Date = Date()
  ) {
    self.id = id
    self.kind = kind
    self.childID = childID
    self.ownerID = ownerID
    self.subject = subject
    self.text = text
    self.dueDay = dueDay
    self.assignedDay = assignedDay
    self.doneAt = doneAt
    self.createdAt = createdAt
    self.modifiedAt = modifiedAt
  }

  public var isDone: Bool { doneAt != nil }

  /// "Matematiikka: s. 34 tehtävät 1–3".
  public var displayText: String {
    guard let subject, !subject.isEmpty else { return text }
    return "\(subject): \(text)"
  }

  /// Same child, kind, subject, text and day: an import of a screenshot already brought in.
  public func isSameAssignment(as other: Homework) -> Bool {
    childID == other.childID && kind == other.kind && dueDay == other.dueDay
      && Self.normalized(subject) == Self.normalized(other.subject)
      && Self.normalized(text) == Self.normalized(other.text)
  }

  private static func normalized(_ value: String?) -> String {
    (value ?? "").lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }
}

public enum HomeworkRules {
  /// Monday to Friday. School holidays are not known here; the afternoon check just finds nothing then.
  public static func isSchoolDay(_ day: Day) -> Bool {
    day.isoWeekday() <= 5
  }

  public static func nextSchoolDay(after day: Day) -> Day {
    var next = day.adding(days: 1)
    while !isSchoolDay(next) { next = next.adding(days: 1) }
    return next
  }

  /*
   * When the source gives no due day, homework is due on the next
   * school day after the lesson it was given on. An old lesson
   * should not leave it in the past, so it then moves to the next
   * school day after today. The user can change it before saving.
   */
  public static func dueDay(due: Day?, assigned: Day?, today: Day) -> Day {
    if let due { return due }
    let fromLesson = nextSchoolDay(after: assigned ?? today)
    return fromLesson < today ? nextSchoolDay(after: today) : fromLesson
  }

  /*
   * "The next two days", as a parent means it at the afternoon
   * check: the next two school days, and any weekend day between.
   * On Thursday that is Friday to Monday, on Friday Saturday to
   * Tuesday.
   */
  public static func window(after day: Day, schoolDays: Int = 2) -> ClosedRange<Day> {
    var last = day
    for _ in 0..<max(schoolDays, 1) { last = nextSchoolDay(after: last) }
    return day.adding(days: 1)...last
  }

  /// Open homework and exams on this adult's list that are due in the window after `day`, soonest first.
  public static func upcoming(in state: FamilyState, ownerID: UUID, after day: Day, schoolDays: Int = 2) -> [Homework] {
    let window = window(after: day, schoolDays: schoolDays)
    return state.homework
      .filter { !$0.isDone && $0.ownerID == ownerID && window.contains($0.dueDay) }
      .sorted(by: displayOrder)
  }

  /// Open homework on this adult's list from today on, soonest first. Done items stay visible for their due day.
  public static func list(in state: FamilyState, ownerID: UUID, today: Day) -> [Homework] {
    state.homework
      .filter { $0.ownerID == ownerID && $0.dueDay >= today }
      .sorted(by: displayOrder)
  }

  /// Due day, then exams first, then child and subject, so one child's things stay together.
  public static func displayOrder(_ lhs: Homework, _ rhs: Homework) -> Bool {
    if lhs.dueDay != rhs.dueDay { return lhs.dueDay < rhs.dueDay }
    if lhs.kind != rhs.kind { return lhs.kind == .exam }
    let lhsChild = lhs.childID?.uuidString ?? ""
    let rhsChild = rhs.childID?.uuidString ?? ""
    if lhsChild != rhsChild { return lhsChild < rhsChild }
    return (lhs.subject ?? "", lhs.text) < (rhs.subject ?? "", rhs.text)
  }

  /// Finished homework is kept for two weeks after its day, then removed so the list stays small.
  public static func expired(in state: FamilyState, today: Day, keepDays: Int = 14) -> [Homework] {
    let cutoff = today.adding(days: -keepDays)
    return state.homework.filter { $0.dueDay < cutoff }
  }
}

// MARK: - Afternoon check

/*
 * The daily afternoon notification ("Läksyt huomiseksi"): at the
 * chosen time, the homework and exams due in the next two school
 * days. Planned a week ahead as one-off notifications, because a
 * repeating one could not carry the day's list; opening the app or
 * any change moves the window on. Days with nothing due are skipped.
 */
public struct HomeworkCheckSettings: Codable, Equatable, Sendable {
  public var enabled: Bool
  /// Minutes after midnight, 15:00 by default.
  public var minutes: Int

  public init(enabled: Bool = true, minutes: Int = 15 * 60) {
    self.enabled = enabled
    self.minutes = minutes
  }
}

public struct HomeworkCheck: Equatable, Sendable {
  public var day: Day
  public var fireAt: Date
  public var items: [Homework]

  public static func plan(
    state: FamilyState,
    ownerID: UUID,
    settings: HomeworkCheckSettings,
    now: Date,
    days: Int = 7,
    calendar: Calendar = .finnish
  ) -> [HomeworkCheck] {
    guard settings.enabled else { return [] }
    let today = Day(date: now, calendar: calendar)
    return (0..<days).compactMap { offset in
      let day = today.adding(days: offset, calendar: calendar)
      let fireAt = day.date(minutes: settings.minutes, calendar: calendar)
      guard fireAt > now else { return nil }
      let items = HomeworkRules.upcoming(in: state, ownerID: ownerID, after: day)
      return items.isEmpty ? nil : HomeworkCheck(day: day, fireAt: fireAt, items: items)
    }
  }
}

extension Day {
  /// "2026-12-18", as the Tasan! service sends days. nil for anything else, including impossible dates.
  public init?(isoString: String) {
    let parts = isoString.split(separator: "-").map { Int($0) }
    guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
      (1...12).contains(month), (1...Day.daysInMonth(month, year: year)).contains(day)
    else { return nil }
    self.init(year, month, day)
  }
}
