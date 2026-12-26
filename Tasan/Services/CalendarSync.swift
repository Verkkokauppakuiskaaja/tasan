import Foundation
import TasanCore
import os

/*
 * Keeps this phone's calendars in step with the family's tasks.
 *
 * Each phone writes only its own user's responsibilities: when a
 * task moves to the other adult, this phone removes its entries
 * and the other phone adds them after it syncs. The event and its
 * preparation are separate entries ("Synttärit" on Saturday,
 * "Valmistele: Synttärit" on Thursday). The local link table
 * records which calendar event belongs to which task, so only
 * Tasan's own events are ever updated or deleted.
 *
 * Two-way: edits made to those entries in a calendar app (moved,
 * retimed, renamed, a new place) come back into the task, and an
 * event the person adds to the Tasan! calendar becomes their task.
 * Deleting an entry in a calendar app only hides it from that
 * calendar; the family's task stays. The rules are CalendarMerge.
 */
@MainActor
final class CalendarSync {
  struct Link: Codable {
    var appleID: String?
    var googleID: String?
    var fingerprint: String
    /// The editable fields as Tasan! last wrote them, to tell a calendar edit from a task edit.
    var written: CalendarSnapshot?
    /// Deleted by the person in that calendar: not written there again.
    var appleHidden: Bool?
    var googleHidden: Bool?
    /// An edit was just taken from one calendar: write the task to every calendar before looking for edits again.
    var pendingWrite: Bool?
  }

  /// What a reconcile found in the calendars, for the app to apply to the family data.
  struct Outcome {
    struct Edit {
      var taskID: UUID
      var part: CalendarPart
      var snapshot: CalendarSnapshot
    }

    struct Import {
      var snapshot: CalendarSnapshot
      var notes: String?
      var appleID: String?
      var googleID: String?
    }

    var edits: [Edit] = []
    var imports: [Import] = []
    var isEmpty: Bool { edits.isEmpty && imports.isEmpty }
  }

  let apple = AppleCalendarService()
  let google = GoogleCalendarService()
  private let logger = Logger(subsystem: "fi.tasan.app", category: "calendar")
  private let linksURL: URL
  private var links: [String: Link]
  private var isReconciling = false

  init() {
    let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    linksURL = directory.appendingPathComponent("calendar-links.json")
    links = (try? Data(contentsOf: linksURL)).flatMap { try? JSONDecoder().decode([String: Link].self, from: $0) } ?? [:]
  }

  var appleEnabled: Bool {
    get { UserDefaults.standard.bool(forKey: "tasan.calendar.apple") && apple.isAuthorized }
    set { UserDefaults.standard.set(newValue, forKey: "tasan.calendar.apple") }
  }

  var googleEnabled: Bool {
    get { UserDefaults.standard.bool(forKey: "tasan.calendar.google") && google.isSignedIn }
    set { UserDefaults.standard.set(newValue, forKey: "tasan.calendar.google") }
  }

  /// Takes edits and new events from the Tasan! calendar back into the family data. On by default.
  var twoWayEnabled: Bool {
    get { UserDefaults.standard.object(forKey: "tasan.calendar.twoWay") as? Bool ?? true }
    set { UserDefaults.standard.set(newValue, forKey: "tasan.calendar.twoWay") }
  }

  /// Entries the person deleted in a calendar app, which Tasan! no longer writes there.
  var hiddenCount: Int {
    links.values.filter { $0.appleHidden == true || $0.googleHidden == true }.count
  }

  // MARK: Reconciling

