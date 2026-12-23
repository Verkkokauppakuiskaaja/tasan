import XCTest
@testable import TasanCore

final class ListsTests: XCTestCase {
  var state: FamilyState!
  var mom: Member!
  var dad: Member!
  var liisa: Member!
  var eetu: Member!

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

  func testQuickAddSplitsAndSkipsTwins() {
    let list = state.ensureShoppingList(createdBy: mom.id)
    state.addItems("maito, leipä;\nbanaanit", to: list.id, addedBy: mom.id)
    XCTAssertEqual(state.items(in: list.id).map(\.title), ["maito", "leipä", "banaanit"])
    state.addItems("Maito 2 l", to: list.id, addedBy: dad.id)
    XCTAssertEqual(state.items(in: list.id).count, 3, "milk is already on the list")
  }

  func testShoppingListIsSharedByBothPhones() {
    var other = state!
    let mine = state.ensureShoppingList(createdBy: mom.id)
    let theirs = other.ensureShoppingList(createdBy: dad.id)
    XCTAssertEqual(mine.id, theirs.id)
    XCTAssertEqual(state.ensureShoppingList(createdBy: mom.id).id, mine.id)
  }

  func testNormalizedName() {
    XCTAssertEqual(ListRules.normalizedName("Kevytmaito 2 l"), "kevytmaito")
    XCTAssertEqual(ListRules.normalizedName("2 kevytmaito"), "kevytmaito")
    XCTAssertEqual(ListRules.normalizedName("kevytmaito 2kpl"), "kevytmaito")
    XCTAssertEqual(ListRules.normalizedName("Jauheliha 400g"), "jauheliha")
    XCTAssertEqual(ListRules.normalizedName("Tomaattimurska"), "tomaattimurska")
  }

  func testClassifierUsesTheHeadOfACompound() {
    XCTAssertEqual(ShoppingClassifier.guess("kevytmaito"), .dairy)
    XCTAssertEqual(ShoppingClassifier.guess("maitosuklaa"), .snacks)
    XCTAssertEqual(ShoppingClassifier.guess("Banaanit"), .produce)
    XCTAssertEqual(ShoppingClassifier.guess("kananmunat"), .dairy)
    XCTAssertEqual(ShoppingClassifier.guess("jauheliha 400 g"), .meatFish)
    XCTAssertEqual(ShoppingClassifier.guess("appelsiinimehu"), .drinks)
    XCTAssertEqual(ShoppingClassifier.guess("ruisleipä"), .bakery)
    XCTAssertEqual(ShoppingClassifier.guess("pakastemustikka"), .frozen)
    XCTAssertEqual(ShoppingClassifier.guess("wc-paperi"), .household)
    XCTAssertEqual(ShoppingClassifier.guess("kaurajuoma"), .dairy)
    XCTAssertEqual(ShoppingClassifier.guess("hammastahna"), .hygiene)
    XCTAssertEqual(ShoppingClassifier.guess("vaipat"), .kids)
    XCTAssertEqual(ShoppingClassifier.guess("lahjapaperi"), .other)
  }

  func testMovedItemKeepsItsSectionNextTime() {
    let list = state.ensureShoppingList(createdBy: mom.id)
    let item = state.addItems("Oltermanni", to: list.id, addedBy: mom.id)[0]
    state.move(itemID: item.id, to: .meatFish, by: mom.id)
    let tofu = state.addItems("Tofu", to: list.id, addedBy: dad.id)[0]
    XCTAssertEqual(state.shoppingKnowledge.section(for: tofu), .other)
    state.move(itemID: tofu.id, to: .dairy, by: dad.id)
    // Next week, a fresh "tofu" item lands in dairy without moving it.
    XCTAssertEqual(state.shoppingKnowledge.section(forTitle: "tofu"), .dairy)
    XCTAssertEqual(state.shoppingKnowledge.section(forTitle: "Oltermanni"), .meatFish)
  }

