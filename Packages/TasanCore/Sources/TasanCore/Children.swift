import Foundation

/*
 * The children's own view. A child joins the family share with
 * their own Apple ID and picks their child profile; their phone
 * then shows only what is theirs: the chores the parents gave
 * them, their homework and exams, and the packing lists a parent
 * shared with them.
 *
 * Chores are their own records, so they never count in the adults'
 * load. Each tick is a separate `ChoreCheck` record with an id made
 * from the chore, the child and the day: two children ticking the
 * same chore never overwrite each other, and unticking deletes it.
 */

// MARK: - Chores

public enum ChoreRepeat: String, Codable, CaseIterable, Sendable {
  /// Done once, by `day`.
  case once
  case daily
  /// On the chosen ISO weekdays.
  case weekly
}

public struct Chore: FamilyRecord {
  public static let recordType = "Chore"

  public var id: UUID
  public var title: String
  public var notes: String?
  /// The children who do it. Each of them ticks it for themselves.
  public var assigneeIDs: [UUID]
  public var repeatRule: ChoreRepeat
  /// ISO weekdays (1 = Monday) for `.weekly`.
  public var weekdays: [Int]
  /// The day a one-off chore is due by; the first day of a repeating one.
  public var day: Day
  /// A reminder on the child's phone, minutes after midnight. nil = no reminder.
  public var remindMinutes: Int?
  /// A paused chore stays in the parents' list but is not shown to the children.
  public var paused: Bool
  public var createdByID: UUID?
  public var createdAt: Date
  public var modifiedAt: Date

  public init(
    id: UUID = UUID(),
    title: String,
    notes: String? = nil,
    assigneeIDs: [UUID],
    repeatRule: ChoreRepeat = .once,
    weekdays: [Int] = [],
    day: Day,
    remindMinutes: Int? = nil,
    paused: Bool = false,
    createdByID: UUID? = nil,
    createdAt: Date = Date(),
    modifiedAt: Date = Date()
  ) {
    self.id = id
    self.title = title
    self.notes = notes
    self.assigneeIDs = assigneeIDs
    self.repeatRule = repeatRule
    self.weekdays = weekdays
    self.day = day
    self.remindMinutes = remindMinutes
    self.paused = paused
    self.createdByID = createdByID
    self.createdAt = createdAt
    self.modifiedAt = modifiedAt
  }

  /// Whether the chore is on `day`'s list. A one-off chore is only on its own day; see `ChildAgenda` for late ones.
  public func occurs(on day: Day, calendar: Calendar = .finnish) -> Bool {
    guard !paused, day >= self.day else { return false }
    switch repeatRule {
    case .once: return day == self.day
    case .daily: return true
    case .weekly: return weekdays.contains(day.isoWeekday(calendar: calendar))
    }
  }

  public func isAssigned(to memberID: UUID) -> Bool { assigneeIDs.contains(memberID) }
}

public struct ChoreCheck: FamilyRecord {
  public static let recordType = "ChoreCheck"

  public var id: UUID
  public var choreID: UUID
  public var memberID: UUID
  /// The occurrence it ticks: the chore's day for a one-off chore, else the day it was done for.
  public var day: Day
  public var doneAt: Date
  public var modifiedAt: Date

  public init(choreID: UUID, memberID: UUID, day: Day, doneAt: Date = Date(), modifiedAt: Date = Date()) {
    self.id = Self.id(choreID: choreID, memberID: memberID, day: day)
    self.choreID = choreID
    self.memberID = memberID
    self.day = day
    self.doneAt = doneAt
    self.modifiedAt = modifiedAt
  }

  public static func id(choreID: UUID, memberID: UUID, day: Day) -> UUID {
    UUID(deterministic: "chore|\(choreID)|\(memberID)|\(day)")
  }
}

public enum ChoreError: LocalizedError, Equatable {
  case emptyTitle
  case noChild
  case noWeekday

  public var errorDescription: String? {
    switch self {
    case .emptyTitle: return CoreText.text("Anna nimi.")
    case .noChild: return CoreText.text("Valitse ainakin yksi lapsi.")
    case .noWeekday: return CoreText.text("Valitse ainakin yksi viikonpäivä.")
    }
  }
}

/// One chore on one child's list for one day.
public struct ChoreOccurrence: Equatable, Identifiable, Sendable {
  public var chore: Chore
  public var memberID: UUID
  public var day: Day
  public var isDone: Bool
  /// A day that has passed and the chore is still not done (a one-off, or a weekly chore's last day).
  public var isLate: Bool

  public var id: String { "\(chore.id)|\(memberID)|\(day)" }
}

