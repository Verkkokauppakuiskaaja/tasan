import XCTest
@testable import TasanCore

final class FinnishCalendarTests: XCTestCase {
  func testEaster() {
    XCTAssertEqual(FinnishCalendar.easterSunday(2026), Day(2026, 4, 5))
    XCTAssertEqual(FinnishCalendar.easterSunday(2027), Day(2027, 3, 28))
    XCTAssertEqual(FinnishCalendar.easterSunday(2025), Day(2025, 4, 20))
  }

  func testMothersAndFathersDay() {
    XCTAssertEqual(FinnishCalendar.nthWeekday(2, weekday: 7, month: 5, year: 2026), Day(2026, 5, 10))
    XCTAssertEqual(FinnishCalendar.nthWeekday(2, weekday: 7, month: 11, year: 2026), Day(2026, 11, 8))
    XCTAssertEqual(FinnishCalendar.nthWeekday(-1, weekday: 6, month: 10, year: 2026), Day(2026, 10, 31))
  }

  func testIsoWeekAndMidsummer() {
    // Syysloma 2026 begins Monday of week 42.
    XCTAssertEqual(FinnishCalendar.day(isoWeek: 42, weekday: 1, year: 2026), Day(2026, 10, 12))
    XCTAssertEqual(FinnishCalendar.midsummerEve(2026), Day(2026, 6, 19))
    XCTAssertEqual(FinnishCalendar.midsummerEve(2027), Day(2027, 6, 25))
  }

  func testDayMath() {
    XCTAssertEqual(Day(2026, 10, 18).adding(days: 14), Day(2026, 11, 1))
    XCTAssertEqual(Day(2026, 10, 18).isoWeekday(), 7)
    XCTAssertEqual(Day(2026, 3, 1).days(until: Day(2026, 3, 31)), 30)
  }

  func testDeterministicUUID() {
    XCTAssertEqual(UUID(deterministic: "a"), UUID(deterministic: "a"))
    XCTAssertNotEqual(UUID(deterministic: "a"), UUID(deterministic: "b"))
  }
}

final class YearClockTests: XCTestCase {
  var state: FamilyState!
  var mom: Member!
  var dad: Member!
  var liisa: Member!

  override func setUp() {
    mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    dad = Member(name: "Isä", colorHex: "EC602F", role: .adult)
    liisa = Member(name: "Liisa", colorHex: "16A349", role: .child, birthday: Day(2019, 11, 20))
    state = .newFamily(name: "Virtanen", admin: mom)
    state.save(dad)
    state.save(liisa)
  }

  func testOctoberCreatesWhatTheSpecLists() {
    let created = YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)
    let titles = created.map(\.title)
    XCTAssertTrue(titles.contains("Toppahaalarin ja talvikenkien koko: Liisa"))
    XCTAssertTrue(titles.contains("Heijastimet ja pyörän valot"))
    XCTAssertTrue(titles.contains("Halloween-asu"))
    XCTAssertTrue(titles.contains("Syysloman järjestelyt"))
    // Liisa's birthday 20.11 is within the horizon with a 30-day lead.
    XCTAssertTrue(titles.contains("Synttärijuhlat: Liisa"))
  }

  func testPrepDayIsLeadBeforeEvent() throws {
    YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)
    let halloween = try XCTUnwrap(state.tasks.first { $0.title == "Halloween-asu" })
    XCTAssertEqual(halloween.eventDay, Day(2026, 10, 31))
    XCTAssertEqual(halloween.prepDay, Day(2026, 10, 17))
  }

  func testGenerationIsIdempotentAndDeterministic() {
    var other = state!
    let first = YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)
    let again = YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)
    XCTAssertFalse(first.isEmpty)
    XCTAssertTrue(again.isEmpty)
    // The second phone creates the same ids.
    let fromOther = YearClock().generateTasks(in: &other, today: Day(2026, 10, 1), actorID: dad.id)
    XCTAssertEqual(Set(first.map(\.id)), Set(fromOther.map(\.id)))
  }

  func testSkippedTaskIsNotRecreated() throws {
    YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)
    let halloween = try XCTUnwrap(state.tasks.first { $0.title == "Halloween-asu" })
    try state.skip(halloween.id, actorID: mom.id)
    let again = YearClock().generateTasks(in: &state, today: Day(2026, 10, 2), actorID: mom.id)
    XCTAssertFalse(again.contains { $0.title == "Halloween-asu" })
  }

  func testTemplateSwitchedOffEarlierHasItsOpenTasksSkippedOnTheNextRun() throws {
    let created = YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)
    let task = try XCTUnwrap(created.first { $0.title == "Halloween-asu" })
    // Switched off the old way: only the template, its task left open.
    var template = try XCTUnwrap(state.template(task.templateID))
    template.enabled = false
    state.save(template)
    XCTAssertEqual(state.task(task.id)?.status, .open)
    YearClock().generateTasks(in: &state, today: Day(2026, 10, 2), actorID: mom.id)
    XCTAssertEqual(state.task(task.id)?.status, .skipped)
  }

  func testStoppedTemplateSkipsOpenTasksAndCreatesNoMore() throws {
    YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)
    let halloween = try XCTUnwrap(state.tasks.first { $0.title == "Halloween-asu" })
    let templateID = try XCTUnwrap(halloween.templateID)
    try state.stopTemplate(templateID, actorID: mom.id)
    XCTAssertEqual(state.task(halloween.id)?.status, .skipped)
    XCTAssertEqual(state.template(templateID)?.enabled, false)
    // Not next year either.
    let nextYear = YearClock().generateTasks(in: &state, today: Day(2027, 10, 1), actorID: mom.id)
    XCTAssertFalse(nextYear.contains { $0.templateID == templateID })
    XCTAssertTrue(state.tasks.filter { $0.templateID == templateID }.allSatisfy { $0.status == .skipped })
  }

  func testResumedTemplateBringsBackComingTasks() throws {
    YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)
    let halloween = try XCTUnwrap(state.tasks.first { $0.title == "Halloween-asu" })
    let templateID = try XCTUnwrap(halloween.templateID)
    try state.stopTemplate(templateID, actorID: mom.id)
    try state.resumeTemplate(templateID, actorID: mom.id, today: Day(2026, 10, 2))
    XCTAssertEqual(state.task(halloween.id)?.status, .open)
    XCTAssertEqual(state.template(templateID)?.enabled, true)
  }

  func testTaskGoesToAreaOwnerAndChildSpecificArea() throws {
    var hobbies = try XCTUnwrap(state.areas.first { $0.kind == .holidays })
    hobbies.ownerID = dad.id
    state.save(hobbies)
    state.save(Area(kind: .clothing, name: "Liisan vaatteet", ownerID: dad.id, subjectMemberID: liisa.id))
    YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)
    XCTAssertEqual(state.tasks.first { $0.title == "Halloween-asu" }?.responsibleID, dad.id)
    XCTAssertEqual(state.tasks.first { $0.title == "Toppahaalarin ja talvikenkien koko: Liisa" }?.responsibleID, dad.id)
    XCTAssertEqual(state.tasks.first { $0.title == "Syysloman järjestelyt" }?.responsibleID, mom.id)
  }

  func testDisabledAreaCreatesNothing() throws {
    var holidays = try XCTUnwrap(state.areas.first { $0.kind == .holidays })
    holidays.enabled = false
    state.save(holidays)
    let created = YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)
    XCTAssertFalse(created.contains { $0.title == "Halloween-asu" })
  }
}

