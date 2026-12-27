import Foundation
import TasanCore
import UIKit
import UserNotifications

/*
 * Two kinds of notifications, both posted on the phone of the
 * person they concern:
 *
 * - Reminders for this user's own tasks, scheduled locally from
 *   `ReminderPlan`: a morning summary of the day, optionally an
 *   evening look at tomorrow, a heads-up before timed events and
 *   reminders at times picked for a task. Task reminders have
 *   Done and "in an hour" buttons. When a task moves to the other
 *   adult, this phone drops its reminders and theirs schedules
 *   them after syncing.
 * - Follow-up of handed-over tasks: the plan's check-ins and
 *   "vielä kesken" reminders here, and two announcements that
 *   come from the other phone's changes: a "Muistuta nyt" to this
 *   user, and a task this user handed over being done.
 * - Responsibility requests and answers. CloudKit wakes the phone
 *   with a silent push when the shared zone changes; the app then
 *   notices a new request addressed to this user and shows it with
 *   Accept / Decline buttons.
 */
@MainActor
final class NotificationService: NSObject {
  static let transferCategory = "TRANSFER_REQUEST"
  static let acceptAction = "ACCEPT"
  static let declineAction = "DECLINE"
  static let taskCategory = "TASK_REMINDER"
  static let doneAction = "DONE"
  static let snoozeAction = "SNOOZE"
  private static let reminderPrefix = "reminder."
  private static let eventPrefix = "event."
  private static let digestPrefix = "digest."
  private static let snoozePrefix = "snooze."
  private static let followUpPrefix = "followup."
  private static let choreLatePrefix = "chorelate."
  private static let plannedPrefixes = [reminderPrefix, eventPrefix, digestPrefix, followUpPrefix, choreLatePrefix]

  private let center = UNUserNotificationCenter.current()

  /// Set by the app model to act on notification buttons.
  var onTransferAction: ((UUID, Bool) -> Void)?
  var onOpenTask: ((UUID) -> Void)?
  var onOpenMeeting: (() -> Void)?
  var onCompleteTask: ((UUID) -> Void)?
  var onOpenToday: (() -> Void)?
  /// The afternoon homework check (false) or something shared into the homework inbox (true).
  var onOpenHomework: ((_ importing: Bool) -> Void)?
  /// An exam reminder: open "Läksyapu" for that exam.
  var onOpenHomeworkHelp: ((UUID) -> Void)?

  override init() {
    super.init()
    center.delegate = self
    let accept = UNNotificationAction(identifier: Self.acceptAction, title: String(localized: "Hyväksy"), options: [.authenticationRequired])
    let decline = UNNotificationAction(identifier: Self.declineAction, title: String(localized: "Kieltäydy"), options: [.destructive])
    let done = UNNotificationAction(identifier: Self.doneAction, title: String(localized: "Tehty"), options: [])
    let later = UNNotificationAction(identifier: Self.snoozeAction, title: String(localized: "Muistuta tunnin päästä"), options: [])
    center.setNotificationCategories([
      UNNotificationCategory(identifier: Self.transferCategory, actions: [accept, decline], intentIdentifiers: []),
      UNNotificationCategory(identifier: Self.taskCategory, actions: [done, later], intentIdentifiers: []),
    ])
  }

  func requestAuthorization() async -> Bool {
    let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    UIApplication.shared.registerForRemoteNotifications()
    return granted
  }

  // MARK: Reminders

