import XCTest
@testable import TasanCore

final class ICalendarTests: XCTestCase {
  private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    Day(y, m, d).date(minutes: h * 60 + min)
  }

  func testSingleEventsZonesAndText() {
    let feed = """
      BEGIN:VCALENDAR\r
      VERSION:2.0\r
      BEGIN:VEVENT\r
      UID:game-1@club\r
      DTSTART;TZID=Europe/Helsinki:20270116T100000\r
      DTEND;TZID=Europe/Helsinki:20270116T113000\r
      SUMMARY:P10 turnaus\\, Kupittaa\r
      LOCATION:Kupittaan\r
       halli\r
      DESCRIPTION:Mukaan: juomapullo\\nja eväät\r
      BEGIN:VALARM\r
      DESCRIPTION:Muistutus\r
      END:VALARM\r
      END:VEVENT\r
      BEGIN:VEVENT\r
      UID:work-1\r
      DTSTART;TZID="FLE Standard Time":20270118T090000\r
      DURATION:PT2H\r
      SUMMARY:Palaveri\r
      END:VEVENT\r
      BEGIN:VEVENT\r
      UID:utc-1\r
      DTSTART:20270120T160000Z\r
      DTEND:20270120T170000Z\r
      SUMMARY:UTC\r
      END:VEVENT\r
      BEGIN:VEVENT\r
      UID:holiday\r
      DTSTART;VALUE=DATE:20270222\r
      DTEND;VALUE=DATE:20270301\r
      SUMMARY:Hiihtoloma\r
      END:VEVENT\r
      BEGIN:VEVENT\r
      UID:gone\r
      DTSTART:20270121T160000Z\r
      STATUS:CANCELLED\r
      SUMMARY:Peruttu\r
      END:VEVENT\r
      END:VCALENDAR\r
      """
    let events = ICalendar.parse(feed)
    XCTAssertEqual(events.count, 5)
    let occurrences = ICalendar.occurrences(of: events, from: date(2027, 1, 1), to: date(2027, 4, 1))
    XCTAssertEqual(occurrences.map(\.key), ["game-1@club", "work-1", "utc-1", "holiday"])

    let game = occurrences[0]
    XCTAssertEqual(game.title, "P10 turnaus, Kupittaa")
    XCTAssertEqual(game.location, "Kupittaanhalli")
    XCTAssertEqual(game.notes, "Mukaan: juomapullo\nja eväät")
    XCTAssertEqual(game.day, Day(2027, 1, 16))
    XCTAssertEqual(game.minutes, 600)
    XCTAssertEqual(game.durationMinutes, 90)

    XCTAssertEqual(occurrences[1].minutes, 9 * 60)
    XCTAssertEqual(occurrences[1].durationMinutes, 120)
    // 16:00 UTC is 18:00 in Helsinki in winter.
    XCTAssertEqual(occurrences[2].minutes, 18 * 60)
    XCTAssertTrue(occurrences[3].isAllDay)
    XCTAssertEqual(occurrences[3].day, Day(2027, 2, 22))
    XCTAssertNil(occurrences[3].minutes)
  }

  func testWeeklyRecurrenceWithExceptionsAndMovedInstance() {
    let feed = """
      BEGIN:VCALENDAR
      BEGIN:VEVENT
      UID:practice
      DTSTART;TZID=Europe/Helsinki:20270301T173000
      DTEND;TZID=Europe/Helsinki:20270301T183000
      RRULE:FREQ=WEEKLY;BYDAY=MO,TH;UNTIL=20270405T235959Z
      EXDATE;TZID=Europe/Helsinki:20270304T173000
      SUMMARY:Treenit
      END:VEVENT
      BEGIN:VEVENT
      UID:practice
      RECURRENCE-ID;TZID=Europe/Helsinki:20270311T173000
      DTSTART;TZID=Europe/Helsinki:20270312T180000
      DTEND;TZID=Europe/Helsinki:20270312T190000
      SUMMARY:Treenit (siirretty)
      END:VEVENT
      BEGIN:VEVENT
      UID:practice
      RECURRENCE-ID;TZID=Europe/Helsinki:20270318T173000
      DTSTART;TZID=Europe/Helsinki:20270318T173000
      STATUS:CANCELLED
      SUMMARY:Treenit
      END:VEVENT
      END:VCALENDAR
      """
    let occurrences = ICalendar.occurrences(of: ICalendar.parse(feed), from: date(2027, 3, 1), to: date(2027, 5, 1))
    XCTAssertEqual(
      occurrences.map(\.day),
      [Day(2027, 3, 1), Day(2027, 3, 8), Day(2027, 3, 12), Day(2027, 3, 15), Day(2027, 3, 22), Day(2027, 3, 25), Day(2027, 3, 29), Day(2027, 4, 1), Day(2027, 4, 5)]
    )
    // The wall-clock time stays 17:30 across the end-of-March clock change.
    XCTAssertEqual(occurrences.last?.minutes, 17 * 60 + 30)
    let moved = occurrences[2]
    XCTAssertEqual(moved.title, "Treenit (siirretty)")
    XCTAssertEqual(moved.minutes, 18 * 60)
    // A moved instance keeps the key of its original slot, so a task made from it can follow.
    XCTAssertEqual(moved.key, "practice|\(Int(date(2027, 3, 11, 17, 30).timeIntervalSince1970))")
  }

  func testMonthlyByNthWeekdayAndCount() {
    let feed = """
      BEGIN:VEVENT
      UID:market
      DTSTART;VALUE=DATE:20270109
      RRULE:FREQ=MONTHLY;BYDAY=2SA;COUNT=3
      SUMMARY:Kirpputori
      END:VEVENT
      BEGIN:VEVENT
      UID:last
      DTSTART;TZID=Europe/Helsinki:20270129T120000
      RRULE:FREQ=MONTHLY;BYDAY=-1FR;INTERVAL=2
      SUMMARY:Kuukauden viimeinen
      END:VEVENT
      """
    let occurrences = ICalendar.occurrences(of: ICalendar.parse(feed), from: date(2027, 1, 1), to: date(2027, 7, 1))
    XCTAssertEqual(occurrences.filter { $0.title == "Kirpputori" }.map(\.day), [Day(2027, 1, 9), Day(2027, 2, 13), Day(2027, 3, 13)])
    XCTAssertEqual(occurrences.filter { $0.title != "Kirpputori" }.map(\.day), [Day(2027, 1, 29), Day(2027, 3, 26), Day(2027, 5, 28)])
  }

  func testDailyAndYearly() {
    let feed = """
      BEGIN:VEVENT
      UID:camp
      DTSTART;TZID=Europe/Helsinki:20270607T090000
      DTEND;TZID=Europe/Helsinki:20270607T150000
      RRULE:FREQ=DAILY;COUNT=5
      SUMMARY:Leiri
      END:VEVENT
      BEGIN:VEVENT
      UID:bday
      DTSTART;VALUE=DATE:20200315
      RRULE:FREQ=YEARLY
      SUMMARY:Mummon synttärit
      END:VEVENT
      """
    let occurrences = ICalendar.occurrences(of: ICalendar.parse(feed), from: date(2027, 1, 1), to: date(2027, 12, 31))
    XCTAssertEqual(occurrences.filter { $0.title == "Leiri" }.count, 5)
    XCTAssertEqual(occurrences.filter { $0.title != "Leiri" }.map(\.day), [Day(2027, 3, 15)])
  }

  func testFetchURL() {
    XCTAssertEqual(CalendarSubscription.fetchURL(for: " webcal://example.com/club.ics ")?.absoluteString, "https://example.com/club.ics")
    XCTAssertEqual(CalendarSubscription.fetchURL(for: "webcals://example.com/a.ics")?.absoluteString, "https://example.com/a.ics")
    XCTAssertEqual(CalendarSubscription.fetchURL(for: "example.com/a.ics")?.absoluteString, "https://example.com/a.ics")
    XCTAssertNil(CalendarSubscription.fetchURL(for: "not a link"))
    XCTAssertNil(CalendarSubscription.fetchURL(for: ""))
  }
}