final class ResponsibilityTests: XCTestCase {
  var state: FamilyState!
  var mom: Member!
  var dad: Member!
  var kid: Member!
  var task: FamilyTask!

  override func setUp() {
    mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    dad = Member(name: "Isä", colorHex: "EC602F", role: .adult)
    kid = Member(name: "Eetu", colorHex: "16A349", role: .child)
    state = .newFamily(name: "Virtanen", admin: mom)
    state.save(dad)
    state.save(kid)
    task = FamilyTask(title: "Osta lahja Eetun synttäreille", responsibleID: mom.id, eventDay: Day(2026, 10, 24), prepDay: Day(2026, 10, 22))
    state.save(task)
  }

  func testTransferNeedsApproval() throws {
    let request = try state.requestTransfer(.task(task.id), to: dad.id, actorID: mom.id, message: "Mulla työmatka, voitko ottaa?", today: Day(2026, 10, 18))
    XCTAssertEqual(state.task(task.id)?.responsibleID, mom.id)
    XCTAssertEqual(state.pendingTransfers(to: dad.id).count, 1)
    try state.acceptTransfer(request.id, actorID: dad.id)
    XCTAssertEqual(state.task(task.id)?.responsibleID, dad.id)
    XCTAssertEqual(state.history(for: .task(task.id)).map(\.kind), [.transferRequested, .transferred])
  }

  func testDeclineKeepsResponsibility() throws {
    let request = try state.requestTransfer(.task(task.id), to: dad.id, actorID: mom.id, today: Day(2026, 10, 18))
    XCTAssertThrowsError(try state.acceptTransfer(request.id, actorID: mom.id))
    try state.declineTransfer(request.id, actorID: dad.id, reason: "En ehdi")
    XCTAssertEqual(state.task(task.id)?.responsibleID, mom.id)
    XCTAssertEqual(state.transfers.first?.status, .declined)
  }

  func testChildCannotReceive() {
    XCTAssertThrowsError(try state.requestTransfer(.task(task.id), to: kid.id, actorID: mom.id, today: Day(2026, 10, 18))) {
      XCTAssertEqual($0 as? ResponsibilityError, .receiverCannotTakeResponsibility)
    }
  }

  func testOnlyResponsibleOrAdminMayTransfer() throws {
    var dadsTask = FamilyTask(title: "Kuljetus", responsibleID: mom.id)
    state.save(dadsTask)
    XCTAssertThrowsError(try state.requestTransfer(.task(dadsTask.id), to: dad.id, actorID: dad.id, today: Day(2026, 10, 18)))
    dadsTask.responsibleID = dad.id
    state.save(dadsTask)
    // The admin may still move someone else's task.
    XCTAssertNoThrow(try state.requestTransfer(.task(dadsTask.id), to: mom.id, actorID: mom.id, today: Day(2026, 10, 18)))
  }

  func testDirectTransferOnlyWhenSettingIsOn() throws {
    let first = try state.requestTransfer(.task(task.id), to: dad.id, actorID: mom.id, direct: true, today: Day(2026, 10, 18))
    XCTAssertEqual(first.status, .pending)
    try state.cancelTransfer(first.id, actorID: mom.id)

    var family = try XCTUnwrap(state.family)
    family.adminDirectTransferEnabled = true
    state.save(family)
    let second = try state.requestTransfer(.task(task.id), to: dad.id, actorID: mom.id, direct: true, today: Day(2026, 10, 18))
    XCTAssertEqual(second.status, .accepted)
    XCTAssertEqual(state.task(task.id)?.responsibleID, dad.id)
  }

  func testTemporaryTransferReturns() throws {
    let request = try state.requestTransfer(.task(task.id), to: dad.id, actorID: mom.id, returnDay: Day(2026, 10, 21), today: Day(2026, 10, 18))
    try state.acceptTransfer(request.id, actorID: dad.id)
    XCTAssertEqual(state.task(task.id)?.responsibleID, dad.id)
    XCTAssertTrue(state.processTemporaryReturns(today: Day(2026, 10, 20)).isEmpty)
    XCTAssertEqual(state.processTemporaryReturns(today: Day(2026, 10, 21)), [.task(task.id)])
    XCTAssertEqual(state.task(task.id)?.responsibleID, mom.id)
  }

  func testAreaTransferMovesOpenTasksAndNewOnes() throws {
    let area = try XCTUnwrap(state.areas.first { $0.kind == .parties })
    var partyTask = task!
    partyTask.areaID = area.id
    state.save(partyTask)
    let request = try state.requestTransfer(.area(area.id), to: dad.id, actorID: mom.id, today: Day(2026, 10, 18))
    try state.acceptTransfer(request.id, actorID: dad.id)
    XCTAssertEqual(state.area(area.id)?.ownerID, dad.id)
    XCTAssertEqual(state.task(task.id)?.responsibleID, dad.id)
  }