  /// Replaces the summaries and task reminders with the current plan. iOS keeps at most 64 pending notifications.
  ///
  /// `reserved` is how many other planned notifications (the homework checks) must still fit.
  func rescheduleReminders(state: FamilyState, me: UUID?, settings: ReminderSettings, reserved: Int = 0) async {
    let pending = await center.pendingNotificationRequests()
    let stillMine = Set(state.tasks.filter { $0.status == .open && $0.responsibleID == me }.map { Self.snoozePrefix + $0.id.uuidString })
    center.removePendingNotificationRequests(
      withIdentifiers: pending.map(\.identifier).filter { id in
        Self.plannedPrefixes.contains { id.hasPrefix($0) } || (id.hasPrefix(Self.snoozePrefix) && !stillMine.contains(id))
      }
    )
    guard let me else { return }

    // A child's chore still undone a while after its time (this phone's setting): one notice to the parent.
    let lateChores = ChoreEscalation.upcoming(in: state, delayMinutes: settings.childChoreDelayMinutes)
    for item in lateChores {
      let content = UNMutableNotificationContent()
      let child = state.member(item.occurrence.memberID)?.name ?? ""
      content.title = String(localized: "\(child): jäi tekemättä")
      content.body = item.occurrence.chore.title
      content.sound = .default
      try? await center.add(UNNotificationRequest(identifier: Self.choreLatePrefix + item.id, content: content, trigger: Self.trigger(at: item.at)))
    }

    let plan = ReminderPlan.make(state: state, memberID: me, settings: settings, now: Date(), limit: max(0, ReminderPlan.defaultLimit - reserved - lateChores.count))
    for item in plan.digests {
      let content = Self.digestContent(item, state: state)
      let id = Self.digestPrefix + item.digest.day.description + (item.isEveningPreview ? ".evening" : "")
      try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: Self.trigger(at: item.fireAt)))
    }
    for alert in plan.alerts {
      let content = UNMutableNotificationContent()
      content.title = state.displayTitle(of: alert.task)
      content.sound = .default
      content.categoryIdentifier = Self.taskCategory
      content.userInfo = ["taskID": alert.task.id.uuidString]
      let prefix: String
      switch alert.reason {
      case .taskReminder:
        content.body = Self.reminderBody(alert.task)
        prefix = Self.reminderPrefix
      case let .eventStarts(start):
        content.body = [String(localized: "Alkaa klo \(DateText.time(start))"), alert.task.location].compactMap { $0 }.joined(separator: " · ")
        prefix = Self.eventPrefix
      default:
        Self.fillFollowUp(content, alert: alert, state: state)
        prefix = Self.followUpPrefix + Self.followUpKey(alert.reason) + "."
      }
      try? await center.add(UNNotificationRequest(identifier: prefix + alert.task.id.uuidString, content: content, trigger: Self.trigger(at: alert.fireAt)))
    }
  }

  /// "Muistuta tunnin päästä": the same reminder again in an hour.
  private func snooze(title: String, body: String, taskID: UUID) async {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    content.categoryIdentifier = Self.taskCategory
    content.userInfo = ["taskID": taskID.uuidString]
    try? await center.add(
      UNNotificationRequest(
        identifier: Self.snoozePrefix + taskID.uuidString,
        content: content,
        trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false)
      )
    )
  }

  private static func trigger(at date: Date) -> UNCalendarNotificationTrigger {
    UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date), repeats: false)
  }

  /// One calm summary instead of a banner per task: the first few tasks by name, the rest as counts.
  private static func digestContent(_ item: ReminderPlan.Digest, state: FamilyState) -> UNMutableNotificationContent {
    let digest = item.digest
    let shown = 4
    var lines = digest.items.prefix(shown).map { task -> String in
      let title = state.displayTitle(of: task)
      if digest.isPreparation(task), let event = task.eventDay {
        return String(localized: "\(title) – valmistelu, tapahtuma \(DateText.weekdayDayMonth(event))")
      }
      if let minutes = task.eventMinutes {
        return "\(DateText.time(minutes: minutes)) \(title)"
      }
      return title
    }
    if digest.items.count > shown {
      lines.append(String(localized: "+ \(digest.items.count - shown) muuta"))
    }
    if !digest.carriedOver.isEmpty {
      lines.append(String(localized: "Kesken aiemmilta päiviltä: \(digest.carriedOver.count)"))
    }
    if !digest.openForTaking.isEmpty {
      lines.append(String(localized: "Avoimia, kuka ottaa: \(digest.openForTaking.count)"))
    }

    let content = UNMutableNotificationContent()
    if item.isEveningPreview {
      content.title = String(localized: "Huomisen tehtäväsi")
    } else {
      content.title = digest.items.isEmpty ? String(localized: "Kesken olevat tehtäväsi") : String(localized: "Päivän tehtäväsi")
      // The badge follows the day even when the app stays closed.
      content.badge = NSNumber(value: digest.count)
    }
    content.body = lines.joined(separator: "\n")
    content.sound = .default
    content.threadIdentifier = "digest"
    content.userInfo = ["digest": digest.day.description]
    return content
  }

  // MARK: Follow-up

  private static func followUpKey(_ reason: ReminderPlan.Reason) -> String {
    switch reason {
    case .checkIn: return "checkin"
    case let .stillOpen(days): return "late\(days)"
    case .awaitingAnswer: return "answer"
    case .followUpOverdue: return "overdue"
    case .taskReminder, .eventStarts: return "task"
    }
  }

  /// Where a handed-over task stands: the next step and how many are done, or when it is.
  private static func progressBody(_ task: FamilyTask) -> String {
    if let progress = task.stepProgress {
      if let next = task.nextStep {
        return String(localized: "Seuraavaksi: \(next.title) (\(progress.done)/\(progress.total) tehty)")
      }
      return String(localized: "Kaikki askeleet tehty. Kuittaa hoidetuksi.")
    }
    return reminderBody(task)
  }

  private static func fillFollowUp(_ content: UNMutableNotificationContent, alert: ReminderPlan.TaskAlert, state: FamilyState) {
    let title = state.displayTitle(of: alert.task)
    let from = state.member(alert.task.delegatedByID)?.name ?? String(localized: "Perheenjäsen")
    switch alert.reason {
    case .checkIn:
      content.title = String(localized: "Huomenna: \(title)")
      content.body = progressBody(alert.task)
    case .stillOpen:
      content.title = String(localized: "Vielä kesken: \(title)")
      content.body = progressBody(alert.task)
    case let .awaitingAnswer(requestID):
      let request = state.transfers.first { $0.id == requestID }
      let asker = state.member(request?.requestedByID)?.name ?? from
      content.title = String(localized: "Odottaa vastaustasi: \(title)")
      content.body = String(localized: "\(asker) pyysi sinua ottamaan tämän. Vastaa, niin kumpikin tietää, kuka hoitaa.")
      content.categoryIdentifier = transferCategory
      content.userInfo = ["transferID": requestID.uuidString, "taskID": alert.task.id.uuidString]
    case let .followUpOverdue(assigneeID):
      let assignee = state.member(assigneeID)?.name ?? String(localized: "Perheenjäsen")
      content.title = String(localized: "Vielä kesken: \(title)")
      content.body = String(localized: "\(assignee) on saanut muistutuksen muutamana iltana. Ehkä sovitte tästä viikkopalaverissa?")
      // Only tapping to open: Done belongs to the person doing it.
      content.categoryIdentifier = ""
    case .taskReminder, .eventStarts:
      break
    }
  }

  /*
   * Changes made on the other phone that this user should hear
   * about once: a "Muistuta nyt" for this user's task, and a task
   * this user handed over getting done.
   */
  func announceFollowUps(state: FamilyState, me: UUID?) {
    guard let me else { return }
    var notified = DeviceSettings.notifiedFollowUps
    let recent = Date().addingTimeInterval(-86_400)

    for task in state.tasks {
      if task.status == .open, task.responsibleID == me, let nudged = task.nudgedAt, nudged > recent, task.delegatedByID != me {
        let key = "nudge.\(task.id.uuidString).\(Int(nudged.timeIntervalSince1970))"
        if notified.insert(key).inserted {
          let from = state.member(task.delegatedByID)?.name ?? String(localized: "Perheenjäsen")
          let content = UNMutableNotificationContent()
          content.title = String(localized: "Muistutus: \(state.displayTitle(of: task))")
          content.body = String(localized: "\(from) toivoi, että Tasan! muistuttaa tästä.") + "\n" + Self.progressBody(task)
          content.sound = .default
          content.categoryIdentifier = Self.taskCategory
          content.userInfo = ["taskID": task.id.uuidString]
          center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
        }
      }
      if task.status == .done, task.delegatedByID == me, let doneBy = task.completedByID, doneBy != me,
        let completed = task.completedAt, completed > recent
      {
        let key = "done.\(task.id.uuidString).\(Int(completed.timeIntervalSince1970))"
        if notified.insert(key).inserted {
          let content = UNMutableNotificationContent()
          content.title = String(localized: "\(state.member(doneBy)?.name ?? String(localized: "Perheenjäsen")) hoiti tehtävän")
          content.body = state.displayTitle(of: task)
          content.sound = .default
          content.userInfo = ["taskID": task.id.uuidString]
          center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
        }
      }
    }
    DeviceSettings.notifiedFollowUps = notified
  }

  private static func reminderBody(_ task: FamilyTask) -> String {
    guard let event = task.eventDay else { return String(localized: "Muistutus Tasan!-sovelluksesta") }
    if let prep = task.prepDay, prep != event {
      return String(localized: "Valmistelu tänään, tapahtuma \(DateText.dayMonth(event))")
    }
    return String(localized: "Tapahtuma \(DateText.dayMonth(event))")
  }

  // MARK: Family meeting

  /// Weekly reminder at the chosen time, monthly on the last Sunday of the month.
  func scheduleMeetingReminders(family: Family?) async {
    center.removePendingNotificationRequests(withIdentifiers: ["meeting.weekly", "meeting.monthly"])
    guard let family else { return }

    if family.weeklyMeeting.enabled {
      let content = UNMutableNotificationContent()
      content.title = String(localized: "Viikkopalaveri")
      content.body = String(localized: "Käykää yhdessä läpi seuraavat 7 päivää. Noin 15 minuuttia.")
      content.sound = .default
      content.userInfo = ["meeting": "weekly"]
      var parts = DateComponents()
      // DateComponents weekday: 1 = Sunday.
      parts.weekday = family.weeklyMeeting.weekday == 7 ? 1 : family.weeklyMeeting.weekday + 1
      parts.hour = family.weeklyMeeting.minutes / 60
      parts.minute = family.weeklyMeeting.minutes % 60
      try? await center.add(
        UNNotificationRequest(identifier: "meeting.weekly", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: true))
      )
    }

    if family.monthlyMeetingEnabled {
      let today = Day.today()
      var target = FinnishCalendar.nthWeekday(-1, weekday: 7, month: today.month, year: today.year) ?? today
      if target < today {
        let next = today.month == 12 ? (today.year + 1, 1) : (today.year, today.month + 1)
        target = FinnishCalendar.nthWeekday(-1, weekday: 7, month: next.1, year: next.0) ?? today
      }
      let content = UNMutableNotificationContent()
      content.title = String(localized: "Kuukausipalaveri")
      content.body = String(localized: "Isommat hankinnat, juhlat, lomat ja vuosikellon tulevat asiat. Noin 30 minuuttia.")
      content.sound = .default
      content.userInfo = ["meeting": "monthly"]
      let date = target.date(minutes: family.weeklyMeeting.minutes)
      let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
      try? await center.add(
        UNNotificationRequest(identifier: "meeting.monthly", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
      )
    }
  }

  // MARK: Requests

  /// Announces new requests to this user and answers to this user's requests, once each.
  func announceTransfers(state: FamilyState, me: UUID?) {
    guard let me else { return }
    var notified = DeviceSettings.notifiedTransferIDs

    for request in state.transfers {
      let key = "\(request.id.uuidString).\(request.status.rawValue)"
      guard !notified.contains(key) else { continue }
      notified.insert(key)
      // Our own actions and anything older than a day are not news.
      guard request.modifiedAt > Date().addingTimeInterval(-86_400) else { continue }

      let title = state.subjectTitle(request.subject)
      let from = state.member(request.requestedByID)?.name ?? String(localized: "Perheenjäsen")
      let to = state.member(request.toID)?.name ?? String(localized: "Perheenjäsen")
      let content = UNMutableNotificationContent()
      content.sound = .default
      content.userInfo = ["transferID": request.id.uuidString]

      switch request.status {
      case .pending where request.toID == me && request.requestedByID != me:
        content.title = String(localized: "\(from) pyytää: \(title)")
        content.body = request.message
          ?? (request.returnDay.map { String(localized: "Väliaikainen siirto \(DateText.dayMonth($0)) asti") } ?? String(localized: "Voitko ottaa tämän vastuun?"))
        content.categoryIdentifier = Self.transferCategory
      case .accepted where request.requestedByID == me && request.toID != me:
        content.title = String(localized: "\(to) otti vastuun")
        content.body = title
      case .declined where request.requestedByID == me:
        content.title = String(localized: "\(to) ei voi ottaa")
        content.body = String(localized: "\(title) pysyy ennallaan.")
      default:
        continue
      }
      center.add(UNNotificationRequest(identifier: "transfer.\(key)", content: content, trigger: nil))
    }
    DeviceSettings.notifiedTransferIDs = notified
  }

  /// Marks everything currently known as already announced, e.g. right after joining a family.
  func markAllTransfersSeen(state: FamilyState) {
    DeviceSettings.notifiedTransferIDs = Set(state.transfers.map { "\($0.id.uuidString).\($0.status.rawValue)" })
    DeviceSettings.notifiedFollowUps = Set(
      state.tasks.compactMap { task in task.nudgedAt.map { "nudge.\(task.id.uuidString).\(Int($0.timeIntervalSince1970))" } }
        + state.tasks.compactMap { task in task.completedAt.map { "done.\(task.id.uuidString).\(Int($0.timeIntervalSince1970))" } }
    )
  }

  func updateBadge(count: Int) {
    center.setBadgeCount(count)
  }
}