final class SubscriptionTaskTests: XCTestCase {
  var state: FamilyState!
  var mom: Member!
  var dad: Member!
  var liisa: Member!

  override func setUp() {
    mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    dad = Member(name: "Isä", colorHex: "EC602F", role: .adult)
    liisa = Member(name: "Liisa", colorHex: "16A349", role: .child)
    state = FamilyState.newFamily(name: "Testi", admin: mom, enabledAreas: Set(AreaKind.allCases))
    state.save(dad)
    state.save(liisa)
    var hobbies = state.areas.first { $0.kind == .hobbies }!
    hobbies.ownerID = dad.id
    state.save(hobbies)
  }

  private func game(day: Day, minutes: Int) -> CalendarOccurrence {
    CalendarOccurrence(key: "game-7", title: "Peli", location: "Halli", start: day.date(minutes: minutes), end: day.date(minutes: minutes + 90), isAllDay: false)
  }

  func testDraftGoesToAreaOwnerAndFollowsTheFeed() {
    let subscription = CalendarSubscription(name: "P10", url: "webcal://club.example/p10.ics", subjectMemberID: liisa.id, areaKind: .hobbies)
    state.save(subscription)
    var task = state.taskDraft(from: game(day: Day(2027, 1, 16), minutes: 600), in: subscription, fallbackResponsibleID: mom.id)
    XCTAssertEqual(task.responsibleID, dad.id)
    XCTAssertEqual(task.subjectMemberID, liisa.id)
    XCTAssertEqual(task.eventMinutes, 600)
    XCTAssertEqual(task.eventDurationMinutes, 90)
    XCTAssertEqual(task.subscriptionID, subscription.id)
    task.prepDay = Day(2027, 1, 14)
    task.title = "Liisan peli, kuskaus"
    state.save(task)

    // The club moves the game a day later and an hour earlier.
    let changed = state.followSubscription(subscription.id, occurrences: [game(day: Day(2027, 1, 17), minutes: 540)])
    XCTAssertEqual(changed, [task.id])
    let moved = state.task(task.id)!
    XCTAssertEqual(moved.eventDay, Day(2027, 1, 17))
    XCTAssertEqual(moved.eventMinutes, 540)
    XCTAssertEqual(moved.prepDay, Day(2027, 1, 15))
    XCTAssertEqual(moved.title, "Liisan peli, kuskaus")

    // Same data again changes nothing, and a missing occurrence leaves the task alone.
    XCTAssertEqual(state.followSubscription(subscription.id, occurrences: [game(day: Day(2027, 1, 17), minutes: 540)]), [])
    XCTAssertEqual(state.followSubscription(subscription.id, occurrences: []), [])
    XCTAssertEqual(state.task(task.id)?.eventDay, Day(2027, 1, 17))
  }