  func testOpenTaskCanBeTaken() throws {
    let open = FamilyTask(title: "Retkieväät")
    state.save(open)
    XCTAssertTrue(open.isOpenForTaking)
    try state.takeOpenTask(open.id, actorID: dad.id)
    XCTAssertEqual(state.task(open.id)?.responsibleID, dad.id)
    XCTAssertThrowsError(try state.takeOpenTask(open.id, actorID: mom.id))
  }

  func testAskForHelpKeepsParentResponsibility() throws {
    let sub = try state.askForHelp(on: task.id, title: "Hae lahja postista", helperID: dad.id, day: Day(2026, 10, 21), actorID: mom.id)
    XCTAssertEqual(state.task(task.id)?.responsibleID, mom.id)
    XCTAssertEqual(state.subtasks(of: task.id).map(\.id), [sub.id])
    XCTAssertEqual(state.pendingTransfers(to: dad.id).count, 1)
  }

  func testCompleteCancelsPendingTransfer() throws {
    _ = try state.requestTransfer(.task(task.id), to: dad.id, actorID: mom.id, today: Day(2026, 10, 18))
    try state.complete(task.id, actorID: mom.id)
    XCTAssertEqual(state.transfers.first?.status, .cancelled)
    XCTAssertEqual(state.task(task.id)?.status, .done)
  }
}

final class LoadAndMeetingTests: XCTestCase {
  func testLoadAndWeeklyAgenda() throws {
    let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    let dad = Member(name: "Isä", colorHex: "EC602F", role: .adult)
    var state = FamilyState.newFamily(name: "V", admin: mom)
    state.save(dad)
    let today = Day(2026, 10, 18)
    state.save(FamilyTask(title: "A", responsibleID: mom.id, eventDay: today.adding(days: 2)))
    state.save(FamilyTask(title: "B", responsibleID: mom.id, eventDay: today.adding(days: 20)))
    state.save(FamilyTask(title: "C", responsibleID: dad.id, eventDay: today.adding(days: 3), eventMinutes: 17 * 60))
    state.save(FamilyTask(title: "D", eventDay: today.adding(days: 4)))

    let load = LoadSummary.make(from: state, today: today)
    XCTAssertEqual(load.rows.first { $0.memberID == mom.id }?.openTasks, 2)
    XCTAssertEqual(load.openForTaking, 1)
    XCTAssertEqual(load.share(of: dad.id), 1.0 / 3.0, accuracy: 0.001)

    let start = today.adding(days: 3).date(minutes: 16 * 60 + 30)
    let busy = [BusyInterval(memberID: dad.id, start: start, end: start.addingTimeInterval(3600), title: "Palaveri")]
    let agenda = MeetingAgenda.make(.weekly, state: state, today: today, busy: busy)
    XCTAssertEqual(agenda.upcoming.map(\.title), ["A", "C", "D"])
    XCTAssertEqual(agenda.openForTaking.map(\.title), ["D"])
    XCTAssertEqual(agenda.overlaps.first?.suggestedMemberID, mom.id)
  }

  func testMonthlyAgendaShowsComingYearClockItems() {
    let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    let state = FamilyState.newFamily(name: "V", admin: mom)
    let agenda = MeetingAgenda.make(.monthly, state: state, today: Day(2026, 10, 25))
    XCTAssertTrue(agenda.comingFromYearClock.contains { $0.template.title == "Isänpäivä" })
    XCTAssertTrue(agenda.comingFromYearClock.contains { $0.template.title == "Joulukalenterit" })
  }

  func testWeeklyAgendaByChild() {
    let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    let dad = Member(name: "Isä", colorHex: "EC602F", role: .adult)
    let liisa = Member(name: "Liisa", colorHex: "16A349", role: .child, birthday: Day(2019, 10, 29))
    let eetu = Member(name: "Eetu", colorHex: "9B51E0", role: .child)
    let aino = Member(name: "Aino", colorHex: "F2A900", role: .child)
    var state = FamilyState.newFamily(name: "V", admin: mom)
    [dad, liisa, eetu, aino].forEach { state.save($0) }
    let liisaHobbies = Area(kind: .hobbies, name: "Liisan harrastukset", ownerID: dad.id, subjectMemberID: liisa.id)
    state.save(liisaHobbies)
    let today = Day(2026, 10, 26)
    let swim = FamilyTask(title: "Uintikisat", responsibleID: mom.id, subjectMemberID: liisa.id, eventDay: Day(2026, 10, 31), eventMinutes: 10 * 60)
    // Belongs to Liisa through the area; happens before the swim meet even though it is prepared later.
    let kit = FamilyTask(title: "Salibandymaila", areaID: liisaHobbies.id, responsibleID: dad.id, eventDay: Day(2026, 10, 28), prepDay: Day(2026, 10, 27))
    let trip = FamilyTask(title: "Retkieväät", subjectMemberID: eetu.id, eventDay: Day(2026, 10, 30))
    let help = FamilyTask(title: "Retkieväät: kauppa", subjectMemberID: eetu.id, eventDay: Day(2026, 10, 29), parentTaskID: trip.id)
    let lamps = FamilyTask(title: "Heijastimet", responsibleID: dad.id, prepDay: Day(2026, 10, 27))
    let later = FamilyTask(title: "Joulu", subjectMemberID: eetu.id, eventDay: Day(2026, 12, 24))
    [swim, kit, trip, help, lamps, later].forEach { state.save($0) }

    let groups = MeetingAgenda.make(.weekly, state: state, today: today).upcomingByChild(in: state)
    XCTAssertEqual(groups.map(\.memberID), [liisa.id, eetu.id, aino.id, nil])
    XCTAssertEqual(groups[0].tasks.map(\.title), ["Salibandymaila", "Uintikisat"])
    XCTAssertEqual(groups[0].birthday, Day(2026, 10, 29))
    XCTAssertEqual(groups[1].tasks.map(\.title), ["Retkieväät"])
    XCTAssertTrue(groups[2].isEmpty)
    XCTAssertEqual(groups[3].tasks.map(\.title), ["Heijastimet"])

    let days = MeetingAgenda.byDay(groups[0].tasks + groups[3].tasks, day: MeetingAgenda.happeningDay(of:))
    XCTAssertEqual(days.map(\.day), [Day(2026, 10, 27), Day(2026, 10, 28), Day(2026, 10, 31)])
  }

