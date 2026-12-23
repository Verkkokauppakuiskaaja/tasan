import EventKit
import Foundation
import TasanCore
import UIKit

/*
 * Apple Calendar through EventKit. Tasan! writes only into its own
 * "Tasan!" calendar, so the user's own events are never touched,
 * and reads all of the user's calendars for the family calendar
 * view and overlap checks (full access, iOS 17).
 *
 * EventKit sees every account added to the iPhone: iCloud, Outlook
 * and Exchange, Google. The person picks which account holds the
 * Tasan! calendar, so it can live in their Outlook as well as in
 * iCloud, and edits made to it there come back to Tasan!.
 */
final class AppleCalendarService {
  static let calendarTitle = "Tasan!"
  private let store = EKEventStore()
  private let calendarIDKey = "tasan.apple.calendarID"
  private let sourceIDKey = "tasan.apple.sourceID"

  var isAuthorized: Bool {
    EKEventStore.authorizationStatus(for: .event) == .fullAccess
  }

  func requestAccess() async -> Bool {
    (try? await store.requestFullAccessToEvents()) ?? false
  }

  // MARK: Tasan calendar

  /// An account on this iPhone that can hold the Tasan! calendar.
  struct Account: Identifiable, Hashable {
    var id: String
    var title: String
  }

  /// iCloud, Outlook/Exchange, Google and other CalDAV accounts, and "On My iPhone".
  func accounts() -> [Account] {
    guard isAuthorized else { return [] }
    let kinds: [EKSourceType] = [.local, .exchange, .calDAV, .mobileMe]
    return store.sources
      .filter { kinds.contains($0.sourceType) }
      .filter { $0.sourceType == .local || !$0.calendars(for: .event).isEmpty }
      .map { source in
        let title = source.sourceType == .local ? String(localized: "Vain tässä iPhonessa") : source.title
        return Account(id: source.sourceIdentifier, title: title)
      }
  }

  /// The account the person chose, nil = automatic (iCloud first).
  var preferredAccountID: String? {
    get { UserDefaults.standard.string(forKey: sourceIDKey) }
    set {
      UserDefaults.standard.set(newValue, forKey: sourceIDKey)
      UserDefaults.standard.removeObject(forKey: calendarIDKey)
    }
  }

  /// The account the Tasan! calendar is in now.
  var currentAccountID: String? { existingTasanCalendar()?.source.sourceIdentifier }

  /// The app's own calendar if it exists, without creating it.
  func existingTasanCalendar() -> EKCalendar? {
    guard isAuthorized else { return nil }
    if let id = UserDefaults.standard.string(forKey: calendarIDKey), let calendar = store.calendar(withIdentifier: id) {
      return calendar
    }
    let preferred = preferredAccountID
    if let existing = store.calendars(for: .event).first(where: {
      $0.title == Self.calendarTitle && $0.allowsContentModifications && (preferred == nil || $0.source.sourceIdentifier == preferred)
    }) {
      UserDefaults.standard.set(existing.calendarIdentifier, forKey: calendarIDKey)
      return existing
    }
    return nil
  }

  /// Finds or creates the app's own calendar in the chosen account, iCloud by default so it is on all the user's devices.
  func tasanCalendar() throws -> EKCalendar {
    if let existing = existingTasanCalendar() { return existing }
    let calendar = EKCalendar(for: .event, eventStore: store)
    calendar.title = Self.calendarTitle
    calendar.cgColor = UIColor(red: 0x25 / 255, green: 0x60 / 255, blue: 0xF5 / 255, alpha: 1).cgColor
    let sources = store.sources
    calendar.source =
      preferredAccountID.flatMap { id in sources.first { $0.sourceIdentifier == id } }
      ?? sources.first { $0.sourceType == .calDAV && $0.title.lowercased().contains("icloud") }
      ?? store.defaultCalendarForNewEvents?.source
      ?? sources.first { $0.sourceType == .local }
    try store.saveCalendar(calendar, commit: true)
    UserDefaults.standard.set(calendar.calendarIdentifier, forKey: calendarIDKey)
    return calendar
  }

  /// Removes the Tasan! calendar when nothing but Tasan's own entries were ever in it and they are gone.
  func removeTasanCalendarIfEmpty() {
    guard let calendar = existingTasanCalendar() else { return }
    let start = Date().addingTimeInterval(-365 * 86_400)
    let predicate = store.predicateForEvents(withStart: start, end: start.addingTimeInterval(4 * 360 * 86_400), calendars: [calendar])
    if store.events(matching: predicate).isEmpty {
      try? store.removeCalendar(calendar, commit: true)
    }
    UserDefaults.standard.removeObject(forKey: calendarIDKey)
  }

  // MARK: Writing