/// How a child's week went, for the parents' chore list.
public struct ChoreWeek: Equatable, Sendable {
  public var memberID: UUID
  public var done: Int
  public var total: Int
}

public extension FamilyState {
  func chore(_ id: UUID?) -> Chore? {
    guard let id else { return nil }
    return chores.first { $0.id == id }
  }

  func isChoreDone(_ choreID: UUID, by memberID: UUID, on day: Day) -> Bool {
    let id = ChoreCheck.id(choreID: choreID, memberID: memberID, day: day)
    return choreChecks.contains { $0.id == id }
  }

  /*
   * A child's chores for `day`: what occurs that day, and one-off
   * chores from the past week that are still not done, so a missed
   * one does not just vanish. A weekly chore missed on its last day
   * stays on the list too, until it is done or its next day comes.
   * Not done first, late before today's, then by title.
   */
  func choreOccurrences(for memberID: UUID, on day: Day, lateDays: Int = 7) -> [ChoreOccurrence] {
    var result: [ChoreOccurrence] = []
    for chore in chores where chore.isAssigned(to: memberID) && !chore.paused {
      if chore.occurs(on: day) {
        result.append(
          ChoreOccurrence(chore: chore, memberID: memberID, day: day, isDone: isChoreDone(chore.id, by: memberID, on: day), isLate: false)
        )
      } else if chore.repeatRule == .once, chore.day < day, chore.day >= day.adding(days: -lateDays),
        !isChoreDone(chore.id, by: memberID, on: chore.day)
      {
        result.append(ChoreOccurrence(chore: chore, memberID: memberID, day: chore.day, isDone: false, isLate: true))
      } else if chore.repeatRule == .weekly,
        let last = (1..<7).lazy.map({ day.adding(days: -$0) }).first(where: { chore.occurs(on: $0) }),
        !isChoreDone(chore.id, by: memberID, on: last)
      {
        result.append(ChoreOccurrence(chore: chore, memberID: memberID, day: last, isDone: false, isLate: true))
      }
    }
    return result.sorted {
      if $0.isDone != $1.isDone { return !$0.isDone }
      if $0.isLate != $1.isLate { return $0.isLate }
      return $0.chore.title.localizedCaseInsensitiveCompare($1.chore.title) == .orderedAscending
    }
  }

  /// The Monday-to-Sunday week of `day` for one child: chore occurrences up to `day`, and how many are ticked.
  func choreWeek(for memberID: UUID, today: Day) -> ChoreWeek {
    let monday = today.adding(days: 1 - today.isoWeekday())
    var done = 0
    var total = 0
    var day = monday
    while day <= today {
      for chore in chores where chore.isAssigned(to: memberID) && chore.occurs(on: day) {
        total += 1
        if isChoreDone(chore.id, by: memberID, on: day) { done += 1 }
      }
      day = day.adding(days: 1)
    }
    return ChoreWeek(memberID: memberID, done: done, total: total)
  }

  /// Saves a new or edited chore after checking it makes sense. Children who left the family are dropped.
  mutating func saveChore(_ chore: Chore, now: Date = Date()) throws {
    var chore = chore
    chore.title = chore.title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !chore.title.isEmpty else { throw ChoreError.emptyTitle }
    let childIDs = Set(children.map(\.id))
    chore.assigneeIDs = chore.assigneeIDs.filter(childIDs.contains)
    guard !chore.assigneeIDs.isEmpty else { throw ChoreError.noChild }
    if chore.repeatRule == .weekly {
      chore.weekdays = Array(Set(chore.weekdays.filter { (1...7).contains($0) })).sorted()
      guard !chore.weekdays.isEmpty else { throw ChoreError.noWeekday }
    } else {
      chore.weekdays = []
    }
    save(chore, now: now)
  }

  mutating func setChoreDone(_ choreID: UUID, by memberID: UUID, on day: Day, _ done: Bool, now: Date = Date()) {
    let id = ChoreCheck.id(choreID: choreID, memberID: memberID, day: day)
    if done {
      guard !choreChecks.contains(where: { $0.id == id }) else { return }
      save(ChoreCheck(choreID: choreID, memberID: memberID, day: day, doneAt: now), now: now)
    } else if choreChecks.contains(where: { $0.id == id }) {
      delete(ChoreCheck.self, id: id)
    }
  }

  mutating func deleteChore(_ choreID: UUID) {
    for check in choreChecks where check.choreID == choreID { delete(ChoreCheck.self, id: check.id) }
    delete(Chore.self, id: choreID)
  }

