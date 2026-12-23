import Foundation

/*
 * A calendar the family subscribes to: the football club's games,
 * the school's term dates, a parent's published work calendar.
 * The subscription is shared with the whole family; each phone
 * fetches the feed itself and nothing is written back to it.
 * An occurrence becomes a family task only when someone chooses
 * "Tee tehtäväksi", and that task then follows the feed: when the
 * club moves the game, the task and its preparation day move too.
 */
public struct CalendarSubscription: FamilyRecord {
  public static let recordType = "CalendarSubscription"

  public var id: UUID
  public var name: String
  /// As the user pasted it; webcal:// is fetched over https.
  public var url: String
  /// The child (or adult, for a work calendar) the events are about.
  public var subjectMemberID: UUID?
  /// Tasks made from this calendar go to this area, and so to its owner.
  public var areaKind: AreaKind?
  public var enabled: Bool
  public var addedByID: UUID?
  public var modifiedAt: Date

  public init(
    id: UUID = UUID(),
    name: String,
    url: String,
    subjectMemberID: UUID? = nil,
    areaKind: AreaKind? = nil,
    enabled: Bool = true,
    addedByID: UUID? = nil,
    modifiedAt: Date = Date()
  ) {
    self.id = id
    self.name = name
    self.url = url
    self.subjectMemberID = subjectMemberID
    self.areaKind = areaKind
    self.enabled = enabled
    self.addedByID = addedByID
    self.modifiedAt = modifiedAt
  }

  /// The address to fetch: webcal:// and webcals:// become https://, a bare host gets https://.
  public var fetchURL: URL? { Self.fetchURL(for: url) }

  public static func fetchURL(for text: String) -> URL? {
    var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return nil }
    let lower = value.lowercased()
    if lower.hasPrefix("webcals://") {
      value = "https://" + value.dropFirst("webcals://".count)
    } else if lower.hasPrefix("webcal://") {
      value = "https://" + value.dropFirst("webcal://".count)
    } else if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
      value = "https://" + value
    }
    guard let url = URL(string: value), let host = url.host, host.contains(".") else { return nil }
    return url
  }

  /// "<subscription>|<occurrence key>", stored on a task made from an occurrence.
  public func externalKey(for occurrence: CalendarOccurrence) -> String {
    "\(id.uuidString)|\(occurrence.key)"
  }
}

public extension FamilyTask {
  /// The subscription this task was made from, if any.
  var subscriptionID: UUID? {
    externalKey.flatMap { $0.split(separator: "|", maxSplits: 1).first }.flatMap { UUID(uuidString: String($0)) }
  }
}

public extension FamilyState {
  func subscription(_ id: UUID?) -> CalendarSubscription? {
    guard let id else { return nil }
    return subscriptions.first { $0.id == id }
  }

  func task(externalKey: String) -> FamilyTask? {
    tasks.first { $0.externalKey == externalKey }
  }

  /// A task draft for "Tee tehtäväksi". Goes to the owner of the subscription's area when there is one.
  func taskDraft(from occurrence: CalendarOccurrence, in subscription: CalendarSubscription, fallbackResponsibleID: UUID?) -> FamilyTask {
    let area = subscription.areaKind.flatMap { kind in
      areas.first { $0.kind == kind && $0.enabled && $0.subjectMemberID == subscription.subjectMemberID && subscription.subjectMemberID != nil }
        ?? areas.first { $0.kind == kind && $0.enabled && $0.subjectMemberID == nil }
    }
    let subject = member(subscription.subjectMemberID)
    return FamilyTask(
      title: occurrence.title,
      notes: occurrence.notes,
      areaID: area?.id,
      responsibleID: area?.ownerID ?? fallbackResponsibleID,
      subjectMemberID: subject?.role.isAdult == true ? nil : subject?.id,
      eventDay: occurrence.day,
      eventMinutes: occurrence.minutes,
      eventDurationMinutes: occurrence.durationMinutes,
      location: occurrence.location,
      externalKey: subscription.externalKey(for: occurrence)
    )
  }

  /*
   * Moves the open tasks made from this subscription to where the
   * feed now has them. The title and notes are left alone, since
   * the family may have reworded them; an occurrence missing from
   * the feed is left alone too, since feeds often drop past or
   * far-off events. Returns the tasks that changed.
   */
  @discardableResult
  mutating func followSubscription(_ subscriptionID: UUID, occurrences: [CalendarOccurrence], now: Date = Date()) -> [UUID] {
    let byKey = Dictionary(occurrences.map { ("\(subscriptionID.uuidString)|\($0.key)", $0) }, uniquingKeysWith: { first, _ in first })
    var changed: [UUID] = []
    for task in tasks where task.status == .open && task.subscriptionID == subscriptionID {
      guard let key = task.externalKey, let occurrence = byKey[key] else { continue }
      var updated = task
      let oldDay = task.eventDay
      updated.eventDay = occurrence.day
      updated.eventMinutes = occurrence.minutes
      updated.eventDurationMinutes = occurrence.durationMinutes ?? task.eventDurationMinutes
      if occurrence.isAllDay { updated.eventDurationMinutes = nil }
      if let location = occurrence.location { updated.location = location }
      if let oldDay, let prep = task.prepDay {
        updated.prepDay = prep.adding(days: oldDay.days(until: occurrence.day))
      }
      if updated != task {
        save(updated, now: now)
        changed.append(task.id)
      }
    }
    return changed
  }
}

// MARK: - Two-way calendar sync

/// Which of a task's two calendar entries an event is.
public enum CalendarPart: String, Codable, Sendable {
  case event
  case prep
}