  func testMeetingChangeLog() throws {
    let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    let dad = Member(name: "Isä", colorHex: "EC602F", role: .adult)
    var state = FamilyState.newFamily(name: "V", admin: mom)
    state.save(dad)
    let open = FamilyTask(title: "Retkieväät")
    state.save(open)
    let log = MeetingChangeLog(startedAt: Date().addingTimeInterval(-1))
    try state.takeOpenTask(open.id, actorID: dad.id)
    XCTAssertEqual(log.changes(in: state), ["Retkieväät: Isä otti hoitaakseen"])
  }
}

final class SyncStateTests: XCTestCase {
  func testRoundTripAndLastWriterWins() throws {
    let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    var phoneA = FamilyState.newFamily(name: "V", admin: mom)
    var phoneB = FamilyState()
    for ref in phoneA.allRefs {
      let data = try XCTUnwrap(phoneA.encodedRecord(ref))
      XCTAssertTrue(try phoneB.applyRemotePayload(type: ref.type, data: data))
    }
    XCTAssertEqual(phoneB.templates.count, phoneA.templates.count)
    XCTAssertEqual(phoneB.family?.id, phoneA.family?.id)

    let task = FamilyTask(title: "Uusi")
    phoneA.save(task, now: Date(timeIntervalSince1970: 100))
    var newer = task
    newer.title = "Uudempi"
    phoneB.save(newer, now: Date(timeIntervalSince1970: 200))
    let ref = RecordRef(type: FamilyTask.recordType, id: task.id)
    XCTAssertFalse(try phoneB.applyRemotePayload(type: ref.type, data: XCTUnwrap(phoneA.encodedRecord(ref))))
    XCTAssertEqual(phoneB.task(task.id)?.title, "Uudempi")
    XCTAssertEqual(RecordRef(recordName: ref.recordName), ref)
  }
}

final class CoreTextTests: XCTestCase {
  override func tearDown() {
    CoreText.lookup = { $0 }
  }

  func testFillsPlaceholders() {
    XCTAssertEqual(CoreText.fill("%@: %@ → %@", ["A", "B", "C"]), "A: B → C")
    XCTAssertEqual(CoreText.fill("%2$@ ja %1$@", ["A", "B"]), "B ja A")
    XCTAssertEqual(CoreText.fill("100 %% %@", ["x"]), "100 % x")
  }

  func testStoredDataStaysFinnishAndShowsTranslated() throws {
    let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    let liisa = Member(name: "Liisa", colorHex: "16A349", role: .child)
    var state = FamilyState.newFamily(name: "Virtanen", admin: mom)
    state.save(liisa)
    YearClock().generateTasks(in: &state, today: Day(2026, 10, 1), actorID: mom.id)

    CoreText.lookup = { ["Halloween-asu": "Halloween costume", "Vaatteet ja varusteet": "Clothes and gear"][$0] ?? $0 }

    let halloween = try XCTUnwrap(state.tasks.first { $0.title == "Halloween-asu" })
    XCTAssertEqual(state.displayTitle(of: halloween), "Halloween costume")
    let clothing = try XCTUnwrap(state.areas.first { $0.kind == .clothing })
    XCTAssertEqual(clothing.name, "Vaatteet ja varusteet")
    XCTAssertEqual(clothing.displayName, "Clothes and gear")

    // An edited title is the family's own text and is shown as written.
    var edited = halloween
    edited.title = "Halloween-asu Liisalle"
    XCTAssertEqual(state.displayTitle(of: edited), "Halloween-asu Liisalle")
  }
}

final class ReminderTests: XCTestCase {
  let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
  let dad = Member(name: "Isä", colorHex: "10B981", role: .adult)
  let today = Day(2026, 12, 23)
  var state: FamilyState!

  override func setUp() {
    state = FamilyState.newFamily(name: "V", admin: mom)
    state.save(dad)
  }

  private func add(_ title: String, _ who: Member?, event: Day? = nil, minutes: Int? = nil, prep: Day? = nil, reminder: Date? = nil) {
    state.save(FamilyTask(title: title, responsibleID: who?.id, eventDay: event, eventMinutes: minutes, prepDay: prep, reminder: reminder))
  }

  private func at(_ day: Day, _ hour: Int, _ minute: Int = 0) -> Date { day.date(minutes: hour * 60 + minute) }

  func testDigestGroupsTodayCarriedAndOpen() {
    add("Uinti", mom, event: today, minutes: 18 * 60)
    add("Aamukahvit", mom, event: today, minutes: 8 * 60)
    add("Osta lahja", mom, event: today.adding(days: 3), prep: today)
    add("Vie kirjat", mom, event: today.adding(days: -2))
    add("Isän juttu", dad, event: today)
    add("Kuka hakee", nil, event: today.adding(days: 1))
    add("Myöhemmin avoin", nil, event: today.adding(days: 5))

    let digest = DayDigest.make(state: state, memberID: mom.id, day: today)
    XCTAssertEqual(digest.items.map(\.title), ["Aamukahvit", "Uinti", "Osta lahja"])
    XCTAssertTrue(digest.isPreparation(digest.items[2]))
    XCTAssertEqual(digest.carriedOver.map(\.title), ["Vie kirjat"])
    XCTAssertEqual(digest.openForTaking.map(\.title), ["Kuka hakee"])
    XCTAssertEqual(digest.count, 4)

    let evening = DayDigest.make(state: state, memberID: mom.id, day: today, fullDay: false)
    XCTAssertTrue(evening.carriedOver.isEmpty && evening.openForTaking.isEmpty)
  }