  /// Ticks older than `keepDays` are only history; removing them keeps the family's data small.
  func expiredChoreChecks(today: Day, keepDays: Int = 35) -> [ChoreCheck] {
    let cutoff = today.adding(days: -keepDays)
    return choreChecks.filter { $0.day < cutoff }
  }

  /// One-off chores whose day is long gone, done or not.
  func expiredChores(today: Day, keepDays: Int = 35) -> [Chore] {
    let cutoff = today.adding(days: -keepDays)
    return chores.filter { $0.repeatRule == .once && $0.day < cutoff }
  }
}

// MARK: - Lists shared with a child

public extension FamilyList {
  func isShared(with memberID: UUID) -> Bool { (sharedWithIDs ?? []).contains(memberID) }
}

public extension FamilyState {
  /// The lists a parent shared with this child, pinned first, then by name.
  func listsShared(with memberID: UUID) -> [FamilyList] {
    lists.filter { $0.kind.hasItems && $0.kind != .shopping && $0.isShared(with: memberID) }.sorted {
      if $0.pinned != $1.pinned { return $0.pinned }
      return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
    }
  }

  /// The items a child sees on a shared list: shared items and their own, not a sibling's.
  func items(in listID: UUID, visibleTo memberID: UUID) -> [ListItem] {
    items(in: listID).filter { $0.forMemberID == nil || $0.forMemberID == memberID }
  }

  mutating func setListSharing(_ listID: UUID, with memberIDs: [UUID], now: Date = Date()) {
    guard var list = list(listID) else { return }
    let childIDs = Set(children.map(\.id))
    let shared = memberIDs.filter(childIDs.contains)
    list.sharedWithIDs = shared.isEmpty ? nil : shared
    save(list, now: now)
  }
}

// MARK: - Homework for the child

public extension HomeworkRules {
  /*
   * A child's homework and exams from today on. Each adult can have
   * their own copy of the same assignment, so copies are shown once:
   * done if any copy is done.
   */
  static func childList(in state: FamilyState, childID: UUID, today: Day) -> [Homework] {
    var result: [Homework] = []
    for item in state.homework.filter({ $0.childID == childID && $0.dueDay >= today }).sorted(by: displayOrder) {
      if let index = result.firstIndex(where: { $0.isSameAssignment(as: item) }) {
        if result[index].doneAt == nil, item.doneAt != nil { result[index] = item }
      } else {
        result.append(item)
      }
    }
    return result
  }

  /// Open homework for the child due in the next two school days after `day`, as the afternoon check lists it.
  static func childUpcoming(in state: FamilyState, childID: UUID, after day: Day, schoolDays: Int = 2) -> [Homework] {
    let window = window(after: day, schoolDays: schoolDays)
    return childList(in: state, childID: childID, today: day.adding(days: 1)).filter { !$0.isDone && window.contains($0.dueDay) }
  }
}

public extension FamilyState {
  /// The child ticks their homework: every adult's copy of it follows, so the parents see it is done.
  mutating func setHomeworkDone(_ homeworkID: UUID, _ done: Bool, by memberID: UUID?, now: Date = Date()) {
    guard let item = homework.first(where: { $0.id == homeworkID }) else { return }
    for var copy in homework where copy.id == item.id || copy.isSameAssignment(as: item) {
      guard copy.isDone != done else { continue }
      copy.doneAt = done ? now : nil
      copy.doneByID = done ? memberID : nil
      save(copy, now: now)
    }
  }
}

// MARK: - The child's day

/*
 * Everything on the child's home screen for one day: chores,
 * homework and exams from today on, and their packing lists.
 */
public struct ChildAgenda: Equatable, Sendable {
  public var chores: [ChoreOccurrence]
  public var homework: [Homework]
  public var lists: [FamilyList]

  public init(chores: [ChoreOccurrence], homework: [Homework], lists: [FamilyList]) {
    self.chores = chores
    self.homework = homework
    self.lists = lists
  }

  public static func make(state: FamilyState, childID: UUID, today: Day) -> ChildAgenda {
    ChildAgenda(
      chores: state.choreOccurrences(for: childID, on: today),
      homework: HomeworkRules.childList(in: state, childID: childID, today: today),
      lists: state.listsShared(with: childID)
    )
  }

  public var openChores: Int { chores.filter { !$0.isDone }.count }
}

// MARK: - Reminders on the child's phone

/*
 * What a child's phone reminds about: each chore with a reminder
 * time, on the days it occurs, and the afternoon homework check for
 * the child's own homework. Planned a week ahead; done chores are
 * skipped, and replanning after each change keeps it current.
 */
