import Foundation

// MARK: - Load ("Jakonäkymä")

/*
 * How the load is split right now. Not points: just how many open
 * responsibilities each adult carries, per area, so the family can
 * see the split and even it out together.
 */
public struct LoadSummary: Equatable, Sendable {
  public struct Row: Equatable, Sendable, Identifiable {
    public var memberID: UUID?
    public var openTasks: Int
    public var upcomingTasks: Int
    public var ownedAreas: [UUID]
    public var tasksByArea: [UUID: Int]
    public var completedInPeriod: Int
    public var id: String { memberID?.uuidString ?? "open" }
  }

  public var rows: [Row]
  public var openForTaking: Int

  public static func make(from state: FamilyState, today: Day, upcomingDays: Int = 14, periodDays: Int = 30, now: Date = Date()) -> LoadSummary {
    let open = state.tasks.filter { $0.status == .open }
    let soon = today.adding(days: upcomingDays)
    let periodStart = now.addingTimeInterval(-Double(periodDays) * 86_400)

    let rows = state.responsibleCandidates.map { member -> Row in
      let mine = open.filter { $0.responsibleID == member.id }
      var byArea: [UUID: Int] = [:]
      for task in mine {
        if let areaID = task.areaID { byArea[areaID, default: 0] += 1 }
      }
      return Row(
        memberID: member.id,
        openTasks: mine.count,
        upcomingTasks: mine.filter { ($0.actionDay ?? today) <= soon }.count,
        ownedAreas: state.areas.filter { $0.enabled && $0.ownerID == member.id }.map(\.id),
        tasksByArea: byArea,
        completedInPeriod: state.tasks.filter {
          $0.status == .done && $0.completedByID == member.id && ($0.completedAt ?? .distantPast) >= periodStart
        }.count
      )
    }
    return LoadSummary(rows: rows, openForTaking: open.filter { $0.responsibleID == nil }.count)
  }

  /// Share of open tasks for a member, 0...1. Equal split is 1 / adults.
  public func share(of memberID: UUID) -> Double {
    let total = rows.reduce(0) { $0 + $1.openTasks }
    guard total > 0, let row = rows.first(where: { $0.memberID == memberID }) else { return 0 }
    return Double(row.openTasks) / Double(total)
  }
}

// MARK: - Overlaps

/// A busy block read from someone's own calendar.
public struct BusyInterval: Equatable, Sendable {
  public var memberID: UUID
  public var start: Date
  public var end: Date
  public var title: String?

  public init(memberID: UUID, start: Date, end: Date, title: String? = nil) {
    self.memberID = memberID
    self.start = start
    self.end = end
    self.title = title
  }
}

public struct Overlap: Equatable, Sendable, Identifiable {
  public var taskID: UUID
  public var memberID: UUID
  public var conflictingTitle: String?
  /// Another adult who looks free at that time, as a transfer suggestion.
  public var suggestedMemberID: UUID?
  public var id: UUID { taskID }
}

public enum OverlapDetector {
  /*
   * A timed task overlaps when its responsible person has
   * something else in their calendar at the same time. All-day
   * tasks never overlap: buying a present fits around a work day.
   */
  public static func overlaps(in state: FamilyState, busy: [BusyInterval], calendar: Calendar = .finnish) -> [Overlap] {
    state.tasks.compactMap { task -> Overlap? in
      guard task.status == .open, let responsible = task.responsibleID,
        let day = task.eventDay, let minutes = task.eventMinutes
      else { return nil }
      let start = day.date(minutes: minutes, calendar: calendar)
      let end = start.addingTimeInterval(Double(task.eventDurationMinutes ?? 60) * 60)
      func clash(_ memberID: UUID) -> BusyInterval? {
        busy.first { $0.memberID == memberID && $0.start < end && $0.end > start }
      }
      guard let conflict = clash(responsible) else { return nil }
      let alternative = state.responsibleCandidates.first { $0.id != responsible && clash($0.id) == nil }
      return Overlap(taskID: task.id, memberID: responsible, conflictingTitle: conflict.title, suggestedMemberID: alternative?.id)
    }
  }
}

// MARK: - Family meeting ("Perhepalaveri")

/*
 * The meeting screen is prepared by the app: what is coming,
 * who carries what, what nobody has taken yet. The weekly one
 * looks 7 days ahead, the monthly one 4-6 weeks plus the year
 * clock items that are coming but not yet created.
 */