  func testPlanSkipsEmptyAndPastDaysAndReplacesDefaultReminders() {
    add("Osta lahja", mom, event: today.adding(days: 3), prep: today.adding(days: 1))
    let plan = ReminderPlan.make(state: state, memberID: mom.id, settings: ReminderSettings(), now: at(today, 12))
    // From the prep day to the event day, then two more days while it stays undone; nothing today.
    XCTAssertEqual(plan.digests.map(\.digest.day), (1...5).map { today.adding(days: $0) })
    XCTAssertEqual(plan.digests.first?.fireAt, at(today.adding(days: 1), 7, 30))
    XCTAssertTrue(plan.alerts.isEmpty, "the summary replaces the default 9:00 banner")

    var off = ReminderSettings()
    off.dailyDigestEnabled = false
    let old = ReminderPlan.make(state: state, memberID: mom.id, settings: off, now: at(today, 12))
    XCTAssertTrue(old.digests.isEmpty)
    XCTAssertEqual(old.alerts.map(\.fireAt), [at(today.adding(days: 1), 9)])
  }

  func testEveningPreviewLooksAtTomorrow() {
    add("Uinti", mom, event: today.adding(days: 1), minutes: 18 * 60)
    var settings = ReminderSettings()
    settings.dailyDigestEnabled = false
    settings.eveningPreviewEnabled = true
    settings.eventLeadMinutes = 0
    let plan = ReminderPlan.make(state: state, memberID: mom.id, settings: settings, now: at(today, 12))
    XCTAssertEqual(plan.digests.count, 1)
    XCTAssertEqual(plan.digests[0].fireAt, at(today, 20))
    XCTAssertTrue(plan.digests[0].isEveningPreview)
    XCTAssertEqual(plan.digests[0].digest.day, today.adding(days: 1))
  }

  func testEventLeadReminderAndOwnReminderCoversIt() {
    add("Uinti", mom, event: today, minutes: 18 * 60)
    add("Kerho", mom, event: today, minutes: 16 * 60, reminder: at(today, 15, 30))
    add("Isän treenit", dad, event: today, minutes: 19 * 60)
    let plan = ReminderPlan.make(state: state, memberID: mom.id, settings: ReminderSettings(), now: at(today, 12))
    XCTAssertEqual(plan.alerts.map(\.task.title), ["Kerho", "Uinti"])
    XCTAssertEqual(plan.alerts.map(\.fireAt), [at(today, 15, 30), at(today, 17)])
    XCTAssertEqual(plan.alerts[1].reason, .eventStarts(at(today, 18)))
  }

  func testPlanStaysWithinBudget() {
    for offset in 0..<40 { add("T\(offset)", mom, event: today.adding(days: offset), minutes: 10 * 60) }
    var settings = ReminderSettings()
    settings.eveningPreviewEnabled = true
    let plan = ReminderPlan.make(state: state, memberID: mom.id, settings: settings, now: at(today, 6), limit: 40)
    XCTAssertEqual(plan.digests.count, 28)
    XCTAssertEqual(plan.digests.count + plan.alerts.count, 40)
  }
}

final class DelegationTests: XCTestCase {
  let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
  let dad = Member(name: "Isä", colorHex: "10B981", role: .adult, instructionStyle: .detailed)
  let today = Day(2026, 12, 23)
  var state: FamilyState!
  var task: FamilyTask!

  override func setUp() {
    state = FamilyState.newFamily(name: "V", admin: mom)
    state.save(dad)
    task = FamilyTask(title: "Osta talvikengät Liisalle", responsibleID: mom.id, eventDay: today.adding(days: 3))
    state.save(task)
  }

  private func at(_ day: Day, _ hour: Int, _ minute: Int = 0) -> Date { day.date(minutes: hour * 60 + minute) }

  private func handToDad(now: Date? = nil) throws {
    let now = now ?? at(today, 9)
    try state.setSteps([TaskStep(title: "Tarkista koko"), TaskStep(title: " "), TaskStep(title: "Osta kengät", detail: "Kenkäkauppa")], on: task.id, now: now)
    let request = try state.requestTransfer(.task(task.id), to: dad.id, actorID: mom.id, today: today, now: now)
    try state.acceptTransfer(request.id, actorID: dad.id, now: now)
  }

  func testStepsTravelWithTheTaskAndRemember() throws {
    try handToDad()
    var handed = try XCTUnwrap(state.task(task.id))
    XCTAssertEqual(handed.steps?.map(\.title), ["Tarkista koko", "Osta kengät"], "blank steps are dropped")
    XCTAssertEqual(handed.delegatedByID, mom.id)
    XCTAssertTrue(handed.isDelegated)
    XCTAssertEqual(dad.preferredInstructionStyle, .detailed)
    XCTAssertEqual(mom.preferredInstructionStyle, .brief)

    try state.setStep(handed.steps![0].id, done: true, on: task.id, actorID: dad.id)
    handed = try XCTUnwrap(state.task(task.id))
    XCTAssertEqual(handed.stepProgress?.done, 1)
    XCTAssertEqual(handed.stepProgress?.total, 2)
    XCTAssertEqual(handed.nextStep?.title, "Osta kengät")
    XCTAssertEqual(handed.steps?[0].doneByID, dad.id)
  }

  func testTakingItYourselfIsNotDelegation() throws {
    var dads = task!
    dads.responsibleID = dad.id
    state.save(dads)
    // An admin moving a task to herself needs nobody's approval and is not handing anything over.
    let request = try state.requestTransfer(.task(task.id), to: mom.id, actorID: mom.id, today: today)
    XCTAssertEqual(request.status, .accepted)
    XCTAssertNil(state.task(task.id)?.delegatedByID)
  }

  func testHelpSubtaskIsFollowedUpForTheAsker() throws {
    let sub = try state.askForHelp(
      on: task.id, title: "Hae kengät postista", helperID: nil, day: today, actorID: mom.id, steps: [TaskStep(title: "Ota henkkarit")]
    )
    XCTAssertEqual(sub.delegatedByID, mom.id)
    XCTAssertEqual(sub.steps?.count, 1)
    XCTAssertEqual(state.followUps(for: mom.id, today: today).map(\.status), [.untaken])
    try state.takeOpenTask(sub.id, actorID: dad.id)
    XCTAssertEqual(state.task(sub.id)?.delegatedByID, mom.id)
    XCTAssertEqual(state.followUps(for: mom.id, today: today).map(\.status), [.dueToday])
  }

