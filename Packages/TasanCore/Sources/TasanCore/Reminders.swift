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

  public init(
    dailyDigestEnabled: Bool = true,
    dailyDigestMinutes: Int = 7 * 60 + 30,
    eveningPreviewEnabled: Bool = false,
    eveningPreviewMinutes: Int = 20 * 60,
    eventLeadMinutes: Int = 60
  ) {
    self.dailyDigestEnabled = dailyDigestEnabled
    self.dailyDigestMinutes = dailyDigestMinutes
    self.eveningPreviewEnabled = eveningPreviewEnabled
    self.eveningPreviewMinutes = eveningPreviewMinutes
    self.eventLeadMinutes = eventLeadMinutes
  }

  public static let eventLeadChoices = [0, 15, 30, 60, 120]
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

  public static func make(
    state: FamilyState,
    memberID: UUID,
    settings: ReminderSettings,
    now: Date,
    limit: Int = 58,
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
    alerts.sort { $0.fireAt < $1.fireAt }
    alerts = Array(alerts.prefix(max(0, limit - digests.count)))
    return ReminderPlan(digests: digests, alerts: alerts)
  }
}