  /// Creates or updates an event. Returns its identifier.
  func upsert(_ entry: CalendarEntry, existingID: String?) throws -> String {
    let calendar = try tasanCalendar()
    let event = existingID.flatMap { store.event(withIdentifier: $0) } ?? EKEvent(eventStore: store)
    event.calendar = calendar
    event.title = entry.title
    event.notes = entry.notes
    event.location = entry.location
    event.isAllDay = entry.isAllDay
    event.startDate = entry.start
    event.endDate = entry.isAllDay ? entry.start : entry.end
    // The URL marks the event as ours and opens the task from Calendar.
    event.url = entry.deepLink
    event.alarms = entry.alarmOffsetMinutes.map { [EKAlarm(relativeOffset: TimeInterval(-$0 * 60))] }
    try store.save(event, span: .thisEvent, commit: true)
    return event.eventIdentifier
  }

  func delete(eventID: String) {
    guard let event = store.event(withIdentifier: eventID), event.calendar.title == Self.calendarTitle else { return }
    try? store.remove(event, span: .thisEvent, commit: true)
  }

  /// Whether an event still exists, for telling a deletion from an event outside the read range.
  func exists(eventID: String) -> Bool {
    store.event(withIdentifier: eventID) != nil
  }

  /// Everything in the Tasan! calendar: Tasan's own entries and events the person added there.
  /// nil when the calendar does not exist (never made, or deleted in Calendar).
  func tasanEvents(from start: Date, to end: Date) -> [TasanCalendarEvent]? {
    guard let calendar = existingTasanCalendar() else { return nil }
    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [calendar])
    return store.events(matching: predicate).map { event in
      TasanCalendarEvent(
        id: event.eventIdentifier ?? event.calendarItemIdentifier,
        key: event.url.flatMap(CalendarEntry.key(from:)),
        snapshot: CalendarSnapshot(
          title: event.title ?? "",
          location: event.location,
          start: event.startDate,
          end: event.endDate,
          isAllDay: event.isAllDay
        ),
        notes: event.notes,
        modifiedAt: event.lastModifiedDate,
        isRecurring: event.hasRecurrenceRules || event.isDetached
      )
    }
  }

  // MARK: Reading

  /// The user's own events (not Tasan's) in a range.
  func events(from start: Date, to end: Date) -> [ExternalEvent] {
    guard isAuthorized else { return [] }
    let calendars = store.calendars(for: .event).filter { $0.title != Self.calendarTitle }
    guard !calendars.isEmpty else { return [] }
    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
    return store.events(matching: predicate).map {
      ExternalEvent(
        id: "apple:\($0.eventIdentifier ?? UUID().uuidString)",
        title: $0.title ?? "",
        start: $0.startDate,
        end: $0.endDate,
        isAllDay: $0.isAllDay,
        isBusy: $0.availability != .free,
        source: .apple
      )
    }
  }
}

/// What Tasan! writes into a calendar for one task entry.
struct CalendarEntry: Equatable {
  /// "<taskID>|event" or "<taskID>|prep".
  var key: String
  var title: String
  var notes: String?
  var location: String?
  var start: Date
  var end: Date
  var isAllDay: Bool
  var alarmOffsetMinutes: Int?
  var deepLink: URL

  /// What a person could edit in a calendar app, as Tasan! wrote it.
  var snapshot: CalendarSnapshot {
    CalendarSnapshot(title: title, location: location, start: start, end: end, isAllDay: isAllDay)
  }

  var part: CalendarPart { key.hasSuffix("|prep") ? .prep : .event }

  /// The link written into an entry: tasan://task/<id>, with #prep on a preparation entry.
  static func deepLink(taskID: UUID, part: CalendarPart) -> URL {
    URL(string: "tasan://task/\(taskID.uuidString)\(part == .prep ? "#prep" : "")")!
  }

  /// Reads the entry key back from an event's link.
  static func key(from url: URL) -> String? {
    guard url.scheme == "tasan", url.host == "task", let id = UUID(uuidString: url.lastPathComponent) else { return nil }
    return "\(id)|\(url.fragment == "prep" ? "prep" : "event")"
  }

  /// Changes when anything visible changes, so unchanged entries are not rewritten.
  var fingerprint: String {
    [title, notes ?? "", location ?? "", "\(start.timeIntervalSince1970)", "\(end.timeIntervalSince1970)", "\(isAllDay)", "\(alarmOffsetMinutes ?? -1)"]
      .joined(separator: "|")
  }
}

/// An event in the Tasan! calendar as a calendar app left it.
struct TasanCalendarEvent {
  var id: String
  /// The entry key when it is one of Tasan's own entries; nil for an event the person added.
  var key: String?
  var snapshot: CalendarSnapshot
  var notes: String?
  var modifiedAt: Date?
  var isRecurring: Bool
  /// Google reports deleted events for a while; EventKit simply stops returning them.
  var isDeleted = false
}

/// An event from someone's own calendar, read for the family view.
struct ExternalEvent: Identifiable, Equatable {
  enum Source: String { case apple, google }

  var id: String
  var title: String
  var start: Date
  var end: Date
  var isAllDay: Bool
  var isBusy: Bool
  var source: Source
}