  func testSubscriptionsSurviveCodingAndOldFilesStillLoad() throws {
    state.save(CalendarSubscription(name: "Koulu", url: "https://school.example/cal.ics"))
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .millisecondsSince1970
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    let data = try encoder.encode(state)
    let decoded = try decoder.decode(FamilyState.self, from: data)
    XCTAssertEqual(decoded.subscriptions.map(\.url), ["https://school.example/cal.ics"])
    XCTAssertEqual(decoded.pendingSaves, state.pendingSaves)

    // A file saved by the previous version has no "subscriptions" key.
    var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    json["subscriptions"] = nil
    let old = try decoder.decode(FamilyState.self, from: JSONSerialization.data(withJSONObject: json))
    XCTAssertEqual(old.subscriptions, [])
    XCTAssertEqual(old.members.count, state.members.count)

    let ref = RecordRef(type: CalendarSubscription.recordType, id: state.subscriptions[0].id)
    XCTAssertTrue(state.allRefs.contains(ref))
    var other = FamilyState()
    XCTAssertTrue(try other.applyRemotePayload(type: ref.type, data: XCTUnwrap(state.encodedRecord(ref))))
    XCTAssertEqual(other.subscriptions.first?.name, "Koulu")
  }
}

final class CalendarMergeTests: XCTestCase {
  let base = Day(2027, 1, 16).date(minutes: 600)

  private func snap(_ title: String = "Peli", start: Date? = nil, minutes: Double = 60, location: String? = nil, allDay: Bool = false) -> CalendarSnapshot {
    let start = start ?? base
    return CalendarSnapshot(title: title, location: location, start: start, end: start.addingTimeInterval(minutes * 60), isAllDay: allDay)
  }

