import XCTest
@testable import TasanCore

final class MemoryAndProactiveTests: XCTestCase {
  var state: FamilyState!
  var mom: Member!
  var dad: Member!
  var eetu: Member!
  /// Tuesday.
  let today = Day(2026, 12, 15)

  override func setUp() {
    mom = Member(name: "Äiti", colorHex: "2560F5", role: .adminAdult)
    dad = Member(name: "Isä", colorHex: "EC602F", role: .adult)
    eetu = Member(name: "Eetu", colorHex: "9B51E0", role: .child, clothingSize: "128")
    state = .newFamily(name: "Virtanen", admin: mom)
    state.save(dad)
    state.save(eetu)
  }

  private func lesson(_ day: Day, minutes: Int = 16 * 60, responsible: UUID? = nil) -> FamilyTask {
    FamilyTask(title: "Musiikkitunti", responsibleID: responsible ?? dad.id, subjectMemberID: eetu.id, eventDay: day, eventMinutes: minutes, eventDurationMinutes: 45)
  }

  // MARK: Memory

  func testWeeklyTaskBecomesSuggestedRoutineOnce() {
    for weeks in 1...3 { state.save(lesson(today.adding(days: -7 * weeks))) }
    let learned = state.learnMemory(today: today)
    XCTAssertEqual(learned.count, 1)
    let fact = try! XCTUnwrap(learned.first)
    XCTAssertEqual(fact.kind, .routine)
    XCTAssertEqual(fact.status, .suggested)
    XCTAssertEqual(fact.routine?.weekday, 2)
    XCTAssertEqual(fact.routine?.minutes, 16 * 60)
    XCTAssertEqual(fact.routine?.usualResponsibleID, dad.id)
    XCTAssertEqual(fact.memberIDs, [eetu.id])
    XCTAssertEqual(fact.text, "Musiikkitunti tiistaisin klo 16.00")
    XCTAssertTrue(state.suggestedMemory.contains(fact))
    XCTAssertTrue(state.keptMemory().isEmpty, "Learned facts wait for an adult")

    XCTAssertTrue(state.learnMemory(today: today).isEmpty, "Learned once")
    var dismissed = fact
    dismissed.status = .dismissed
    state.save(dismissed)
    state.save(lesson(today.adding(days: -28), minutes: 17 * 60))
    XCTAssertTrue(state.learnMemory(today: today).isEmpty)
    XCTAssertEqual(state.memoryFact(fact.id)?.status, .dismissed, "A dismissed fact is not brought back")
  }

  func testTwoWeeksIsNotARoutine() {
    state.save(lesson(today.adding(days: -7)))
    state.save(lesson(today.adding(days: -14)))
    state.save(lesson(today.adding(days: -13)))
    XCTAssertTrue(state.learnMemory(today: today).isEmpty)
  }

  func testRoutineIdIsTheSameOnBothPhones() {
    for weeks in 1...3 { state.save(lesson(today.adding(days: -7 * weeks))) }
    var other = state!
    let a = state.learnMemory(today: today)
    let b = other.learnMemory(today: today)
    XCTAssertEqual(a.map(\.id), b.map(\.id))
  }

  func testSubscribedEventsTeachRoutines() {
    let subscription = CalendarSubscription(name: "FC Kasi", url: "https://example.com/a.ics", subjectMemberID: eetu.id)
    state.save(subscription)
    let occurrences = (0..<4).map { week -> CalendarOccurrence in
      let start = today.adding(days: -7 * week + 2).date(minutes: 17 * 60 + 30)
      return CalendarOccurrence(key: "t\(week)", title: "Jalkapallotreenit", start: start, end: start.addingTimeInterval(5400), isAllDay: false)
    }
    let learned = state.learnMemory(subscribed: [subscription.id: occurrences], today: today)
    XCTAssertEqual(learned.first?.routine?.title, "Jalkapallotreenit")
    XCTAssertEqual(learned.first?.routine?.weekday, 4)
    XCTAssertEqual(learned.first?.routine?.minutes, 17 * 60 + 30)
    XCTAssertEqual(learned.first?.memberIDs, [eetu.id])
  }