public struct MeetingAgenda: Equatable, Sendable {
  public var kind: MeetingKind
  public var from: Day
  public var to: Day
  /// Tasks whose event or preparation falls in the window.
  public var upcoming: [FamilyTask]
  public var openForTaking: [FamilyTask]
  public var overdue: [FamilyTask]
  public var pendingTransfers: [TransferRequest]
  public var overlaps: [Overlap]
  /// Year clock occurrences in the window that have no task yet (monthly only).
  public var comingFromYearClock: [YearClock.Occurrence]
  public var birthdays: [Birthday]
  public var load: LoadSummary
  /// What was agreed last time, to look back on.
  public var previous: MeetingRecord?

  public static func == (lhs: MeetingAgenda, rhs: MeetingAgenda) -> Bool {
    lhs.kind == rhs.kind && lhs.from == rhs.from && lhs.to == rhs.to && lhs.upcoming == rhs.upcoming
      && lhs.openForTaking == rhs.openForTaking && lhs.overdue == rhs.overdue
  }

  public static func make(
    _ kind: MeetingKind,
    state: FamilyState,
    today: Day,
    busy: [BusyInterval] = [],
    now: Date = Date()
  ) -> MeetingAgenda {
    let days = kind == .weekly ? 7 : 42
    let to = today.adding(days: days)
    let open = state.tasks.filter { $0.status == .open }

    func inWindow(_ task: FamilyTask) -> Bool {
      let dates = [task.eventDay, task.prepDay].compactMap { $0 }
      return dates.contains { $0 >= today && $0 <= to }
    }

    let upcoming = open.filter(inWindow).sorted { ($0.actionDay ?? to) < ($1.actionDay ?? to) }
    let existingKeys = Set(state.tasks.compactMap(\.occurrenceKey))
    let coming = kind == .monthly
      ? YearClock().occurrences(in: state, from: today, to: to).filter { !existingKeys.contains($0.key) }
      : []

    let birthdays: [Birthday] = state.members.compactMap { member in
      guard let birthday = member.birthday else { return nil }
      for year in [today.year, today.year + 1] {
        let day = Day(year, birthday.month, min(birthday.day, Day.daysInMonth(birthday.month, year: year)))
        if day >= today && day <= to { return Birthday(memberID: member.id, day: day) }
      }
      return nil
    }

    return MeetingAgenda(
      kind: kind,
      from: today,
      to: to,
      upcoming: upcoming,
      openForTaking: open.filter { $0.responsibleID == nil }.sorted { ($0.actionDay ?? to) < ($1.actionDay ?? to) },
      overdue: open.filter { ($0.eventDay ?? $0.prepDay ?? today) < today },
      pendingTransfers: state.transfers.filter { $0.status == .pending },
      overlaps: OverlapDetector.overlaps(in: state, busy: busy).filter { overlap in upcoming.contains { $0.id == overlap.taskID } },
      comingFromYearClock: coming,
      birthdays: birthdays,
      load: LoadSummary.make(from: state, today: today, upcomingDays: days, periodDays: kind == .weekly ? 7 : 30, now: now),
      previous: state.meetings.filter { $0.kind == kind }.max { $0.date < $1.date }
    )
  }

  public struct Birthday: Equatable, Sendable, Identifiable {
    public var memberID: UUID
    public var day: Day
    public var id: UUID { memberID }
  }

  public struct ResponsibleGroup: Equatable, Sendable, Identifiable {
    public var memberID: UUID?
    public var tasks: [FamilyTask]
    public var id: String { memberID?.uuidString ?? "open" }
  }

  /// Tasks grouped by responsible person, for "Kenellä on tällä viikolla mitäkin". Adults first, open tasks last.
  public func upcomingByResponsible(order: [UUID] = []) -> [ResponsibleGroup] {
    let grouped = Dictionary(grouping: upcoming, by: \.responsibleID)
    func rank(_ id: UUID?) -> Int { id.flatMap { order.firstIndex(of: $0) } ?? (id == nil ? Int.max : Int.max - 1) }
    return grouped.map { ResponsibleGroup(memberID: $0.key, tasks: $0.value) }.sorted { rank($0.memberID) < rank($1.memberID) }
  }

  public struct ChildGroup: Equatable, Sendable, Identifiable {
    /// The child, or nil for things that concern the whole family.
    public var memberID: UUID?
    /// Sorted by when they happen.
    public var tasks: [FamilyTask]
    /// The child's own birthday, when it falls in the window.
    public var birthday: Day?
    public var id: String { memberID?.uuidString ?? "family" }
    public var isEmpty: Bool { tasks.isEmpty && birthday == nil }
  }