  func testDecisions() {
    let written = snap()
    let now = Date()
    // Nothing changed.
    XCTAssertEqual(CalendarMerge.decide(part: .event, written: written, observed: snap(), desired: snap(), observedModifiedAt: now, taskModifiedAt: now), .unchanged)
    // Only the task changed.
    XCTAssertEqual(CalendarMerge.decide(part: .event, written: written, observed: snap(), desired: snap("Uusi"), observedModifiedAt: now, taskModifiedAt: now), .writeToCalendar)
    // Only the calendar changed: moved an hour later.
    let moved = snap(start: base.addingTimeInterval(3600))
    XCTAssertEqual(CalendarMerge.decide(part: .event, written: written, observed: moved, desired: snap(), observedModifiedAt: now, taskModifiedAt: now), .takeFromCalendar)
    // Both changed: the newer wins.
    XCTAssertEqual(CalendarMerge.decide(part: .event, written: written, observed: moved, desired: snap("Uusi"), observedModifiedAt: now, taskModifiedAt: now.addingTimeInterval(-10)), .takeFromCalendar)
    XCTAssertEqual(CalendarMerge.decide(part: .event, written: written, observed: moved, desired: snap("Uusi"), observedModifiedAt: now.addingTimeInterval(-10), taskModifiedAt: now), .writeToCalendar)
    // A preparation entry is only its day: a new time or title on the same day is not an edit.
    XCTAssertEqual(CalendarMerge.decide(part: .prep, written: written, observed: snap("Valmistele", start: base.addingTimeInterval(3600)), desired: snap(), observedModifiedAt: now, taskModifiedAt: now), .unchanged)
    // No record of what was written (older version): write when they differ.
    XCTAssertEqual(CalendarMerge.decide(part: .event, written: nil, observed: moved, desired: snap(), observedModifiedAt: now, taskModifiedAt: now), .writeToCalendar)
    // Whitespace and an empty place are not edits.
    XCTAssertEqual(CalendarMerge.decide(part: .event, written: written, observed: snap(" Peli ", location: ""), desired: snap(), observedModifiedAt: now, taskModifiedAt: now), .unchanged)
  }

  func testApplyingEditsMovesPreparationAlong() {
    let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    var state = FamilyState.newFamily(name: "Testi", admin: mom, enabledAreas: [.parties])
    let task = FamilyTask(title: "Synttärit", responsibleID: mom.id, eventDay: Day(2027, 1, 16), eventMinutes: 600, eventDurationMinutes: 60, prepDay: Day(2027, 1, 14))
    state.save(task)

    let newStart = Day(2027, 1, 23).date(minutes: 13 * 60)
    XCTAssertTrue(state.applyCalendarEdit(taskID: task.id, part: .event, snapshot: CalendarSnapshot(title: "Liisan synttärit", location: "Kotona", start: newStart, end: newStart.addingTimeInterval(7200), isAllDay: false)))
    var edited = state.task(task.id)!
    XCTAssertEqual(edited.eventDay, Day(2027, 1, 23))
    XCTAssertEqual(edited.eventMinutes, 13 * 60)
    XCTAssertEqual(edited.eventDurationMinutes, 120)
    XCTAssertEqual(edited.prepDay, Day(2027, 1, 21))
    XCTAssertEqual(edited.title, "Liisan synttärit")
    XCTAssertEqual(edited.location, "Kotona")

    // Moving only the preparation entry.
    XCTAssertTrue(state.applyCalendarEdit(taskID: task.id, part: .prep, snapshot: CalendarSnapshot(title: "x", location: nil, start: Day(2027, 1, 20).date(), end: Day(2027, 1, 20).date(), isAllDay: true)))
    edited = state.task(task.id)!
    XCTAssertEqual(edited.prepDay, Day(2027, 1, 20))
    XCTAssertEqual(edited.eventDay, Day(2027, 1, 23))

    // Made all-day in the calendar.
    XCTAssertTrue(state.applyCalendarEdit(taskID: task.id, part: .event, snapshot: CalendarSnapshot(title: "Liisan synttärit", location: "Kotona", start: Day(2027, 1, 23).date(), end: Day(2027, 1, 24).date(), isAllDay: true)))
    XCTAssertNil(state.task(task.id)?.eventMinutes)
    // The same values again are not a change.
    XCTAssertFalse(state.applyCalendarEdit(taskID: task.id, part: .event, snapshot: CalendarSnapshot(title: "Liisan synttärit", location: "Kotona", start: Day(2027, 1, 23).date(), end: Day(2027, 1, 24).date(), isAllDay: true)))
  }

  func testImportingAnEventAddedToTheTasanCalendar() {
    let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    var state = FamilyState.newFamily(name: "Testi", admin: mom, enabledAreas: [])
    let start = Day(2027, 2, 3).date(minutes: 8 * 60 + 15)
    let task = state.importCalendarEvent(CalendarSnapshot(title: "Hammaslääkäri", location: "Keskusta", start: start, end: start.addingTimeInterval(45 * 60), isAllDay: false), notes: nil, responsibleID: mom.id)
    XCTAssertEqual(state.task(task.id)?.responsibleID, mom.id)
    XCTAssertEqual(task.eventDay, Day(2027, 2, 3))
    XCTAssertEqual(task.eventMinutes, 8 * 60 + 15)
    XCTAssertEqual(task.eventDurationMinutes, 45)
    XCTAssertEqual(state.history(for: .task(task.id)).first?.kind, .created)
  }
}