  func testDietWordsFromShopping() {
    let days = [today.adding(days: -20), today.adding(days: -10), today.adding(days: -3)]
    state.save(ShoppingHabits(memberID: mom.id, purchases: ["laktoositon maito": days, "leipä": days, "gluteeniton leipä": [today]]))
    let learned = state.learnMemory(today: today)
    XCTAssertEqual(learned.map(\.learnedValue), ["laktoositon"])
    XCTAssertEqual(learned.first?.kind, .diet)
    XCTAssertEqual(learned.first?.displayText(in: state, time: { "\($0)" }), "Perhe ostaa usein: laktoositon")
  }

  func testKeptMemoryAboutAMember() {
    let allergy = MemoryFact(kind: .diet, text: "Pähkinäallergia", memberIDs: [eetu.id])
    let family = MemoryFact(kind: .preference, text: "Ei lihaa arkisin")
    let dadsFact = MemoryFact(kind: .preference, text: "Tykkää kahvista", memberIDs: [dad.id])
    for fact in [allergy, family, dadsFact] { state.save(fact) }
    XCTAssertEqual(Set(state.keptMemory(about: [eetu.id]).map(\.id)), [allergy.id, family.id])
    XCTAssertEqual(state.keptMemory().first?.id, allergy.id, "Diets first")
  }

