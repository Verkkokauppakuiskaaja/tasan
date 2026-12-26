import Foundation

/*
 * What this phone reminds its own user about, worked out here so
 * the rules can be tested without iOS:
 *
 * - A morning summary of the day: what is mine today, what is
 *   still open from earlier days and what nobody has taken yet.
 *   It replaces the old one-banner-per-task at 9:00, so a busy
 *   day is one calm notification instead of five.
 * - Optionally an evening look at tomorrow.
 * - A heads-up before a timed event starts (the hobby at 18:00).
 * - A task's own reminder, when someone picked a time for it.
 * - Follow-up of delegated work (Delegation.swift): a check-in the
 *   day before a task someone handed over, a few evenings of
 *   "vielä kesken" if it runs late, a reminder to answer a waiting
 *   request, and on the delegator's phone one note when the
 *   reminders have not helped.
 *
 * iOS keeps at most 64 pending notifications per app, so the plan
 * fills a budget: the summaries for the next days first, then the
 * nearest event and task reminders.
 */
public struct ReminderSettings: Equatable, Codable, Sendable {
  public var dailyDigestEnabled: Bool
  /// Minutes after midnight.
  public var dailyDigestMinutes: Int
  public var eveningPreviewEnabled: Bool
  public var eveningPreviewMinutes: Int
  /// How long before a timed event to remind; 0 = no reminder.
  public var eventLeadMinutes: Int
  /// Follow-up of delegated tasks, both ways.
  public var followUpEnabled: Bool
  /// When follow-up reminders come, minutes after midnight.
  public var followUpMinutes: Int
  /// How long after a child's chore time an undone chore reaches this parent. -1 = never.
  public var childChoreDelayMinutes: Int

  public init(
    dailyDigestEnabled: Bool = true,
    dailyDigestMinutes: Int = 7 * 60 + 30,
    eveningPreviewEnabled: Bool = false,
    eveningPreviewMinutes: Int = 20 * 60,
    eventLeadMinutes: Int = 60,
    followUpEnabled: Bool = true,
    followUpMinutes: Int = 18 * 60,
    childChoreDelayMinutes: Int = ChoreEscalation.defaultDelayMinutes
  ) {
    self.dailyDigestEnabled = dailyDigestEnabled
    self.dailyDigestMinutes = dailyDigestMinutes
    self.eveningPreviewEnabled = eveningPreviewEnabled
    self.eveningPreviewMinutes = eveningPreviewMinutes
    self.eventLeadMinutes = eventLeadMinutes
    self.followUpEnabled = followUpEnabled
    self.followUpMinutes = followUpMinutes
    self.childChoreDelayMinutes = childChoreDelayMinutes
  }

  /// Settings saved by an older version lack the newer keys; those take their defaults.
  public init(from decoder: Decoder) throws {
    let defaults = ReminderSettings()
    let values = try decoder.container(keyedBy: CodingKeys.self)
    dailyDigestEnabled = try values.decodeIfPresent(Bool.self, forKey: .dailyDigestEnabled) ?? defaults.dailyDigestEnabled
    dailyDigestMinutes = try values.decodeIfPresent(Int.self, forKey: .dailyDigestMinutes) ?? defaults.dailyDigestMinutes
    eveningPreviewEnabled = try values.decodeIfPresent(Bool.self, forKey: .eveningPreviewEnabled) ?? defaults.eveningPreviewEnabled
    eveningPreviewMinutes = try values.decodeIfPresent(Int.self, forKey: .eveningPreviewMinutes) ?? defaults.eveningPreviewMinutes
    eventLeadMinutes = try values.decodeIfPresent(Int.self, forKey: .eventLeadMinutes) ?? defaults.eventLeadMinutes
    followUpEnabled = try values.decodeIfPresent(Bool.self, forKey: .followUpEnabled) ?? defaults.followUpEnabled
    followUpMinutes = try values.decodeIfPresent(Int.self, forKey: .followUpMinutes) ?? defaults.followUpMinutes
    childChoreDelayMinutes = try values.decodeIfPresent(Int.self, forKey: .childChoreDelayMinutes) ?? defaults.childChoreDelayMinutes
  }

  public static let eventLeadChoices = [0, 15, 30, 60, 120]
  /// Choices for `childChoreDelayMinutes`; -1 = never.
  public static let childChoreDelayChoices = [0, 30, 60, 120, 180, 240, -1]
  /// Evenings the receiver hears "vielä kesken" after the day has passed, before Tasan! tells the delegator instead.
  public static let followUpLateDays = 3
  /// A request left unanswered this long gets one reminder at the next follow-up time.
  public static let unansweredAfter: TimeInterval = 20 * 3600
}