/// The fields of a calendar event that a person can change in a calendar app and Tasan! takes back.
public struct CalendarSnapshot: Codable, Equatable, Sendable {
  public var title: String
  public var location: String?
  public var start: Date
  public var end: Date
  public var isAllDay: Bool

  public init(title: String, location: String?, start: Date, end: Date, isAllDay: Bool) {
    self.title = title
    self.location = location
    self.start = start
    self.end = end
    self.isAllDay = isAllDay
  }

  /// Same as far as the task is concerned. A preparation entry is only its day.
  public func matches(_ other: CalendarSnapshot, part: CalendarPart) -> Bool {
    let sameDay = Day(date: start) == Day(date: other.start)
    if part == .prep { return sameDay }
    guard isAllDay == other.isAllDay else { return false }
    let sameTime = isAllDay ? sameDay : abs(start.timeIntervalSince(other.start)) < 60 && abs(end.timeIntervalSince(other.end)) < 60
    let cleanTitle = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
    let cleanLocation = { (text: String?) in text?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyValue }
    return sameTime && cleanTitle(title) == cleanTitle(other.title) && cleanLocation(location) == cleanLocation(other.location)
  }
}

/*
 * Two-way sync, kept safe: Tasan! only ever writes to its own
 * "Tasan!" calendar, so a person's own events are never changed.
 * What flows back are edits made to Tasan's events in a calendar
 * app (moved, retimed, renamed, new place), and new events the
 * person adds to the Tasan! calendar, which become their tasks.
 * When both sides changed since the last sync, the newer wins.
 * Deleting an event in a calendar app never deletes the family's
 * task: it only stops showing it in that person's calendar.
 */
public enum CalendarMerge {
  public enum Decision: Equatable, Sendable {
    case unchanged
    case writeToCalendar
    case takeFromCalendar
  }

  /// `written` is what Tasan! last wrote; `observed` is the event now; `desired` is what the task says.
  public static func decide(
    part: CalendarPart,
    written: CalendarSnapshot?,
    observed: CalendarSnapshot,
    desired: CalendarSnapshot,
    observedModifiedAt: Date?,
    taskModifiedAt: Date
  ) -> Decision {
    guard let written else {
      return observed.matches(desired, part: part) ? .unchanged : .writeToCalendar
    }
    let calendarChanged = !observed.matches(written, part: part)
    let taskChanged = !desired.matches(written, part: part)
    switch (calendarChanged, taskChanged) {
    case (false, false): return .unchanged
    case (false, true): return .writeToCalendar
    case (true, false): return observed.matches(desired, part: part) ? .unchanged : .takeFromCalendar
    case (true, true):
      if observed.matches(desired, part: part) { return .unchanged }
      return (observedModifiedAt ?? .distantPast) > taskModifiedAt ? .takeFromCalendar : .writeToCalendar
    }
  }
}

public extension FamilyState {
  /// Takes an edit made in a calendar app into the task. The preparation day keeps its distance when the event moves.
  @discardableResult
  mutating func applyCalendarEdit(taskID: UUID, part: CalendarPart, snapshot: CalendarSnapshot, now: Date = Date()) -> Bool {
    guard let task = task(taskID), task.status == .open else { return false }
    var updated = task
    let newDay = Day(date: snapshot.start)
    switch part {
    case .prep:
      updated.prepDay = newDay
    case .event:
      if let oldDay = task.eventDay, let prep = task.prepDay, prep != oldDay {
        updated.prepDay = prep.adding(days: oldDay.days(until: newDay))
      } else if task.prepDay == task.eventDay {
        updated.prepDay = task.prepDay == nil ? nil : newDay
      }
      updated.eventDay = newDay
      if snapshot.isAllDay {
        updated.eventMinutes = nil
        updated.eventDurationMinutes = nil
      } else {
        let parts = Calendar.finnish.dateComponents([.hour, .minute], from: snapshot.start)
        updated.eventMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        updated.eventDurationMinutes = max(5, Int(snapshot.end.timeIntervalSince(snapshot.start) / 60))
      }
      let title = snapshot.title.trimmingCharacters(in: .whitespacesAndNewlines)
      if !title.isEmpty, title != displayTitle(of: task) { updated.title = title }
      updated.location = snapshot.location?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyValue
    }
    guard updated != task else { return false }
    save(updated, now: now)
    return true
  }

  /// An event someone added to the Tasan! calendar becomes their own task.
  @discardableResult
  mutating func importCalendarEvent(_ snapshot: CalendarSnapshot, notes: String?, responsibleID: UUID, now: Date = Date()) -> FamilyTask {
    let title = snapshot.title.trimmingCharacters(in: .whitespacesAndNewlines)
    var task = FamilyTask(
      title: title.isEmpty ? "Tehtävä" : title,
      notes: notes?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyValue,
      responsibleID: responsibleID,
      eventDay: Day(date: snapshot.start),
      location: snapshot.location?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyValue,
      createdAt: now
    )
    if !snapshot.isAllDay {
      let parts = Calendar.finnish.dateComponents([.hour, .minute], from: snapshot.start)
      task.eventMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
      task.eventDurationMinutes = max(5, Int(snapshot.end.timeIntervalSince(snapshot.start) / 60))
    }
    save(task, now: now)
    save(HistoryEntry(subject: .task(task.id), kind: .created, actorID: responsibleID, toID: responsibleID, date: now), now: now)
    return task
  }
}

extension String {
  var nonEmptyValue: String? { isEmpty ? nil : self }
}
