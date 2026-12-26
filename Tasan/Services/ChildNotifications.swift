import Foundation
import TasanCore
import UserNotifications

/*
 * A child's phone: reminders for their own chores at the times a
 * parent picked, and the afternoon homework check for their own
 * homework. Planned a week ahead from `ChildReminder`, replaced on
 * every change, so a ticked chore stops reminding.
 */
extension NotificationService {
  nonisolated static let childPrefix = "child."

  func rescheduleChildReminders(state: FamilyState, childID: UUID?, homework: HomeworkCheckSettings) async {
    let center = UNUserNotificationCenter.current()
    let pending = await center.pendingNotificationRequests()
    center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(Self.childPrefix) })
    guard let childID else { return }

    for reminder in ChildReminder.plan(state: state, childID: childID, homework: homework, now: Date()) {
      let content = UNMutableNotificationContent()
      switch reminder.kind {
      case .chore(let chore):
        content.title = chore.title
        content.body = chore.notes?.nonEmpty ?? String(localized: "Muista tämä tänään. Merkitse tehdyksi Tasanissa.")
      case .homework(let items):
        content.title = String(localized: "Läksyt ja kokeet")
        content.body = items.prefix(5).map { item in
          let day = item.dueDay.relativeText(today: reminder.day).firstUppercased
          return item.kind == .exam ? String(localized: "\(day) KOE · \(item.displayText)") : "\(day) · \(item.displayText)"
        }
        .joined(separator: "\n")
      }
      content.sound = .default
      content.threadIdentifier = "child"
      content.userInfo = ["digest": "child"]
      let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireAt)
      try? await center.add(
        UNNotificationRequest(
          identifier: Self.childPrefix + reminder.key,
          content: content,
          trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        )
      )
    }
  }
}