/// One person's tasks for one day.
public struct DayDigest: Equatable, Sendable {
  public var day: Day
  /// Tasks to prepare or attend on `day`: timed events in time order first, then the rest.
  public var items: [FamilyTask]
  /// Still open from earlier days.
  public var carriedOver: [FamilyTask]
  /// Nobody has taken these and they need attention by tomorrow.
  public var openForTaking: [FamilyTask]

  /// No summary is sent for the day: nothing of this person's own on it, and nothing whose event (or prep day) passed in the
  /// last `nagDays` days. An old forgotten task stays in the summaries and the app but stops sending one alone.
  public var isEmpty: Bool {
    items.isEmpty && !carriedOver.contains { ($0.eventDay ?? $0.actionDay ?? day) >= day.adding(days: -Self.nagDays) }
  }

  public static let nagDays = 2
  /// What the app badge shows for the day.
  public var count: Int { items.count + carriedOver.count }

  /// True when `task` is preparation for an event on a later day.
  public func isPreparation(_ task: FamilyTask) -> Bool {
    task.eventDay != day
  }

  /// - Parameter fullDay: false leaves out the carried-over and open tasks, for the evening look at tomorrow.
  public static func make(state: FamilyState, memberID: UUID, day: Day, fullDay: Bool = true) -> DayDigest {
    let open = state.tasks.filter { $0.status == .open }
    let mine = open.filter { $0.responsibleID == memberID }

    let items = mine
      .filter { $0.actionDay == day || $0.eventDay == day }
      .sorted { lhs, rhs in
        // Events of the day with a time, in time order, then preparations and all-day items by title.
        let l = lhs.eventDay == day ? lhs.eventMinutes : nil
        let r = rhs.eventDay == day ? rhs.eventMinutes : nil
        switch (l, r) {
        case let (l?, r?) where l != r: return l < r
        case (_?, nil): return true
        case (nil, _?): return false
        default: return lhs.title < rhs.title
        }
      }
    let itemIDs = Set(items.map(\.id))

    guard fullDay else { return DayDigest(day: day, items: items, carriedOver: [], openForTaking: []) }

    let carried = mine
      .filter { !itemIDs.contains($0.id) && ($0.actionDay.map { $0 < day } ?? false) }
      .sorted { ($0.actionDay ?? day) < ($1.actionDay ?? day) }
    let tomorrow = day.adding(days: 1)
    let unowned = open
      .filter { $0.isOpenForTaking && ($0.actionDay.map { $0 <= tomorrow } ?? false) }
      .sorted { ($0.actionDay ?? day) < ($1.actionDay ?? day) }
    return DayDigest(day: day, items: items, carriedOver: carried, openForTaking: unowned)
  }
}

public struct ReminderPlan: Equatable, Sendable {
  public struct Digest: Equatable, Sendable {
    public var digest: DayDigest
    public var fireAt: Date
    /// true = the evening look at tomorrow.
    public var isEveningPreview: Bool
  }

  public enum Reason: Equatable, Sendable {
    /// A time someone picked for the task, or the default 9:00 when summaries are off.
    case taskReminder
    /// `eventLeadMinutes` before a timed event.
    case eventStarts(Date)
    /// The evening before the action day of a task someone handed to this person.
    case checkIn
    /// A handed-over task is this many days past its day.
    case stillOpen(days: Int)
    /// A request to this person has waited for an answer.
    case awaitingAnswer(requestID: UUID)
    /// On the delegator's phone: the receiver's reminders have run out and the task is still open.
    case followUpOverdue(assigneeID: UUID)
  }

  public struct TaskAlert: Equatable, Sendable {
    public var task: FamilyTask
    public var fireAt: Date
    public var reason: Reason
  }

  public var digests: [Digest]
  public var alerts: [TaskAlert]

  /// How many days ahead summaries are planned. The app replans whenever data changes or it opens.
  public static let digestDays = 14

  /// iOS keeps 64 pending notifications; the rest are left for the weekly meeting and a snoozed reminder.
  public static let defaultLimit = 58