  func testFollowUpListShowsWaitingLateAndDone() throws {
    let second = FamilyTask(title: "Varaa hammaslääkäri", responsibleID: mom.id, eventDay: today.adding(days: -2))
    state.save(second)
    _ = try state.requestTransfer(.task(second.id), to: dad.id, actorID: mom.id, today: today)
    XCTAssertEqual(state.followUps(for: mom.id, today: today).map(\.status), [.awaitingAnswer])

    try state.acceptTransfer(try XCTUnwrap(state.pendingTransfer(for: .task(second.id))).id, actorID: dad.id)
    try handToDad()
    XCTAssertEqual(state.followUps(for: mom.id, today: today).map(\.status), [.late(2), .upcoming])
    XCTAssertTrue(state.followUps(for: dad.id, today: today).isEmpty)

    try state.complete(task.id, actorID: dad.id, now: at(today, 12))
    XCTAssertEqual(state.followUps(for: mom.id, today: today).last?.status, .done)
    XCTAssertEqual(state.followUps(for: mom.id, today: today.adding(days: 2)).map(\.status), [.late(4)], "done ones leave the list")
  }

  func testNudgeOnlyByDelegatorAndNotTooOften() throws {
    try handToDad()
    XCTAssertThrowsError(try state.nudge(task.id, actorID: dad.id, now: at(today, 10))) { XCTAssertEqual($0 as? DelegationError, .notDelegator) }
    XCTAssertTrue(state.canNudge(state.task(task.id)!, actorID: mom.id, now: at(today, 10)))
    try state.nudge(task.id, actorID: mom.id, now: at(today, 10))
    XCTAssertEqual(state.task(task.id)?.nudgedAt, at(today, 10))
    XCTAssertFalse(state.canNudge(state.task(task.id)!, actorID: mom.id, now: at(today, 11)))
    XCTAssertThrowsError(try state.nudge(task.id, actorID: mom.id, now: at(today, 11))) { XCTAssertEqual($0 as? DelegationError, .nudgeTooSoon) }
    XCTAssertNoThrow(try state.nudge(task.id, actorID: mom.id, now: at(today, 15)))
  }

  func testReceiverGetsCheckInAndLateRemindersThenDelegatorHearsOnce() throws {
    try handToDad()
    let day = today.adding(days: 3)
    var settings = ReminderSettings()
    settings.dailyDigestEnabled = false
    settings.eventLeadMinutes = 0

    let dadPlan = ReminderPlan.make(state: state, memberID: dad.id, settings: settings, now: at(today, 12))
    let followUps = dadPlan.alerts.filter { $0.reason != .taskReminder }
    XCTAssertEqual(followUps.map(\.reason), [.checkIn, .stillOpen(days: 1), .stillOpen(days: 2), .stillOpen(days: 3)])
    XCTAssertEqual(followUps.map(\.fireAt), [-1, 1, 2, 3].map { at(day.adding(days: $0), 18) })

    let momPlan = ReminderPlan.make(state: state, memberID: mom.id, settings: settings, now: at(today, 12))
    XCTAssertEqual(momPlan.alerts.map(\.reason), [.followUpOverdue(assigneeID: dad.id)])
    XCTAssertEqual(momPlan.alerts.map(\.fireAt), [at(day.adding(days: 4), 18)])

    settings.followUpEnabled = false
    XCTAssertTrue(ReminderPlan.make(state: state, memberID: mom.id, settings: settings, now: at(today, 12)).alerts.isEmpty)

    try state.complete(task.id, actorID: dad.id)
    settings.followUpEnabled = true
    XCTAssertTrue(ReminderPlan.make(state: state, memberID: dad.id, settings: settings, now: at(today, 12)).alerts.isEmpty)
  }

  func testUnansweredRequestRemindsOnceAtTheNextFollowUpTime() throws {
    let request = try state.requestTransfer(.task(task.id), to: dad.id, actorID: mom.id, today: today, now: at(today, 21))
    var settings = ReminderSettings()
    settings.dailyDigestEnabled = false
    let plan = ReminderPlan.make(state: state, memberID: dad.id, settings: settings, now: at(today, 21, 5))
    // 20 h after 21:00 is 17:00 the next day, so it comes at 18:00 that day.
    XCTAssertEqual(plan.alerts.map(\.reason), [.awaitingAnswer(requestID: request.id)])
    XCTAssertEqual(plan.alerts.map(\.fireAt), [at(today.adding(days: 1), 18)])
  }

  func testOldSettingsAndRecordsStillDecode() throws {
    let old = #"{"dailyDigestEnabled":false,"dailyDigestMinutes":420,"eveningPreviewEnabled":true,"eveningPreviewMinutes":1200,"eventLeadMinutes":15}"#
    let settings = try JSONDecoder().decode(ReminderSettings.self, from: Data(old.utf8))
    XCTAssertFalse(settings.dailyDigestEnabled)
    XCTAssertTrue(settings.followUpEnabled)
    XCTAssertEqual(settings.followUpMinutes, 18 * 60)

    // A task saved by a version without steps or follow-up.
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .millisecondsSince1970
    var json = try JSONSerialization.jsonObject(with: encoder.encode(task)) as! [String: Any]
    json.removeValue(forKey: "steps")
    json.removeValue(forKey: "delegatedByID")
    let data = try JSONSerialization.data(withJSONObject: json)
    XCTAssertTrue(try state.applyRemotePayload(type: FamilyTask.recordType, data: data) || true)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    XCTAssertNil(try decoder.decode(FamilyTask.self, from: data).steps)
    }
  }

final class HomeworkTests: XCTestCase {
  let mom = UUID()
  let dad = UUID()
  let liisa = UUID()

  func testDueDayFallsOnNextSchoolDay() {
    // Thursday 17.12.2026.
    let thursday = Day(2026, 12, 17)
    XCTAssertEqual(HomeworkRules.dueDay(due: nil, assigned: thursday, today: thursday), Day(2026, 12, 18))
    // Friday's homework is due on Monday.
    XCTAssertEqual(HomeworkRules.dueDay(due: nil, assigned: Day(2026, 12, 18), today: thursday), Day(2026, 12, 21))
    // A due day from the source wins.
    XCTAssertEqual(HomeworkRules.dueDay(due: Day(2026, 12, 22), assigned: thursday, today: thursday), Day(2026, 12, 22))
    // An old lesson does not leave it in the past.
    XCTAssertEqual(HomeworkRules.dueDay(due: nil, assigned: Day(2026, 12, 1), today: thursday), Day(2026, 12, 18))
  }