  func testOldFamilyFileWithoutMemoryStillLoads() throws {
    let data = Data(#"{"members":[],"tasks":[]}"#.utf8)
    let decoded = try JSONDecoder().decode(FamilyState.self, from: data)
    XCTAssertTrue(decoded.memoryFacts.isEmpty)
    XCTAssertTrue(decoded.suggestions.isEmpty)
  }

  func testMemoryAndSuggestionsSync() throws {
    let fact = MemoryFact(kind: .diet, text: "Kasvissyöjä", memberIDs: [eetu.id])
    state.save(fact)
    let ref = RecordRef(type: MemoryFact.recordType, id: fact.id)
    XCTAssertTrue(state.pendingSaves.contains(ref))
    let data = try XCTUnwrap(state.encodedRecord(ref))
    var other = FamilyState()
    XCTAssertTrue(try other.applyRemotePayload(type: MemoryFact.recordType, data: data))
    XCTAssertEqual(other.memoryFacts.first?.text, "Kasvissyöjä")
  }

  // MARK: Following a move

  func testMovedLessonOffersToMoveThePickup() throws {
    let tuesday = today.adding(days: 7)
    let music = lesson(tuesday)
    let pickup = FamilyTask(title: "Eetun nouto", responsibleID: mom.id, subjectMemberID: eetu.id, eventDay: tuesday, eventMinutes: 16 * 60 + 45)
    let unrelated = FamilyTask(title: "Hammaslääkäri", responsibleID: mom.id, subjectMemberID: eetu.id, eventDay: tuesday, eventMinutes: 8 * 60)
    let otherChild = FamilyTask(title: "Liisan nouto", responsibleID: mom.id, eventDay: tuesday, eventMinutes: 16 * 60 + 45)
    for task in [music, pickup, unrelated, otherChild] { state.save(task) }

    let before = state!
    var moved = music
    moved.eventDay = tuesday.adding(days: 2)
    moved.eventMinutes = 17 * 60
    state.save(moved)
    let made = state.noteMoves(since: before, actorID: dad.id)

    XCTAssertEqual(made.count, 1)
    let suggestion = try XCTUnwrap(made.first)
    XCTAssertEqual(suggestion.relatedTaskID, pickup.id)
    XCTAssertEqual(Set(suggestion.memberIDs), [mom.id, dad.id])
    XCTAssertEqual(state.pendingSuggestions(for: mom.id, today: today).map(\.id), [suggestion.id])
    XCTAssertEqual(suggestion.relatedTarget?.day, tuesday.adding(days: 2))
    XCTAssertEqual(suggestion.relatedTarget?.minutes, 17 * 60 + 45)

    // Noticing the same move again, or on the other phone, makes no second suggestion.
    XCTAssertTrue(state.noteMoves(since: before, actorID: mom.id).isEmpty)

    let afterMove = state!
    let movedPickup = try state.acceptSuggestion(suggestion.id, actorID: mom.id, today: today)
    XCTAssertEqual(movedPickup.eventDay, tuesday.adding(days: 2))
    XCTAssertEqual(movedPickup.eventMinutes, 17 * 60 + 45)
    XCTAssertEqual(state.suggestion(suggestion.id)?.status, .accepted)
    XCTAssertTrue(state.pendingSuggestions(for: mom.id, today: today).isEmpty)
    XCTAssertTrue(state.noteMoves(since: afterMove, actorID: mom.id).isEmpty, "Moving the pickup does not offer to move the lesson")
  }

  func testCloseTaskWithoutFetchingWordFollowsButFarOneDoesNot() {
    let day = today.adding(days: 3)
    let match = FamilyTask(title: "Ottelu", responsibleID: dad.id, subjectMemberID: eetu.id, eventDay: day, eventMinutes: 12 * 60, eventDurationMinutes: 60)
    let snack = FamilyTask(title: "Eväät mukaan", responsibleID: mom.id, subjectMemberID: eetu.id, eventDay: day, eventMinutes: 11 * 60 + 45)
    let evening = FamilyTask(title: "Saunailta", responsibleID: mom.id, subjectMemberID: eetu.id, eventDay: day, eventMinutes: 18 * 60)
    for task in [match, snack, evening] { state.save(task) }
    let before = state!
    var moved = match
    moved.eventMinutes = 14 * 60
    state.save(moved)
    XCTAssertEqual(state.noteMoves(since: before, actorID: dad.id).map(\.relatedTaskID), [snack.id])
  }

  func testPreparationDayLeftBehindIsOffered() throws {
    let party = FamilyTask(title: "Synttärit", responsibleID: mom.id, eventDay: today.adding(days: 10), prepDay: today.adding(days: 7))
    state.save(party)
    let before = state!
    var moved = party
    moved.eventDay = today.adding(days: 17)
    state.save(moved)
    let made = state.noteMoves(since: before, actorID: mom.id)
    XCTAssertEqual(made.count, 1)
    XCTAssertTrue(made[0].movesPreparation)
    let result = try state.acceptSuggestion(made[0].id, actorID: mom.id, today: today)
    XCTAssertEqual(result.prepDay, today.adding(days: 14))
    XCTAssertEqual(result.eventDay, today.adding(days: 17))
  }

  func testSuggestionLapsesWhenTheRelatedTaskMovesAnotherWay() {
    let day = today.adding(days: 7)
    let music = lesson(day)
    let pickup = FamilyTask(title: "Hae Eetu", responsibleID: mom.id, subjectMemberID: eetu.id, eventDay: day, eventMinutes: 16 * 60 + 45)
    state.save(music)
    state.save(pickup)
    let before = state!
    var moved = music
    moved.eventMinutes = 15 * 60
    state.save(moved)
    let made = state.noteMoves(since: before, actorID: dad.id)
    XCTAssertEqual(made.count, 1)
    var manual = pickup
    manual.eventMinutes = 15 * 60 + 30
    state.save(manual)
    XCTAssertTrue(state.pendingSuggestions(for: mom.id, today: today).isEmpty)
    XCTAssertThrowsError(try state.acceptSuggestion(made[0].id, actorID: mom.id, today: today))
  }

  func testAcceptingASameDayMoveDoesNotOfferToMoveTheEventBack() throws {
    let day = today.adding(days: 7)
    let music = lesson(day)
    let pickup = FamilyTask(title: "Hae Eetu", responsibleID: mom.id, subjectMemberID: eetu.id, eventDay: day, eventMinutes: 16 * 60 + 45)
    state.save(music)
    state.save(pickup)
    var before = state!
    var moved = music
    moved.eventMinutes = 17 * 60
    state.save(moved)
    let made = state.noteMoves(since: before, actorID: dad.id)
    XCTAssertEqual(made.count, 1)
    before = state!
    try state.acceptSuggestion(made[0].id, actorID: mom.id, today: today)
    XCTAssertEqual(state.task(pickup.id)?.eventMinutes, 17 * 60 + 45)
    XCTAssertTrue(state.noteMoves(since: before, actorID: mom.id).isEmpty)
  }

  func testTransportWords() {
    XCTAssertTrue(ProactiveRules.isTransport("Eetun nouto"))
    XCTAssertTrue(ProactiveRules.isTransport("Hae Liisa treeneistä"))
    XCTAssertTrue(ProactiveRules.isTransport("Hämta Eetu"))
    XCTAssertTrue(ProactiveRules.isTransport("Pick up Eetu"))
    XCTAssertTrue(ProactiveRules.isTransport("Kyydit turnaukseen"))
    XCTAssertFalse(ProactiveRules.isTransport("Hammaslääkäri"))
    XCTAssertFalse(ProactiveRules.isTransport("Vietnam-ilta"))
  }

  // MARK: Preparation

  func testPrepareCandidatesSkipRoutinesAndAskedEvents() {
    let beach = FamilyTask(title: "Rantaloma", responsibleID: mom.id, subjectMemberID: eetu.id, eventDay: today.adding(days: 20))
    let tomorrow = FamilyTask(title: "Retki", responsibleID: mom.id, eventDay: today.adding(days: 1))
    let dads = FamilyTask(title: "Mökkireissu", responsibleID: dad.id, eventDay: today.adding(days: 12))
    let open = FamilyTask(title: "Koulun joulujuhla", eventDay: today.adding(days: 5))
    for task in [beach, tomorrow, dads, open] { state.save(task) }
    for weeks in 0...3 { state.save(lesson(today.adding(days: 7 * weeks - 14), responsible: mom.id)) }
    state.learnMemory(today: today)

    let candidates = ProactiveRules.prepareCandidates(in: state, memberID: mom.id, today: today, asked: [])
    XCTAssertEqual(candidates.map(\.title), ["Koulun joulujuhla", "Rantaloma"], "Open tasks go to the admin; lessons are routines")
    let asked: Set<String> = [ProactiveRules.askedKey(beach)]
    XCTAssertEqual(ProactiveRules.prepareCandidates(in: state, memberID: mom.id, today: today, asked: asked).map(\.title), ["Koulun joulujuhla"])
    XCTAssertEqual(ProactiveRules.prepareCandidates(in: state, memberID: dad.id, today: today, asked: []).map(\.title), ["Mökkireissu"])
  }

  func testAcceptedPreparationBecomesATaskUnderTheEvent() throws {
    let beach = FamilyTask(title: "Rantaloma", responsibleID: mom.id, subjectMemberID: eetu.id, eventDay: today.adding(days: 20))
    state.save(beach)
    let made = state.addPrepareSuggestions(
      [(title: "Osta Eetulle uimapuku (128)", detail: "Viime kesän on todennäköisesti pieni", daysBefore: 7, reason: "Rantaloma"),
       (title: "Osta Eetulle uimapuku (128)", detail: nil, daysBefore: 7, reason: nil),
       (title: " ", detail: nil, daysBefore: 1, reason: nil)],
      for: beach.id
    )
    XCTAssertEqual(made.count, 1)
    XCTAssertEqual(made[0].memberIDs, [mom.id])
    XCTAssertTrue(state.addPrepareSuggestions([(title: "osta eetulle uimapuku 128", detail: nil, daysBefore: 3, reason: nil)], for: beach.id).isEmpty, "Same idea again")

    let task = try state.acceptSuggestion(made[0].id, actorID: mom.id, today: today)
    XCTAssertEqual(task.parentTaskID, beach.id)
    XCTAssertEqual(task.responsibleID, mom.id)
    XCTAssertEqual(task.subjectMemberID, eetu.id)
    XCTAssertEqual(task.eventDay, today.adding(days: 13))
    XCTAssertEqual(state.history(for: .task(task.id)).first?.note, HistoryEntry.suggestionNote)
    XCTAssertTrue(state.pendingSuggestions(for: mom.id, today: today).isEmpty)
  }

  func testDismissAndCleanUp() {
    let trip = FamilyTask(title: "Laskettelureissu", responsibleID: mom.id, eventDay: today.adding(days: 10))
    state.save(trip)
    let made = state.addPrepareSuggestions([(title: "Tarkista kypärän koko", detail: nil, daysBefore: 5, reason: nil)], for: trip.id)
    state.dismissSuggestion(made[0].id, actorID: mom.id)
    XCTAssertEqual(state.suggestion(made[0].id)?.status, .dismissed)
    XCTAssertTrue(state.pendingSuggestions(for: mom.id, today: today).isEmpty)
    state.removeOldSuggestions(today: today.adding(days: 30))
    XCTAssertTrue(state.suggestions.isEmpty)
  }
}