  public static func make(
    state: FamilyState,
    memberID: UUID,
    settings: ReminderSettings,
    now: Date,
    limit: Int = defaultLimit,
    calendar: Calendar = .finnish
  ) -> ReminderPlan {
    let today = Day(date: now, calendar: calendar)
    var digests: [Digest] = []

    for offset in 0..<digestDays {
      let day = today.adding(days: offset, calendar: calendar)
      if settings.dailyDigestEnabled {
        let fireAt = day.date(minutes: settings.dailyDigestMinutes, calendar: calendar)
        let digest = DayDigest.make(state: state, memberID: memberID, day: day)
        if fireAt > now && !digest.isEmpty {
          digests.append(Digest(digest: digest, fireAt: fireAt, isEveningPreview: false))
        }
      }
      if settings.eveningPreviewEnabled {
        let fireAt = day.date(minutes: settings.eveningPreviewMinutes, calendar: calendar)
        let digest = DayDigest.make(state: state, memberID: memberID, day: day.adding(days: 1, calendar: calendar), fullDay: false)
        if fireAt > now && !digest.isEmpty {
          digests.append(Digest(digest: digest, fireAt: fireAt, isEveningPreview: true))
        }
      }
    }
    digests.sort { $0.fireAt < $1.fireAt }
    digests = Array(digests.prefix(limit))

    var alerts: [TaskAlert] = []
    for task in state.tasks where task.status == .open && task.responsibleID == memberID {
      if let reminder = task.reminder {
        if reminder > now { alerts.append(TaskAlert(task: task, fireAt: reminder, reason: .taskReminder)) }
      } else if !settings.dailyDigestEnabled, let date = task.reminderDate(calendar: calendar), date > now {
        alerts.append(TaskAlert(task: task, fireAt: date, reason: .taskReminder))
      }
      if settings.eventLeadMinutes > 0, let day = task.eventDay, let minutes = task.eventMinutes {
        let start = day.date(minutes: minutes, calendar: calendar)
        let fireAt = start.addingTimeInterval(TimeInterval(-settings.eventLeadMinutes * 60))
        // A reminder the person set themselves close to the start already does the job.
        let covered = task.reminder.map { $0 >= fireAt && $0 <= start } ?? false
        if fireAt > now && !covered {
          alerts.append(TaskAlert(task: task, fireAt: fireAt, reason: .eventStarts(start)))
        }
      }
    }
    if settings.followUpEnabled {
      alerts += followUpAlerts(state: state, memberID: memberID, settings: settings, now: now, calendar: calendar)
    }
    alerts.sort { $0.fireAt < $1.fireAt }
    alerts = Array(alerts.prefix(max(0, limit - digests.count)))
    return ReminderPlan(digests: digests, alerts: alerts)
  }

  static func followUpAlerts(state: FamilyState, memberID: UUID, settings: ReminderSettings, now: Date, calendar: Calendar) -> [TaskAlert] {
    var alerts: [TaskAlert] = []
    let at = { (day: Day) in day.date(minutes: settings.followUpMinutes, calendar: calendar) }
    let lateDays = ReminderSettings.followUpLateDays

    for task in state.tasks where task.status == .open && task.isDelegated {
      guard let day = task.actionDay else { continue }
      if task.responsibleID == memberID {
        // The receiver: the evening before, then a few evenings while it is late.
        let checkIn = at(day.adding(days: -1, calendar: calendar))
        if checkIn > now { alerts.append(TaskAlert(task: task, fireAt: checkIn, reason: .checkIn)) }
        for late in 1...lateDays {
          let fireAt = at(day.adding(days: late, calendar: calendar))
          if fireAt > now { alerts.append(TaskAlert(task: task, fireAt: fireAt, reason: .stillOpen(days: late))) }
        }
      } else if task.delegatedByID == memberID, let assignee = task.responsibleID {
        // The delegator hears once, when the reminders have not helped.
        let fireAt = at(day.adding(days: lateDays + 1, calendar: calendar))
        if fireAt > now { alerts.append(TaskAlert(task: task, fireAt: fireAt, reason: .followUpOverdue(assigneeID: assignee))) }
      }
    }

    for request in state.pendingTransfers(to: memberID) where request.requestedByID != memberID {
      guard case let .task(id) = request.subject, let task = state.task(id), task.status == .open else { continue }
      let due = request.createdAt.addingTimeInterval(ReminderSettings.unansweredAfter)
      var day = Day(date: due, calendar: calendar)
      if at(day) < due { day = day.adding(days: 1, calendar: calendar) }
      let fireAt = at(day)
      if fireAt > now { alerts.append(TaskAlert(task: task, fireAt: fireAt, reason: .awaitingAnswer(requestID: request.id))) }
    }
    return alerts
  }
}