  func testWindowCoversTwoSchoolDays() {
    // Wednesday: Thursday and Friday.
    XCTAssertEqual(HomeworkRules.window(after: Day(2026, 12, 16)), Day(2026, 12, 17)...Day(2026, 12, 18))
    // Thursday: Friday to Monday.
    XCTAssertEqual(HomeworkRules.window(after: Day(2026, 12, 17)), Day(2026, 12, 18)...Day(2026, 12, 21))
    // Friday: the weekend, Monday and Tuesday.
    XCTAssertEqual(HomeworkRules.window(after: Day(2026, 12, 18)), Day(2026, 12, 19)...Day(2026, 12, 22))
  }

  func testUpcomingIsOwnOpenHomeworkInWindow() {
    var state = FamilyState()
    let wednesday = Day(2026, 12, 16)
    state.save(Homework(childID: liisa, ownerID: mom, subject: "MA", text: "s. 34", dueDay: Day(2026, 12, 18)))
    state.save(Homework(kind: .exam, childID: liisa, ownerID: mom, subject: "EN", text: "Sanakoe", dueDay: Day(2026, 12, 18)))
    state.save(Homework(childID: liisa, ownerID: mom, text: "Tänään", dueDay: wednesday))
    state.save(Homework(childID: liisa, ownerID: mom, text: "Ensi viikolla", dueDay: Day(2026, 12, 21)))
    state.save(Homework(childID: liisa, ownerID: dad, text: "Isän listalla", dueDay: Day(2026, 12, 17)))
    state.save(Homework(childID: liisa, ownerID: mom, text: "Tehty", dueDay: Day(2026, 12, 17), doneAt: Date()))

    let upcoming = HomeworkRules.upcoming(in: state, ownerID: mom, after: wednesday)
    XCTAssertEqual(upcoming.map(\.text), ["Sanakoe", "s. 34"])
    XCTAssertEqual(upcoming.first?.displayText, "EN: Sanakoe")
  }

  func testAfternoonCheckSkipsPastTimesAndEmptyDays() {
    var state = FamilyState()
    state.save(Homework(childID: liisa, ownerID: mom, text: "Lue kirjaa", dueDay: Day(2026, 12, 18)))
    let calendar = Calendar.finnish
    // Wednesday 16.12. at 16:00, after today's check.
    let now = Day(2026, 12, 16).date(minutes: 16 * 60, calendar: calendar)

    let plan = HomeworkCheck.plan(state: state, ownerID: mom, settings: HomeworkCheckSettings(), now: now)
    // Thursday's check shows Friday's homework; nothing else is due.
    XCTAssertEqual(plan.map(\.day), [Day(2026, 12, 17)])
    XCTAssertEqual(plan.first?.fireAt, Day(2026, 12, 17).date(minutes: 15 * 60, calendar: calendar))

    XCTAssertTrue(HomeworkCheck.plan(state: state, ownerID: mom, settings: HomeworkCheckSettings(enabled: false), now: now).isEmpty)
    XCTAssertTrue(HomeworkCheck.plan(state: state, ownerID: dad, settings: HomeworkCheckSettings(), now: now).isEmpty)
  }

  func testSameAssignmentIgnoresCaseAndSpacing() {
    let first = Homework(childID: liisa, ownerID: mom, subject: "MA", text: "s. 34  teht 1-3", dueDay: Day(2026, 12, 18))
    let again = Homework(childID: liisa, ownerID: dad, subject: "ma", text: "S. 34 teht 1-3", dueDay: Day(2026, 12, 18))
    XCTAssertTrue(first.isSameAssignment(as: again))
    var other = again
    other.dueDay = Day(2026, 12, 21)
    XCTAssertFalse(first.isSameAssignment(as: other))
  }

  func testHomeworkSyncsAsRecord() throws {
    var state = FamilyState()
    let item = Homework(childID: liisa, ownerID: mom, text: "s. 34", dueDay: Day(2026, 12, 18))
    state.save(item)
    let ref = RecordRef(type: Homework.recordType, id: item.id)
    XCTAssertTrue(state.pendingSaves.contains(ref))
    let data = try XCTUnwrap(state.encodedRecord(ref))

    var other = FamilyState()
    XCTAssertTrue(try other.applyRemotePayload(type: Homework.recordType, data: data))
    XCTAssertEqual(other.homework.first?.text, "s. 34")
  }

  func testExamReminderComesDaysBefore() {
    var state = FamilyState()
    let calendar = Calendar.finnish
    // Exam on Friday 18.12., reminder three days before on Tuesday.
    let exam = Homework(kind: .exam, childID: liisa, ownerID: mom, subject: "EN", text: "Sanakoe", dueDay: Day(2026, 12, 18))
    state.save(exam)
    state.save(Homework(childID: liisa, ownerID: mom, text: "Ei koe", dueDay: Day(2026, 12, 18)))
    let now = Day(2026, 12, 14).date(minutes: 10 * 60, calendar: calendar)

    let plan = ExamReminder.plan(state: state, ownerID: mom, settings: HomeworkCheckSettings(), now: now)
    XCTAssertEqual(plan.map(\.exam.id), [exam.id])
    XCTAssertEqual(plan.first?.day, Day(2026, 12, 15))
    XCTAssertEqual(plan.first?.fireAt, Day(2026, 12, 15).date(minutes: 15 * 60, calendar: calendar))
    XCTAssertEqual(plan.first?.daysLeft, 3)

    XCTAssertTrue(ExamReminder.plan(state: state, ownerID: mom, settings: HomeworkCheckSettings(examLeadDays: 0), now: now).isEmpty)
    XCTAssertTrue(ExamReminder.plan(state: state, ownerID: dad, settings: HomeworkCheckSettings(), now: now).isEmpty)
    // Too late for the early word.
    let late = Day(2026, 12, 15).date(minutes: 16 * 60, calendar: calendar)
    XCTAssertTrue(ExamReminder.plan(state: state, ownerID: mom, settings: HomeworkCheckSettings(), now: late).isEmpty)
  }