  func testStoreOrderFollowsTheOrderOfTicks() {
    let list = state.ensureShoppingList(createdBy: mom.id)
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let defaultOrder = state.shoppingKnowledge.orderedSections(listID: list.id)
    XCTAssertEqual(defaultOrder.first, .produce)
    XCTAssertLessThan(defaultOrder.firstIndex(of: .produce)!, defaultOrder.firstIndex(of: .frozen)!)

    // This store has the freezers at the door and the fruit at the back.
    for trip in 0..<3 {
      let items = state.addItems("jäätelö, ruisleipä, banaani", to: list.id, addedBy: mom.id)
      for (index, item) in items.enumerated() {
        state.setChecked(item.id, true, by: mom.id, now: start.addingTimeInterval(Double(trip * 10_000 + index * 60)))
      }
      state.finishShoppingTrip(listID: list.id, by: mom.id, today: Day(2026, 12, 1 + trip * 7))
    }
    let learned = state.shoppingKnowledge.orderedSections(listID: list.id)
    XCTAssertLessThan(learned.firstIndex(of: .frozen)!, learned.firstIndex(of: .bakery)!)
    XCTAssertLessThan(learned.firstIndex(of: .bakery)!, learned.firstIndex(of: .produce)!)
    XCTAssertTrue(state.items(in: list.id).isEmpty, "bought items are cleared")

    let grouped = state.shoppingKnowledge.grouped(
      state.addItems("banaani, pakastepizza", to: list.id, addedBy: dad.id),
      listID: list.id
    )
    XCTAssertEqual(grouped.map(\.section), [.frozen, .produce])
  }

  func testOnlyMyOwnTicksTeachTheOrder() {
    let list = state.ensureShoppingList(createdBy: mom.id)
    let items = state.addItems("jäätelö, banaani", to: list.id, addedBy: mom.id)
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    state.setChecked(items[0].id, true, by: dad.id, now: start)
    state.setChecked(items[1].id, true, by: mom.id, now: start.addingTimeInterval(60))
    state.finishShoppingTrip(listID: list.id, by: mom.id, today: Day(2026, 12, 1))
    let habits = state.shoppingHabits.first { $0.id == mom.id }!
    XCTAssertNil(habits.sectionOrder[list.id.uuidString], "one section of my own is not an order")
    XCTAssertEqual(habits.purchases["jäätelö"], [Day(2026, 12, 1)], "but every bought item counts as a purchase")
  }

  func testTwoPhonesLearnIntoSeparateRecords() {
    let list = state.ensureShoppingList(createdBy: mom.id)
    var dadsPhone = state!
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let a = state.addItems("maito", to: list.id, addedBy: mom.id)[0]
    state.setChecked(a.id, true, by: mom.id, now: start)
    state.finishShoppingTrip(listID: list.id, by: mom.id, today: Day(2026, 12, 1))
    let b = dadsPhone.addItems("maito", to: list.id, addedBy: dad.id)[0]
    dadsPhone.setChecked(b.id, true, by: dad.id, now: start)
    dadsPhone.finishShoppingTrip(listID: list.id, by: dad.id, today: Day(2026, 12, 4))
    // Sync: each phone's habits record arrives on the other.
    for habits in dadsPhone.shoppingHabits { state.applyRemote(habits) }
    XCTAssertEqual(state.shoppingHabits.count, 2)
    XCTAssertEqual(state.shoppingKnowledge.purchases["maito"], [Day(2026, 12, 1), Day(2026, 12, 4)])
  }

  func testDueSuggestions() {
    var habits = ShoppingHabits(memberID: mom.id)
    habits.purchases = [
      "maito": [Day(2026, 12, 1), Day(2026, 12, 4), Day(2026, 12, 7)],
      "kahvi": [Day(2026, 10, 1), Day(2026, 10, 15), Day(2026, 10, 29)],
      "sipsit": [Day(2026, 12, 20)],
    ]
    habits.spellings = ["maito": "Maito", "kahvi": "Kahvi"]
    let knowledge = ShoppingKnowledge([habits])
    let due = knowledge.dueSuggestions(today: Day(2026, 12, 10), excluding: [])
    XCTAssertEqual(due.map(\.title), ["Maito"], "coffee was due a month ago and is likely bought elsewhere now; crisps once is no habit")
    XCTAssertEqual(due.first?.intervalDays, 3)
    XCTAssertTrue(knowledge.dueSuggestions(today: Day(2026, 12, 10), excluding: ["maito 1l"]).isEmpty)
    XCTAssertEqual(knowledge.dueSuggestions(today: Day(2026, 11, 12), excluding: []).map(\.title), ["Kahvi"])
  }

