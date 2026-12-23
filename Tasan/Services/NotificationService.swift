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
  private static let plannedPrefixes = [reminderPrefix, eventPrefix, digestPrefix]

  private let center = UNUserNotificationCenter.current()

  /// Set by the app model to act on notification buttons.
  var onTransferAction: ((UUID, Bool) -> Void)?
  var onOpenTask: ((UUID) -> Void)?
  var onOpenMeeting: (() -> Void)?
  var onCompleteTask: ((UUID) -> Void)?
  var onOpenToday: (() -> Void)?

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
  func rescheduleReminders(state: FamilyState, me: UUID?, settings: ReminderSettings) async {
    let pending = await center.pendingNotificationRequests()
    let stillMine = Set(state.tasks.filter { $0.status == .open && $0.responsibleID == me }.map { Self.snoozePrefix + $0.id.uuidString })
    center.removePendingNotificationRequests(
      withIdentifiers: pending.map(\.identifier).filter { id in
        Self.plannedPrefixes.contains { id.hasPrefix($0) } || (id.hasPrefix(Self.snoozePrefix) && !stillMine.contains(id))
      }
    )
    guard let me else { return }

    let plan = ReminderPlan.make(state: state, memberID: me, settings: settings, now: Date())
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
  }

  func updateBadge(count: Int) {
    center.setBadgeCount(count)
  }
}

extension NotificationService: UNUserNotificationCenterDelegate {
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .sound, .list]
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    let info = response.notification.request.content.userInfo
    let action = response.actionIdentifier
    let transferID = (info["transferID"] as? String).flatMap(UUID.init(uuidString:))
    let taskID = (info["taskID"] as? String).flatMap(UUID.init(uuidString:))
    let isMeeting = info["meeting"] != nil
    let isDigest = info["digest"] != nil
    let title = response.notification.request.content.title
    let body = response.notification.request.content.body
    await MainActor.run {
      if let transferID, action == Self.acceptAction || action == Self.declineAction {
        onTransferAction?(transferID, action == Self.acceptAction)
      } else if let taskID, action == Self.doneAction {
        onCompleteTask?(taskID)
      } else if let taskID, action == Self.snoozeAction {
        Task { await snooze(title: title, body: body, taskID: taskID) }
      } else if let taskID {
        onOpenTask?(taskID)
      } else if isMeeting {
        onOpenMeeting?()
      } else if isDigest {
        onOpenToday?()
      }
    }
  }
}
