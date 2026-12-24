import XCTest
@testable import TasanCore

final class TimetableTests: XCTestCase {
  var state: FamilyState!
  var mom: Member!
  var eetu: Member!

  override func setUp() {
    mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    eetu = Member(name: "Eetu", colorHex: "9B51E0", role: .child, schoolClass: "3B")
    state = .newFamily(name: "Virtanen", admin: mom)
    state.save(eetu)
  }

  /// Mon MA + ÄI, Tue EN, Wed MA + LI, Thu ÄI, Fri MA.
  private func timetable() -> Timetable {
    Timetable(childID: eetu.id, lessons: [
      Lesson(weekday: 1, startMinutes: 9 * 60, endMinutes: 9 * 60 + 45, subject: "ÄI"),
      Lesson(weekday: 1, startMinutes: 8 * 60 + 15, endMinutes: 9 * 60, subject: "MA"),
      Lesson(weekday: 2, startMinutes: 8 * 60 + 15, endMinutes: 9 * 60, subject: "Englanti"),
      Lesson(weekday: 3, startMinutes: 10 * 60, endMinutes: 11 * 60 + 30, subject: "LI", room: "Sali"),
      Lesson(weekday: 3, startMinutes: 8 * 60 + 15, endMinutes: 9 * 60, subject: "MA"),
      Lesson(weekday: 4, subject: "Äidinkieli"),
      Lesson(weekday: 5, startMinutes: 12 * 60, endMinutes: 12 * 60 + 45, subject: "MA"),
    ])
  }

  func testLessonsOfADayInTimeOrder() {
    let monday = Day(2026, 12, 14)
    let table = timetable()
    XCTAssertEqual(table.lessons(on: monday).map(\.subject), ["MA", "ÄI"])
    XCTAssertEqual(table.subjects(on: monday.adding(days: 2)), ["MA", "LI"])
    XCTAssertEqual(table.schoolWeekdays, [1, 2, 3, 4, 5])
    let hours = table.schoolHours(on: monday.adding(days: 2))
    XCTAssertEqual(hours?.start, 8 * 60 + 15)
    XCTAssertEqual(hours?.end, 11 * 60 + 30)
    XCTAssertNil(table.schoolHours(on: monday.adding(days: 3)), "Thursday has no times")
    XCTAssertEqual(table.lessons(on: monday)[0].timeText, "8.15–9.00")
  }

  func testSubjectSpellingsMatch() {
    XCTAssertTrue(SchoolSubject.matches("MA", "Matematiikka"))
    XCTAssertTrue(SchoolSubject.matches("matikka", "MA7"))
    XCTAssertTrue(SchoolSubject.matches("ÄI", "Äidinkieli ja kirjallisuus"))
    XCTAssertTrue(SchoolSubject.matches("Englanti", "EN"))
    XCTAssertTrue(SchoolSubject.matches("Engelska", "englanti"))
    XCTAssertTrue(SchoolSubject.matches("Englannin kielioppi", "Englanti"))
    XCTAssertFalse(SchoolSubject.matches("MA", "Musiikki"))
    XCTAssertFalse(SchoolSubject.matches("", "MA"))
  }

  func testHomeworkIsDueAtTheNextLessonOfItsSubject() {
    let monday = Day(2026, 12, 14)
    let table = timetable()
    // Maths on Monday: next maths is Wednesday, not Tuesday.
    XCTAssertEqual(
      HomeworkRules.dueDay(due: nil, assigned: monday, today: monday, subject: "Matematiikka", timetable: table),
      Day(2026, 12, 16)
    )
    // English on Tuesday: next English is the Tuesday after.
    XCTAssertEqual(
      HomeworkRules.dueDay(due: nil, assigned: monday.adding(days: 1), today: monday.adding(days: 1), subject: "EN", timetable: table),
      Day(2026, 12, 22)
    )
    // A given due day always wins.
    XCTAssertEqual(
      HomeworkRules.dueDay(due: Day(2026, 12, 18), assigned: monday, today: monday, subject: "MA", timetable: table),
      Day(2026, 12, 18)
    )
    // A subject not on the timetable, or no timetable, falls back to the next school day.
    XCTAssertEqual(HomeworkRules.dueDay(due: nil, assigned: monday, today: monday, subject: "Kemia", timetable: table), Day(2026, 12, 15))
    XCTAssertEqual(HomeworkRules.dueDay(due: nil, assigned: monday, today: monday, subject: "MA", timetable: nil), Day(2026, 12, 15))
  }

  func testOldLessonMovesToTheNextLessonFromToday() {
    // Maths given last Monday, imported on Thursday: due Friday's maths, not last Wednesday.
    let table = timetable()
    XCTAssertEqual(
      HomeworkRules.dueDay(due: nil, assigned: Day(2026, 12, 14), today: Day(2026, 12, 17), subject: "MA", timetable: table),
      Day(2026, 12, 18)
    )
  }

  func testOneTimetablePerChildSyncs() throws {
    var table = timetable()
    state.save(table)
    XCTAssertEqual(state.timetable(for: eetu.id)?.lessons.count, 7)
    XCTAssertTrue(state.pendingSaves.contains(RecordRef(type: Timetable.recordType, id: eetu.id)))

    // The other phone makes its own for the same child: same record.
    let other = Timetable(childID: eetu.id, lessons: [Lesson(weekday: 1, subject: "MA")])
    XCTAssertEqual(other.id, table.id)

    let data = try XCTUnwrap(state.encodedRecord(RecordRef(type: Timetable.recordType, id: eetu.id)))
    var copy = FamilyState()
    XCTAssertTrue(try copy.applyRemotePayload(type: Timetable.recordType, data: data))
    XCTAssertEqual(copy.timetable(for: eetu.id)?.lessons, table.lessons)

    table.lessons.removeAll { $0.weekday == 5 }
    state.save(table)
    XCTAssertEqual(state.timetables.count, 1)
    XCTAssertEqual(state.timetable(for: eetu.id)?.lessons.count, 6)

    let encoded = try JSONEncoder().encode(state)
    let decoded = try JSONDecoder().decode(FamilyState.self, from: encoded)
    XCTAssertEqual(decoded.timetables, state.timetables)
  }

  func testStateSavedBeforeTimetablesStillLoads() throws {
    let json = #"{"members":[]}"#
    let decoded = try JSONDecoder().decode(FamilyState.self, from: Data(json.utf8))
    XCTAssertTrue(decoded.timetables.isEmpty)
  }

  func testSchoolDaysFollowTheTimetable() {
    let table = Timetable(childID: eetu.id, lessons: [Lesson(weekday: 1, subject: "MA"), Lesson(weekday: 3, subject: "MA")])
    XCTAssertTrue(table.isSchoolDay(Day(2026, 12, 14)))
    XCTAssertFalse(table.isSchoolDay(Day(2026, 12, 15)))
    XCTAssertTrue(Timetable(childID: eetu.id).isSchoolDay(Day(2026, 12, 15)))
  }

  func testMemberFromASpokenName() {
    let dad = Member(name: "Matti", colorHex: "EC602F", role: .adult)
    state.save(dad)
    XCTAssertEqual(state.member(matchingName: "Eetu")?.id, eetu.id)
    XCTAssertEqual(state.member(matchingName: "eetulle")?.id, eetu.id)
    XCTAssertEqual(state.member(matchingName: "Matin")?.id, nil, "a changed stem is left for the user")
    XCTAssertEqual(state.member(matchingName: "Mattia")?.id, dad.id)
    XCTAssertNil(state.member(matchingName: "Liisa"))
    XCTAssertNil(state.member(matchingName: nil))
  }
}