  func testCompletions() {
    var habits = ShoppingHabits(memberID: mom.id)
    habits.purchases = [
      "kevytmaito": [Day(2026, 12, 1), Day(2026, 12, 4)],
      "kermaviili": [Day(2026, 12, 1)],
      "kerma": [Day(2026, 12, 1), Day(2026, 12, 2), Day(2026, 12, 3)],
    ]
    habits.spellings = ["kerma": "Kerma", "kermaviili": "Kermaviili"]
    let knowledge = ShoppingKnowledge([habits])
    XCTAssertEqual(knowledge.completions(for: "ker", excluding: []), ["Kerma", "Kermaviili"])
    XCTAssertEqual(knowledge.completions(for: "ker", excluding: ["kerma"]), ["Kermaviili"])
    XCTAssertEqual(knowledge.completions(for: "k", excluding: []), [])
  }

  func testStaleTicksFinishTheTrip() {
    let list = state.ensureShoppingList(createdBy: mom.id)
    let items = state.addItems("maito, leipä, olut", to: list.id, addedBy: mom.id)
    let morning = Date(timeIntervalSince1970: 1_800_000_000)
    state.setChecked(items[0].id, true, by: mom.id, now: morning)
    state.setChecked(items[1].id, true, by: dad.id, now: morning)
    state.finishStaleShoppingTrips(by: mom.id, now: morning.addingTimeInterval(3600))
    XCTAssertEqual(state.items(in: list.id).count, 3, "an hour is still the same trip")
    state.finishStaleShoppingTrips(by: mom.id, now: morning.addingTimeInterval(7 * 3600))
    XCTAssertEqual(state.items(in: list.id).map(\.title), ["leipä", "olut"], "dad's tick is left for dad's phone")
  }

  func testGearTemplateMakesItemsPerPerson() throws {
    let template = ListTemplates.byKey["trip.cottage"]!
    let list = try state.createList(
      kind: .gear, title: template.title, template: template, members: [liisa, eetu], createdBy: mom.id
    )
    let items = state.items(in: list.id)
    let perPerson = template.items.filter(\.perPerson).count
    let shared = template.items.count - perPerson
    XCTAssertEqual(items.count, perPerson * 2 + shared)
    XCTAssertEqual(items.first?.title, "Vaihtovaatteet")
    XCTAssertEqual(items.first?.forMemberID, liisa.id)
    XCTAssertTrue(items.allSatisfy(\.isBuiltInText))
    XCTAssertEqual(list.displayTitle, "Mökkiviikonloppu")
  }

  func testPackingAgainResetsTicks() throws {
    let template = ListTemplates.byKey["gear.swimming"]!
    let list = try state.createList(kind: .gear, title: template.title, subjectMemberID: liisa.id, template: template, createdBy: mom.id)
    for item in state.items(in: list.id).prefix(3) { state.setChecked(item.id, true, by: mom.id) }
    XCTAssertEqual(state.listProgress(list.id).checked, 3)
    state.resetChecks(in: list.id)
    XCTAssertEqual(state.listProgress(list.id).checked, 0)
    XCTAssertEqual(state.listProgress(list.id).total, template.items.count, "gear items stay for the next time")
  }