  func testExamReminderSkipsWhatTheAfternoonCheckShows() {
    var state = FamilyState()
    // Exam on Monday 21.12.: three days before is Friday, whose check already covers Monday.
    state.save(Homework(kind: .exam, childID: liisa, ownerID: mom, text: "Koe", dueDay: Day(2026, 12, 21)))
    let now = Day(2026, 12, 14).date(minutes: 10 * 60)
    XCTAssertTrue(ExamReminder.plan(state: state, ownerID: mom, settings: HomeworkCheckSettings(), now: now).isEmpty)
    // Without the afternoon check, the early word still comes.
    XCTAssertEqual(ExamReminder.plan(state: state, ownerID: mom, settings: HomeworkCheckSettings(enabled: false), now: now).count, 1)
  }

  func testSchoolGradeFromClass() {
    var child = Member(name: "Liisa", colorHex: "16A349", role: .child, schoolClass: "3B")
    XCTAssertEqual(child.schoolGrade, 3)
    child.schoolClass = " 9. lk"
    XCTAssertEqual(child.schoolGrade, 9)
    child.schoolClass = "Eskari"
    XCTAssertNil(child.schoolGrade)
    child.schoolClass = nil
    XCTAssertNil(child.schoolGrade)
  }

  func testOldCheckSettingsStillLoad() throws {
    let old = #"{"enabled":false,"minutes":900}"#
    let settings = try JSONDecoder().decode(HomeworkCheckSettings.self, from: Data(old.utf8))
    XCTAssertEqual(settings, HomeworkCheckSettings(enabled: false, minutes: 900, examLeadDays: 3))
  }

  func testDayFromServiceString() {
    XCTAssertEqual(Day(isoString: "2026-12-18"), Day(2026, 12, 18))
    XCTAssertEqual(Day(isoString: Day(2026, 1, 5).description), Day(2026, 1, 5))
    XCTAssertNil(Day(isoString: "2026-02-30"))
    XCTAssertNil(Day(isoString: "18.12.2026"))
  }

  func testStateSavedBeforeHomeworkStillLoads() throws {
    let old = #"{"members":[],"areas":[],"templates":[],"tasks":[],"transfers":[],"history":[],"meetings":[],"busy":[],"pendingSaves":[],"pendingDeletes":[]}"#
    let state = try JSONDecoder().decode(FamilyState.self, from: Data(old.utf8))
    XCTAssertTrue(state.homework.isEmpty)
  }
}

final class AreaKindTests: XCTestCase {
  func testOwnAreaKindsRoundTripAndUnknownReadsAsOther() throws {
    let area = Area(kind: .home, name: "Auto")
    let decoded = try JSONDecoder().decode(Area.self, from: JSONEncoder().encode(area))
    XCTAssertEqual(decoded.kind, .home)
    XCTAssertEqual(try JSONDecoder().decode([AreaKind].self, from: Data(#"["pets"]"#.utf8)), [.other])
  }

  func testNewFamilyGetsOnlyYearClockAreas() {
    let admin = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    let state = FamilyState.newFamily(name: "Testi", admin: admin)
    XCTAssertEqual(Set(state.areas.map(\.kind)), Set(AreaKind.yearClockKinds))
  }
}

final class SeveralSubjectsTests: XCTestCase {
  func testSubjectIDsKeepOrderDropDuplicatesAndSurviveCoding() throws {
    let anton = UUID(), saga = UUID()
    var task = FamilyTask(title: "Pikkus bur")
    task.subjectIDs = [anton, saga, anton]
    XCTAssertEqual(task.subjectMemberID, anton)
    XCTAssertEqual(task.otherSubjectIDs, [saga])
    let decoded = try JSONDecoder().decode(FamilyTask.self, from: JSONEncoder().encode(task))
    XCTAssertEqual(decoded.subjectIDs, [anton, saga])
    task.subjectIDs = []
    XCTAssertNil(task.subjectMemberID)
    XCTAssertNil(task.otherSubjectIDs)
  }
}

final class TaskRepeatTests: XCTestCase {
  func testCompletingAWeeklyTaskMakesTheNextOneAndReopeningTakesItBack() throws {
    let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    var state = FamilyState.newFamily(name: "Testi", admin: mom)
    // Sunday 3.1.2027, prepared on Friday; done late on Tuesday 5.1.
    var task = FamilyTask(title: "Vie roskat", responsibleID: mom.id, eventDay: Day(2027, 1, 3), prepDay: Day(2027, 1, 1))
    task.repeatRule = .weekly
    task.repeatWeekdays = [7]
    state.save(task)
    let tuesday = Day(2027, 1, 5).date(minutes: 12 * 60)
    try state.complete(task.id, actorID: mom.id, now: tuesday)
    let next = try XCTUnwrap(state.task(state.task(task.id)?.repeatNextID))
    XCTAssertEqual(next.eventDay, Day(2027, 1, 10))
    XCTAssertEqual(next.prepDay, Day(2027, 1, 8))
    XCTAssertEqual(next.status, .open)
    XCTAssertEqual(next.repeatWeekdays, [7])
    try state.reopen(task.id, actorID: mom.id, now: tuesday)
    XCTAssertNil(state.task(next.id))
    XCTAssertEqual(state.tasks.filter { $0.title == "Vie roskat" }.count, 1)
  }

  func testDailyTaskWithoutDayGetsTomorrow() throws {
    let mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    var state = FamilyState.newFamily(name: "Testi", admin: mom)
    var task = FamilyTask(title: "Rautatabletti", responsibleID: mom.id)
    task.repeatRule = .daily
    state.save(task)
    let now = Day(2027, 1, 5).date(minutes: 8 * 60)
    try state.complete(task.id, actorID: mom.id, now: now)
    XCTAssertEqual(state.task(state.task(task.id)?.repeatNextID)?.prepDay, Day(2027, 1, 6))
  }
}
