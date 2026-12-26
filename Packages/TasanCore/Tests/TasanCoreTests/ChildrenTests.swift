import XCTest
@testable import TasanCore

final class ChildrenTests: XCTestCase {
  var state: FamilyState!
  var mom: Member!
  var dad: Member!
  var liisa: Member!
  var eetu: Member!
  // A Wednesday.
  let today = Day(2027, 1, 13)

  override func setUp() {
    mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    dad = Member(name: "Isä", colorHex: "EC602F", role: .adult)
    liisa = Member(name: "Liisa", colorHex: "16A349", role: .child)
    eetu = Member(name: "Eetu", colorHex: "9B51E0", role: .child)
    state = .newFamily(name: "Virtanen", admin: mom)
    state.save(dad)
    state.save(liisa)
    state.save(eetu)
  }

  func testWeeklyChoreOccursOnItsWeekdaysFromItsFirstDay() throws {
    let chore = Chore(title: "Vie roskat", assigneeIDs: [liisa.id], repeatRule: .weekly, weekdays: [3, 6], day: today)
    try state.saveChore(chore)
    XCTAssertTrue(chore.occurs(on: today))
    XCTAssertFalse(chore.occurs(on: today.adding(days: 1)))
    XCTAssertTrue(chore.occurs(on: today.adding(days: 3)), "Saturday")
    XCTAssertFalse(chore.occurs(on: today.adding(days: -7)), "before it started")
    XCTAssertEqual(state.choreOccurrences(for: liisa.id, on: today).map(\.chore.title), ["Vie roskat"])
    XCTAssertTrue(state.choreOccurrences(for: eetu.id, on: today).isEmpty)
  }

  func testBothChildrenTickTheirOwnCopy() throws {
    let chore = Chore(title: "Siivoa huone", assigneeIDs: [liisa.id, eetu.id], repeatRule: .daily, day: today)
    try state.saveChore(chore)
    state.setChoreDone(chore.id, by: liisa.id, on: today, true)
    XCTAssertTrue(state.choreOccurrences(for: liisa.id, on: today)[0].isDone)
    XCTAssertFalse(state.choreOccurrences(for: eetu.id, on: today)[0].isDone)
    XCTAssertFalse(state.choreOccurrences(for: liisa.id, on: today.adding(days: 1))[0].isDone, "a new day starts unticked")

    // Two phones ticking the same chore make the same record, so syncing keeps one.
    var other = state!
    other.setChoreDone(chore.id, by: liisa.id, on: today, true)
    XCTAssertEqual(other.choreChecks.count, 1)

    state.setChoreDone(chore.id, by: liisa.id, on: today, false)
    XCTAssertTrue(state.choreChecks.isEmpty)
    XCTAssertTrue(state.pendingDeletes.contains(RecordRef(type: ChoreCheck.recordType, id: ChoreCheck.id(choreID: chore.id, memberID: liisa.id, day: today))))
  }

  func testLateOneOffChoreStaysUntilDone() throws {
    let chore = Chore(title: "Palauta kirjastokirja", assigneeIDs: [eetu.id], day: today.adding(days: -2))
    try state.saveChore(chore)
    let late = state.choreOccurrences(for: eetu.id, on: today)
    XCTAssertEqual(late.count, 1)
    XCTAssertTrue(late[0].isLate)
    state.setChoreDone(chore.id, by: eetu.id, on: late[0].day, true)
    XCTAssertTrue(state.choreOccurrences(for: eetu.id, on: today).isEmpty)
  }

  func testChoreValidation() {
    XCTAssertThrowsError(try state.saveChore(Chore(title: " ", assigneeIDs: [liisa.id], day: today)))
    XCTAssertThrowsError(try state.saveChore(Chore(title: "Imuroi", assigneeIDs: [mom.id], day: today))) { error in
      XCTAssertEqual(error as? ChoreError, .noChild, "chores are for children only")
    }
    XCTAssertThrowsError(try state.saveChore(Chore(title: "Imuroi", assigneeIDs: [liisa.id], repeatRule: .weekly, day: today))) { error in
      XCTAssertEqual(error as? ChoreError, .noWeekday)
    }
  }

  func testPausedChoreIsHiddenFromTheChild() throws {
    try state.saveChore(Chore(title: "Kastele kukat", assigneeIDs: [liisa.id], repeatRule: .daily, day: today, paused: true))
    XCTAssertTrue(state.choreOccurrences(for: liisa.id, on: today).isEmpty)
  }

  func testChoreWeekCountsUpToToday() throws {
    let chore = Chore(title: "Petaa sänky", assigneeIDs: [liisa.id], repeatRule: .daily, day: today.adding(days: -10))
    try state.saveChore(chore)
    state.setChoreDone(chore.id, by: liisa.id, on: today.adding(days: -1), true)
    let week = state.choreWeek(for: liisa.id, today: today)
    XCTAssertEqual(week.total, 3, "Monday to Wednesday")
    XCTAssertEqual(week.done, 1)
  }

  func testListSharedWithChosenChildrenOnly() throws {
    let trip = try state.createList(kind: .gear, title: "Leirikoulu", createdBy: mom.id)
    state.addItems("makuupussi", to: trip.id, addedBy: mom.id)
    state.addItems("uimalasit", to: trip.id, forMemberID: eetu.id, addedBy: mom.id)
    state.setListSharing(trip.id, with: [liisa.id, mom.id])
    XCTAssertEqual(state.list(trip.id)?.sharedWithIDs, [liisa.id], "adults are not on the share list")
    XCTAssertEqual(state.listsShared(with: liisa.id).map(\.id), [trip.id])
    XCTAssertTrue(state.listsShared(with: eetu.id).isEmpty)
    XCTAssertEqual(state.items(in: trip.id, visibleTo: liisa.id).map(\.title), ["makuupussi"], "not her brother's items")
    state.setListSharing(trip.id, with: [])
    XCTAssertNil(state.list(trip.id)?.sharedWithIDs)
  }