  @discardableResult
  func reconcile(state: FamilyState, me: UUID?) async -> Outcome {
    guard !isReconciling else { return Outcome() }
    isReconciling = true
    defer { isReconciling = false }

    let desired = me.map { Self.entries(for: state, me: $0) } ?? [:]
    let twoWay = twoWayEnabled && me != nil
    var outcome = Outcome()

    // What the Tasan! calendars hold now. nil = could not read, so nothing is concluded from it.
    let readStart = Calendar.finnish.startOfDay(for: Date()).addingTimeInterval(-60 * 86_400)
    let readEnd = readStart.addingTimeInterval(3 * 365 * 86_400)
    var appleEvents: [TasanCalendarEvent]?
    var googleEvents: [TasanCalendarEvent]?
    if appleEnabled {
      appleEvents = apple.tasanEvents(from: readStart, to: readEnd)
      if appleEvents == nil {
        // No Tasan! calendar (first run, or deleted in Calendar): write everything into a new one.
        for key in links.keys {
          links[key]?.appleID = nil
          links[key]?.appleHidden = nil
        }
      }
    }
    if googleEnabled {
      do {
        googleEvents = try await google.tasanEvents(from: readStart, to: readEnd)
        if googleEvents == nil {
          for key in links.keys {
            links[key]?.googleID = nil
            links[key]?.googleHidden = nil
          }
        }
      } catch {
        logger.error("Google read failed: \(error.localizedDescription)")
      }
    }
    let appleByID = Dictionary((appleEvents ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let googleByID = Dictionary((googleEvents ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let claimedApple = Set(links.values.compactMap(\.appleID))
    let claimedGoogle = Set(links.values.compactMap(\.googleID))
    let appleByKey = Dictionary((appleEvents ?? []).filter { $0.key != nil && !claimedApple.contains($0.id) }.map { ($0.key!, $0) }, uniquingKeysWith: { first, _ in first })
    let googleByKey = Dictionary((googleEvents ?? []).filter { $0.key != nil && !claimedGoogle.contains($0.id) }.map { ($0.key!, $0) }, uniquingKeysWith: { first, _ in first })

    for (key, entry) in desired {
      var link = links[key] ?? Link(fingerprint: "")
      var writeApple = link.fingerprint != entry.fingerprint || link.appleID == nil
      var writeGoogle = link.fingerprint != entry.fingerprint || link.googleID == nil

      let appleEvent = link.appleID.flatMap { appleByID[$0] } ?? appleByKey[key]
      let googleEvent = link.googleID.flatMap { googleByID[$0] } ?? googleByKey[key]
      if let appleEvent { link.appleID = appleEvent.id }
      if let googleEvent, !googleEvent.isDeleted { link.googleID = googleEvent.id }

      // Deleted in a calendar app: hide it there, keep the task.
      if twoWay, appleEvents != nil, appleEvent == nil, let id = link.appleID, entry.start >= readStart, entry.start < readEnd, !apple.exists(eventID: id) {
        link.appleID = nil
        link.appleHidden = true
      }
      if twoWay, let googleEvent, googleEvent.isDeleted {
        link.googleID = nil
        link.googleHidden = true
      }

      var tookEdit = false
      if link.pendingWrite == true {
        writeApple = true
        writeGoogle = true
      } else if twoWay, let task = state.task(Self.taskID(fromKey: key)) {
        for event in [appleEvent, googleEvent].compactMap({ $0 }) where !event.isDeleted && !event.isRecurring {
          switch CalendarMerge.decide(
            part: entry.part,
            written: link.written,
            observed: event.snapshot,
            desired: entry.snapshot,
            observedModifiedAt: event.modifiedAt,
            taskModifiedAt: task.modifiedAt
          ) {
          case .takeFromCalendar where !tookEdit:
            outcome.edits.append(Outcome.Edit(taskID: task.id, part: entry.part, snapshot: event.snapshot))
            link.written = event.snapshot
            link.pendingWrite = true
            tookEdit = true
          case .writeToCalendar:
            if event.id == link.appleID { writeApple = true }
            if event.id == link.googleID { writeGoogle = true }
          default:
            break
          }
        }
      }
      if tookEdit {
        // The task changes first; the next round writes it back to the other calendar.
        links[key] = link
        continue
      }

      do {
        if appleEnabled, link.appleHidden != true {
          if writeApple { link.appleID = try apple.upsert(entry, existingID: link.appleID) }
        } else if !appleEnabled, let id = link.appleID {
          apple.delete(eventID: id)
          link.appleID = nil
        }
        if googleEnabled, link.googleHidden != true {
          if writeGoogle { link.googleID = try await google.upsert(entry, existingID: link.googleID) }
        } else if !googleEnabled, let id = link.googleID, google.isSignedIn {
          await google.delete(eventID: id)
          link.googleID = nil
        }
        link.fingerprint = entry.fingerprint
        link.written = entry.snapshot
        link.pendingWrite = nil
        links[key] = link
      } catch {
        logger.error("Calendar write failed for \(key): \(error.localizedDescription)")
      }
    }

    // Entries for tasks that are done, deleted or no longer this user's.
    for (key, link) in links where desired[key] == nil {
      if let id = link.appleID { apple.delete(eventID: id) }
      if let id = link.googleID { await google.delete(eventID: id) }
      links[key] = nil
    }

    // Events the person added to the Tasan! calendar become their tasks. Old and repeating events stay as they are.
    if twoWay {
      let today = Calendar.finnish.startOfDay(for: Date())
      let linkedApple = Set(links.values.compactMap(\.appleID))
      let linkedGoogle = Set(links.values.compactMap(\.googleID))
      let isNew: (TasanCalendarEvent) -> Bool = {
        $0.key == nil && !$0.isDeleted && !$0.isRecurring && $0.snapshot.start >= today
          && !$0.snapshot.title.trimmingCharacters(in: .whitespaces).isEmpty
      }
      for event in appleEvents ?? [] where isNew(event) && !linkedApple.contains(event.id) {
        outcome.imports.append(Outcome.Import(snapshot: event.snapshot, notes: event.notes, appleID: event.id))
      }
      for event in googleEvents ?? [] where isNew(event) && !linkedGoogle.contains(event.id) {
        outcome.imports.append(Outcome.Import(snapshot: event.snapshot, notes: event.notes, googleID: event.id))
      }
    }
    persist()
    return outcome
  }

  /// Links an imported event to the task made from it, so it is updated rather than written twice.
  func adopt(_ imported: Outcome.Import, as taskID: UUID) {
    links["\(taskID)|event"] = Link(appleID: imported.appleID, googleID: imported.googleID, fingerprint: "", written: imported.snapshot)
    persist()
  }

  /// Puts entries deleted in a calendar app back on the next reconcile.
  func restoreHidden() {
    for key in links.keys {
      links[key]?.appleHidden = nil
      links[key]?.googleHidden = nil
    }
    persist()
  }

  /// Moves the Tasan! calendar to another account on this iPhone (iCloud, Outlook, Google, this iPhone).
  func moveAppleCalendar(toAccount accountID: String?) {
    for key in links.keys {
      if let id = links[key]?.appleID { apple.delete(eventID: id) }
      links[key]?.appleID = nil
    }
    persist()
    apple.removeTasanCalendarIfEmpty()
    apple.preferredAccountID = accountID
  }

  static func taskID(fromKey key: String) -> UUID? {
    key.split(separator: "|").first.flatMap { UUID(uuidString: String($0)) }
  }

  static func entries(for state: FamilyState, me: UUID) -> [String: CalendarEntry] {
    var result: [String: CalendarEntry] = [:]
    let calendar = Calendar.finnish
    for task in state.tasks where task.status == .open && task.responsibleID == me {
      let names = state.subjectNames(of: task)
      let subject = names.isEmpty ? nil : DateText.list(names)
      let title = state.displayTitle(of: task)
      let notes = [state.displayNotes(of: task), subject.map { String(localized: "Koskee: \($0)") }].compactMap { $0 }.joined(separator: "\n")

      if let day = task.eventDay {
        let start = task.eventMinutes.map { day.date(minutes: $0, calendar: calendar) } ?? day.date(calendar: calendar)
        let end = task.eventMinutes != nil
          ? start.addingTimeInterval(Double(task.eventDurationMinutes ?? 60) * 60)
          : start
        result["\(task.id)|event"] = CalendarEntry(
          key: "\(task.id)|event",
          title: title,
          notes: notes.isEmpty ? nil : notes,
          location: task.location,
          start: start,
          end: end,
          isAllDay: task.eventMinutes == nil,
          alarmOffsetMinutes: task.eventMinutes != nil ? 60 : nil,
          deepLink: CalendarEntry.deepLink(taskID: task.id, part: .event)
        )
      }
      if let prep = task.prepDay, prep != task.eventDay {
        let start = prep.date(calendar: calendar)
        result["\(task.id)|prep"] = CalendarEntry(
          key: "\(task.id)|prep",
          title: String(localized: "Valmistele: \(title)"),
          notes: notes.isEmpty ? nil : notes,
          location: nil,
          start: start,
          end: start,
          isAllDay: true,
          alarmOffsetMinutes: nil,
          deepLink: CalendarEntry.deepLink(taskID: task.id, part: .prep)
        )
      }
    }
    return result
  }

  // MARK: Reading

  /// This user's own events from the connected calendars.
  func myEvents(from start: Date, to end: Date) async -> [ExternalEvent] {
    var events = appleEnabled || apple.isAuthorized ? apple.events(from: start, to: end) : []
    if google.isSignedIn {
      do {
        events += try await google.events(from: start, to: end)
      } catch {
        logger.error("Google read failed: \(error.localizedDescription)")
      }
    }
    return events.sorted { $0.start < $1.start }
  }

  /// The busy blocks this phone publishes to the family for the next six weeks.
  func busyRecord(for memberID: UUID, shareTitles: Bool) async -> SharedBusy {
    let start = Calendar.finnish.startOfDay(for: Date())
    let end = start.addingTimeInterval(42 * 86_400)
    let blocks = await myEvents(from: start, to: end)
      .filter(\.isBusy)
      .prefix(400)
      .map { SharedBusy.Block(start: $0.start, end: $0.end, title: shareTitles ? $0.title : nil, isAllDay: $0.isAllDay) }
    return SharedBusy(memberID: memberID, blocks: Array(blocks))
  }

  func forgetLinks() {
    links = [:]
    persist()
  }

  private func persist() {
    if let data = try? JSONEncoder().encode(links) {
      try? data.write(to: linksURL, options: .atomic)
    }
  }
}