  /*
   * "Lapsittain": everything in the window that concerns each
   * child, so a parent can go through the coming week with one
   * child at a time. A task belongs to a child through its own
   * subject or its area's ("Liisan harrastukset"). Every child gets
   * a group, even an empty one, so nobody is skipped; tasks about
   * no child come last as the whole family's. Help sub-tasks are
   * left out because their parent task is already listed.
   */
  public func upcomingByChild(in state: FamilyState) -> [ChildGroup] {
    let children = state.children
    let childIDs = Set(children.map(\.id))
    var byChild: [UUID: [FamilyTask]] = [:]
    var family: [FamilyTask] = []
    for task in upcoming where task.parentTaskID == nil {
      // A task about several children ("Anton ja Saga") is listed under each of them.
      let ids = Self.children(of: task, in: state).filter(childIDs.contains)
      if !ids.isEmpty {
        for child in ids { byChild[child, default: []].append(task) }
      } else {
        family.append(task)
      }
    }
    var groups = children.map { child in
      ChildGroup(
        memberID: child.id,
        tasks: Self.sortedByHappening(byChild[child.id] ?? []),
        birthday: birthdays.first { $0.memberID == child.id }?.day
      )
    }
    if !family.isEmpty {
      groups.append(ChildGroup(memberID: nil, tasks: Self.sortedByHappening(family), birthday: nil))
    }
    return groups
  }

  /// The member a task is about: its own subject, otherwise its area's.
  public static func child(of task: FamilyTask, in state: FamilyState) -> UUID? {
    task.subjectMemberID ?? state.area(task.areaID)?.subjectMemberID
  }

  /// Everyone a task is about: its own subjects, otherwise its area's.
  public static func children(of task: FamilyTask, in state: FamilyState) -> [UUID] {
    let own = task.subjectIDs
    return own.isEmpty ? [state.area(task.areaID)?.subjectMemberID].compactMap { $0 } : own
  }

  /// The day a child cares about: when the thing happens, not when an adult prepares it.
  public static func happeningDay(of task: FamilyTask) -> Day? {
    task.eventDay ?? task.prepDay
  }

  static func sortedByHappening(_ tasks: [FamilyTask]) -> [FamilyTask] {
    tasks.sorted { lhs, rhs in
      let left = happeningDay(of: lhs), right = happeningDay(of: rhs)
      if left != right {
        guard let left else { return false }
        guard let right else { return true }
        return left < right
      }
      return (lhs.eventMinutes ?? -1) < (rhs.eventMinutes ?? -1)
    }
  }

  public struct DayGroup: Equatable, Sendable, Identifiable {
    public var day: Day
    public var tasks: [FamilyTask]
    public var id: Day { day }

    public init(day: Day, tasks: [FamilyTask]) {
      self.day = day
      self.tasks = tasks
    }
  }

  /// Tasks as a day-by-day list, e.g. one person's week. Order within a day is kept.
  public static func byDay(_ tasks: [FamilyTask], day: (FamilyTask) -> Day?) -> [DayGroup] {
    var groups: [DayGroup] = []
    for task in tasks {
      guard let key = day(task) else { continue }
      if let index = groups.firstIndex(where: { $0.day == key }) {
        groups[index].tasks.append(task)
      } else {
        groups.append(DayGroup(day: key, tasks: [task]))
      }
    }
    return groups.sorted { $0.day < $1.day }
  }
}

// MARK: - Meeting change log

/*
 * Collects what was changed during a meeting, so the app can show
 * the summary at the end ("Sovitut muutokset") and save it.
 */
public struct MeetingChangeLog: Equatable, Sendable {
  public var startedAt: Date

  public init(startedAt: Date) {
    self.startedAt = startedAt
  }

  public func changes(in state: FamilyState) -> [String] {
    state.history
      .filter { $0.date >= startedAt }
      .sorted { $0.date < $1.date }
      .compactMap { entry in
        let title = state.subjectTitle(entry.subject)
        let to = state.member(entry.toID)?.name
        let from = state.member(entry.fromID)?.name
        let open = CoreText.text("avoin")
        switch entry.kind {
        case .transferred: return CoreText.format("%@: %@ → %@", title, from ?? open, to ?? open)
        case .transferRequested: return CoreText.format("%@: pyyntö %@ odottaa vastausta", title, to ?? "")
        case .taken: return CoreText.format("%@: %@ otti hoitaakseen", title, to ?? "")
        case .released: return CoreText.format("%@: avattiin kenen tahansa otettavaksi", title)
        case .completed: return CoreText.format("%@: kuitattu hoidetuksi", title)
        case .helpRequested: return CoreText.format("%@: pyydetty apua (%@)", title, entry.note ?? "")
        case .created: return entry.note == HistoryEntry.yearClockNote ? nil : CoreText.format("Uusi: %@", title)
        case .transferDeclined, .transferCancelled, .returned, .reopened: return nil
        }
      }
  }
}