  func testChildSeesEachAssignmentOnceAndTickingMarksEveryCopy() {
    let mine = Homework(childID: liisa.id, ownerID: mom.id, subject: "MA", text: "s. 34", dueDay: today.adding(days: 1))
    let dads = Homework(childID: liisa.id, ownerID: dad.id, subject: "ma", text: "s.  34", dueDay: today.adding(days: 1))
    let other = Homework(childID: eetu.id, ownerID: mom.id, text: "Lue kirjaa", dueDay: today.adding(days: 1))
    state.save(mine)
    state.save(dads)
    state.save(other)
    let list = HomeworkRules.childList(in: state, childID: liisa.id, today: today)
    XCTAssertEqual(list.count, 1)
    state.setHomeworkDone(list[0].id, true, by: liisa.id)
    XCTAssertTrue(state.homework.filter { $0.childID == liisa.id }.allSatisfy { $0.isDone && $0.doneByID == liisa.id })
    XCTAssertFalse(state.homework.first { $0.id == other.id }!.isDone)
  }

  func testChildRemindersPlanChoresAndHomework() throws {
    let now = today.date(minutes: 8 * 60)
    let chore = Chore(title: "Vie roskat", assigneeIDs: [liisa.id], repeatRule: .weekly, weekdays: [3], day: today, remindMinutes: 18 * 60)
    try state.saveChore(chore)
    try state.saveChore(Chore(title: "Ei muistutusta", assigneeIDs: [liisa.id], repeatRule: .daily, day: today))
    state.save(Homework(childID: liisa.id, ownerID: mom.id, text: "s. 34", dueDay: today.adding(days: 1)))
    let plan = ChildReminder.plan(state: state, childID: liisa.id, homework: HomeworkCheckSettings(), now: now, days: 8)
    XCTAssertEqual(plan.map(\.key), ["homework.\(today)", "chore.\(chore.id).\(today)", "chore.\(chore.id).\(today.adding(days: 7))"])

    state.setChoreDone(chore.id, by: liisa.id, on: today, true)
    let after = ChildReminder.plan(state: state, childID: liisa.id, homework: HomeworkCheckSettings(), now: now)
    XCTAssertFalse(after.map(\.key).contains("chore.\(chore.id).\(today)"))
  }

  func testOldStateWithoutChoresStillDecodes() throws {
    let data = try JSONEncoder().encode(state)
    var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    object.removeValue(forKey: "chores")
    object.removeValue(forKey: "choreChecks")
    let decoded = try JSONDecoder().decode(FamilyState.self, from: JSONSerialization.data(withJSONObject: object))
    XCTAssertTrue(decoded.chores.isEmpty)
  }

  func testMissedWeeklyChoreStaysOnTheChildsListUntilItsNextDay() throws {
    // Sundays; today is Wednesday, the last Sunday was 10.1.
    let chore = Chore(title: "Siivoa", assigneeIDs: [liisa.id], repeatRule: .weekly, weekdays: [7], day: today.adding(days: -14))
    try state.saveChore(chore)
    let list = state.choreOccurrences(for: liisa.id, on: today)
    XCTAssertEqual(list.map(\.day), [Day(2027, 1, 10)])
    XCTAssertTrue(list[0].isLate)
    state.setChoreDone(chore.id, by: liisa.id, on: Day(2027, 1, 10), true)
    XCTAssertTrue(state.choreOccurrences(for: liisa.id, on: today).isEmpty)
  }

  func testParentsHearTwoHoursAfterTheChildsReminder() throws {
    let chore = Chore(title: "Vie roskat", assigneeIDs: [liisa.id, eetu.id], repeatRule: .once, day: today, remindMinutes: 18 * 60)
    try state.saveChore(chore)
    state.setChoreDone(chore.id, by: eetu.id, on: today, true)
    let before = today.date(minutes: 19 * 60 + 59)
    let after = today.date(minutes: 20 * 60)
    XCTAssertTrue(ChoreEscalation.overdue(in: state, now: before).isEmpty)
    XCTAssertEqual(ChoreEscalation.upcoming(in: state, now: before).map(\.occurrence.memberID), [liisa.id])
    XCTAssertEqual(ChoreEscalation.overdue(in: state, now: after).map(\.occurrence.memberID), [liisa.id])
    XCTAssertTrue(ChoreEscalation.upcoming(in: state, now: after).isEmpty)
    XCTAssertTrue(ChoreEscalation.overdue(in: state, now: after, delayMinutes: -1).isEmpty, "never")
    XCTAssertTrue(ChoreEscalation.overdue(in: state, now: today.date(minutes: 18 * 60 + 30), delayMinutes: 60).isEmpty)
    XCTAssertEqual(ChoreEscalation.overdue(in: state, now: today.date(minutes: 19 * 60), delayMinutes: 60).count, 1)
    state.setChoreDone(chore.id, by: liisa.id, on: today, true)
    XCTAssertTrue(ChoreEscalation.overdue(in: state, now: after).isEmpty)
  }
}
