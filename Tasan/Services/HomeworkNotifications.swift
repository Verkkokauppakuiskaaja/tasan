import Foundation
import TasanCore
import UserNotifications

/*
 * The afternoon homework check: at the chosen time (15:00 by
 * default), one notification listing the homework and exams due in
 * the next two school days on this adult's list. Planned a week
 * ahead from `HomeworkCheck`, replaced whenever the data changes or
 * the app opens. Only this phone's own list: the other adult's
 * phone plans theirs.
 */
extension NotificationService {
  nonisolated static let homeworkPrefix = "homework.check."
  nonisolated static let homeworkKey = "homework"

  /// Returns how many checks are now pending, so the other reminders can leave room for them.
  @discardableResult
  func rescheduleHomeworkChecks(state: FamilyState, me: UUID?, settings: HomeworkCheckSettings) async -> Int {
    let center = UNUserNotificationCenter.current()
    let pending = await center.pendingNotificationRequests()
    center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(Self.homeworkPrefix) })
    guard let me else { return 0 }

    let checks = HomeworkCheck.plan(state: state, ownerID: me, settings: settings, now: Date())
    for check in checks {
      let content = Self.homeworkContent(check, state: state)
      let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: check.fireAt)
      try? await center.add(
        UNNotificationRequest(
          identifier: Self.homeworkPrefix + check.day.description,
          content: content,
          trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        )
      )
    }
    return checks.count
  }

  /// "Läksyt: Liisa" with one line per item: day, subject and what to do, exams marked.
  private static func homeworkContent(_ check: HomeworkCheck, state: FamilyState) -> UNMutableNotificationContent {
    let children = Set(check.items.compactMap(\.childID)).compactMap { state.member($0)?.name }.sorted()
    let shown = 5
    var lines = check.items.prefix(shown).map { item -> String in
      let day = item.dueDay.relativeText(today: check.day).firstUppercased
      let name = children.count > 1 ? (state.member(item.childID)?.name).map { "\($0): " } ?? "" : ""
      switch item.kind {
      case .exam: return String(localized: "\(day) KOE · \(name)\(item.displayText)")
      case .homework: return "\(day) · \(name)\(item.displayText)"
      }
    }
    if check.items.count > shown {
      lines.append(String(localized: "+ \(check.items.count - shown) muuta"))
    }

    let content = UNMutableNotificationContent()
    content.title = children.isEmpty
      ? String(localized: "Läksyt ja kokeet")
      : String(localized: "Läksyt ja kokeet: \(children.joined(separator: ", "))")
    content.body = lines.joined(separator: "\n")
    content.sound = .default
    content.threadIdentifier = "homework"
    content.userInfo = [Self.homeworkKey: check.day.description]
    return content
  }
}

extension String {
  /// "Huomenna" from "huomenna", leaving the rest alone.
  var firstUppercased: String { prefix(1).uppercased() + dropFirst() }
}