  func testGearListsLinkToMatchingTasks() throws {
    let football = ListTemplates.byKey["gear.football"]!
    let liisasList = try state.createList(kind: .gear, title: "Liisan futis", subjectMemberID: liisa.id, template: football, createdBy: mom.id)
    let swim = try state.createList(kind: .gear, title: "Uimahalli", template: ListTemplates.byKey["gear.swimming"]!, createdBy: mom.id)
    let liisasGame = FamilyTask(title: "Futisturnaus Tampereella", subjectMemberID: liisa.id)
    let eetusGame = FamilyTask(title: "Jalkapallo-ottelu", subjectMemberID: eetu.id)
    let swimming = FamilyTask(title: "Uimakoulu", subjectMemberID: eetu.id)
    XCTAssertEqual(state.gearLists(for: liisasGame).map(\.id), [liisasList.id])
    XCTAssertEqual(state.gearLists(for: eetusGame).map(\.id), [], "Liisa's list is not Eetu's")
    XCTAssertEqual(state.gearLists(for: swimming).map(\.id), [swim.id])
  }

  func testOwnGearListGetsKeywordsFromItsName() throws {
    let list = try state.createList(kind: .gear, title: "Ratsastustunti", createdBy: mom.id)
    XCTAssertEqual(list.keywords, ["ratsastustunti"])
    XCTAssertThrowsError(try state.createList(kind: .checklist, title: "  ", createdBy: mom.id))
  }

  func testInfoCardFieldsAndPhoneNumbers() throws {
    let card = try state.createList(kind: .infoCard, title: "Neuvola", template: ListTemplates.byKey["info.health"]!, createdBy: mom.id)
    XCTAssertEqual(card.fields.map(\.label), ["Terveydenhoitaja", "Puhelin", "Ajanvaraus", "Osoite", "Asiakasnumero"])
    XCTAssertEqual(InfoField(label: "Puhelin", value: "040 123 4567").phoneNumber, "0401234567")
    XCTAssertEqual(InfoField(label: "Puhelin", value: "+358 (40) 123-4567").phoneNumber, "+358401234567")
    XCTAssertNil(InfoField(label: "Salasana", value: "kissa123").phoneNumber)
    XCTAssertNil(InfoField(label: "Luokka", value: "2").phoneNumber)
    let blank = try state.createList(kind: .infoCard, title: "Mummola", createdBy: mom.id)
    XCTAssertEqual(blank.fields.map(\.label), ListTemplates.defaultInfoFields)
  }

  func testDeletingAListDeletesItsItems() throws {
    let list = try state.createList(kind: .checklist, title: "Joululahjat", createdBy: mom.id)
    state.addItems("Lego, kirja", to: list.id, addedBy: mom.id)
    state.pendingSaves = []
    state.deleteList(list.id)
    XCTAssertTrue(state.lists.isEmpty)
    XCTAssertTrue(state.listItems.isEmpty)
    XCTAssertEqual(state.pendingDeletes.count, 3)
  }

  func testListRecordsSyncAsPayloads() throws {
    let list = try state.createList(kind: .note, title: "Joulun ruokalista", createdBy: mom.id)
    var edited = list
    edited.body = "Kinkku, laatikot, rosolli"
    state.save(edited)
    let data = try XCTUnwrap(state.encodedRecord(RecordRef(type: FamilyList.recordType, id: list.id)))
    var other = FamilyState()
    XCTAssertTrue(try other.applyRemotePayload(type: FamilyList.recordType, data: data))
    XCTAssertEqual(other.list(list.id)?.body, "Kinkku, laatikot, rosolli")
  }

  func testOldSavedStateWithoutListsStillLoads() throws {
    // A family.json written before lists existed has no "lists" keys.
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .millisecondsSince1970
    var json = try JSONSerialization.jsonObject(with: encoder.encode(state!)) as! [String: Any]
    json.removeValue(forKey: "lists")
    json.removeValue(forKey: "listItems")
    json.removeValue(forKey: "shoppingHabits")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    let loaded = try decoder.decode(FamilyState.self, from: JSONSerialization.data(withJSONObject: json))
    XCTAssertEqual(loaded.members.count, 4)
    XCTAssertTrue(loaded.lists.isEmpty)
  }
}