public struct ChildReminder: Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    case chore(Chore)
    case homework([Homework])
  }

  public var kind: Kind
  public var day: Day
  public var fireAt: Date

  public var key: String {
    switch kind {
    case .chore(let chore): return "chore.\(chore.id).\(day)"
    case .homework: return "homework.\(day)"
    }
  }

  public static func plan(
    state: FamilyState,
    childID: UUID,
    homework: HomeworkCheckSettings,
    now: Date,
    days: Int = 7,
    limit: Int = 50,
    calendar: Calendar = .finnish
  ) -> [ChildReminder] {
    let today = Day(date: now, calendar: calendar)
    var result: [ChildReminder] = []
    for offset in 0..<days {
      let day = today.adding(days: offset, calendar: calendar)
      for chore in state.chores where chore.isAssigned(to: childID) && chore.occurs(on: day, calendar: calendar) {
        guard let minutes = chore.remindMinutes, !state.isChoreDone(chore.id, by: childID, on: day) else { continue }
        let fireAt = day.date(minutes: minutes, calendar: calendar)
        if fireAt > now { result.append(ChildReminder(kind: .chore(chore), day: day, fireAt: fireAt)) }
      }
      if homework.enabled {
        let fireAt = day.date(minutes: homework.minutes, calendar: calendar)
        let items = HomeworkRules.childUpcoming(in: state, childID: childID, after: day)
        if fireAt > now, !items.isEmpty { result.append(ChildReminder(kind: .homework(items), day: day, fireAt: fireAt)) }
      }
    }
    return Array(result.sorted { $0.fireAt < $1.fireAt }.prefix(limit))
  }
}

// MARK: - Telling the parents

/*
 * An undone chore is the child's first: it sits at the top of the
 * child's own list and the child's phone reminds about it. Only
 * when it is still undone a while after the reminder time (18:00
 * for a chore without one) does a parent hear of it, on their Today
 * view and with one notification. Each parent sets the while on
 * their own phone (two hours by default, or never). Late ones stay
 * there for a week or until someone ticks them.
 */
public struct ChoreEscalation: Equatable, Identifiable, Sendable {
  public var occurrence: ChoreOccurrence
  /// When the parents are told.
  public var at: Date

  public var id: String { occurrence.id }

  public static let defaultDelayMinutes = 120
  public static let defaultDueMinutes = 18 * 60

  public static func time(for chore: Chore, on day: Day, delayMinutes: Int = defaultDelayMinutes, calendar: Calendar = .finnish) -> Date {
    day.date(minutes: min((chore.remindMinutes ?? defaultDueMinutes) + max(0, delayMinutes), 23 * 60 + 59), calendar: calendar)
  }

  /// Every undone chore occurrence from `from` to `to`, children in family order, oldest first.
  static func undone(in state: FamilyState, from: Day, to: Day, delayMinutes: Int, calendar: Calendar) -> [ChoreEscalation] {
    guard delayMinutes >= 0 else { return [] }
    var result: [ChoreEscalation] = []
    for child in state.children {
      var day = from
      while day <= to {
        for chore in state.chores where chore.isAssigned(to: child.id) && chore.occurs(on: day, calendar: calendar)
          && !state.isChoreDone(chore.id, by: child.id, on: day)
        {
          let occurrence = ChoreOccurrence(chore: chore, memberID: child.id, day: day, isDone: false, isLate: true)
          result.append(ChoreEscalation(occurrence: occurrence, at: time(for: chore, on: day, delayMinutes: delayMinutes, calendar: calendar)))
        }
        day = day.adding(days: 1)
      }
    }
    return result
  }

  /// What the parents see now: undone chores whose time has passed, from the past week.
  public static func overdue(
    in state: FamilyState, now: Date = Date(), delayMinutes: Int = defaultDelayMinutes, days: Int = 7, calendar: Calendar = .finnish
  ) -> [ChoreEscalation] {
    let today = Day(date: now, calendar: calendar)
    return undone(in: state, from: today.adding(days: -days), to: today, delayMinutes: delayMinutes, calendar: calendar).filter { $0.at <= now }
  }

  /// The parents' coming notifications. Replanning after each tick drops the ones done in time.
  public static func upcoming(
    in state: FamilyState, now: Date = Date(), delayMinutes: Int = defaultDelayMinutes, days: Int = 2, limit: Int = 6,
    calendar: Calendar = .finnish
  ) -> [ChoreEscalation] {
    let today = Day(date: now, calendar: calendar)
    return Array(
      undone(in: state, from: today, to: today.adding(days: days), delayMinutes: delayMinutes, calendar: calendar)
        .filter { $0.at > now }
        .sorted { $0.at < $1.at }
        .prefix(limit)
    )
  }
}