/*
 * The completion-handler forms on purpose. The async forms are not
 * main-actor methods, so UIKit got their completion back on a
 * background thread, and when the tap had just launched the app
 * that ended in "Call must be made on main thread". UIKit calls
 * these on the main thread; the work and the completion stay there.
 */
extension NotificationService: UNUserNotificationCenterDelegate {
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .sound, .list])
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    let tap = NotificationTap(
      action: response.actionIdentifier,
      transferID: (info["transferID"] as? String).flatMap(UUID.init(uuidString:)),
      taskID: (info["taskID"] as? String).flatMap(UUID.init(uuidString:)),
      isMeeting: info["meeting"] != nil,
      isDigest: info["digest"] != nil,
      title: response.notification.request.content.title,
      body: response.notification.request.content.body,
      isHomework: info[Self.homeworkKey] != nil,
      isHomeworkInbox: info[HomeworkInbox.notificationKey] != nil,
      helpID: (info[Self.homeworkHelpKey] as? String).flatMap(UUID.init(uuidString:))
    )
    if Thread.isMainThread {
      MainActor.assumeIsolated {
        handle(tap)
        completionHandler()
      }
    } else {
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self.handle(tap)
          completionHandler()
        }
      }
    }
  }

  private func handle(_ tap: NotificationTap) {
    if let transferID = tap.transferID, tap.action == Self.acceptAction || tap.action == Self.declineAction {
      onTransferAction?(transferID, tap.action == Self.acceptAction)
    } else if let taskID = tap.taskID, tap.action == Self.doneAction {
      onCompleteTask?(taskID)
    } else if let taskID = tap.taskID, tap.action == Self.snoozeAction {
      Task { await snooze(title: tap.title, body: tap.body, taskID: taskID) }
    } else if let taskID = tap.taskID {
      onOpenTask?(taskID)
    } else if tap.isMeeting {
      onOpenMeeting?()
    } else if let helpID = tap.helpID {
      onOpenHomeworkHelp?(helpID)
    } else if tap.isDigest {
      onOpenToday?()
    } else if tap.isHomework || tap.isHomeworkInbox {
      onOpenHomework?(tap.isHomeworkInbox)
    }
  }
}

/// What a tapped notification asks for, read out of the response.
private struct NotificationTap {
  var action: String
  var transferID: UUID?
  var taskID: UUID?
  var isMeeting: Bool
  var isDigest: Bool
  var title: String
  var body: String
  var isHomework: Bool
  var isHomeworkInbox: Bool
  var helpID: UUID?
}
