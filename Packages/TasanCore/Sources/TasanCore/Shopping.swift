import Foundation

/*
 * The shopping list in the order of the store's shelves.
 *
 * Each item falls in a store section: first what the family has
 * taught (an item once moved to "Pakasteet" stays there), then a
 * Finnish word list. Sections start in a typical Finnish
 * supermarket order and then follow the order in which items are
 * actually ticked in the store: tick the bread before the fruit a
 * few times and bread moves first.
 *
 * Each adult's phone learns into its own ShoppingHabits record
 * (one per member, like SharedBusy), so two phones never overwrite
 * each other's learning; the app reads them all merged.
 */

public enum StoreSection: String, Codable, CaseIterable, Sendable {
  case produce
  case bakery
  case meatFish
  case dairy
  case dryGoods
  case frozen
  case drinks
  case snacks
  case household
  case hygiene
  case kids
  case pets
  case other

  public var finnishTitle: String {
    switch self {
    case .produce: return "Hedelmät ja vihannekset"
    case .bakery: return "Leipä"
    case .meatFish: return "Liha, kala ja leikkeleet"
    case .dairy: return "Maito, juusto ja munat"
    case .dryGoods: return "Kuivatuotteet ja säilykkeet"
    case .frozen: return "Pakasteet"
    case .drinks: return "Juomat"
    case .snacks: return "Herkut ja naposteltavat"
    case .household: return "Koti ja siivous"
    case .hygiene: return "Hygienia"
    case .kids: return "Lapset ja vauvat"
    case .pets: return "Lemmikit"
    case .other: return "Muut"
    }
  }

  public var title: String { CoreText.text(finnishTitle) }

  public var symbolName: String {
    switch self {
    case .produce: return "carrot.fill"
    case .bakery: return "birthday.cake.fill"
    case .meatFish: return "fish.fill"
    case .dairy: return "cup.and.saucer.fill"
    case .dryGoods: return "takeoutbag.and.cup.and.straw.fill"
    case .frozen: return "snowflake"
    case .drinks: return "waterbottle.fill"
    case .snacks: return "popcorn.fill"
    case .household: return "sparkles"
    case .hygiene: return "comb.fill"
    case .kids: return "teddybear.fill"
    case .pets: return "pawprint.fill"
    case .other: return "basket.fill"
    }
  }

  /// 0 at the entrance, 1 at the checkout, in a typical Finnish supermarket.
  public var defaultPosition: Double {
    let all = Self.allCases
    return Double(all.firstIndex(of: self)!) / Double(all.count - 1)
  }
}

// MARK: - Guessing the section

public enum ShoppingClassifier {
  /*
   * Finnish compounds put the head word last: "kevytmaito" is milk,
   * "maitosuklaa" is chocolate. So the keyword that ends last in
   * the name wins, then the longer one. Inflected plurals
   * ("banaanit", "kananmunat") still contain the stem.
   */
  static let keywords: [(String, StoreSection)] = {
    var list: [(String, StoreSection)] = []
    func add(_ section: StoreSection, _ words: String) {
      for word in words.split(separator: " ") { list.append((String(word), section)) }
    }
    add(.produce, """
      banaani omena appelsiini mandariini klementiini sitruuna lime päärynä viinirypäle rypäle meloni \
      ananas mango kiivi avokado mansikka mustikka vadelma puolukka marja hedelmä kurkku tomaatti \
      paprika salaatti jäävuori rucola pinaatti kaali parsakaali kukkakaali porkkana peruna sipuli \
      valkosipuli purjo kesäkurpitsa munakoiso sieni herkkusieni tilli persilja basilika yrtti \
      inkivääri retiisi lanttu nauris punajuuri selleri maissintähkä vihannes kasvis taateli
      """)
    add(.bakery, """
      leipä ruisleipä paahtoleipä sämpylä patonki pulla korvapuusti croissant näkkileipä hapankorppu \
      tortilla pita leivos kakkupohja karjalanpiirakka piirakka rieska bagel
      """)
    add(.meatFish, """
      liha jauheliha naudanliha sika possu kinkku kana broileri kalkkuna filee nakki makkara \
      lenkki grillimakkara pekoni leikkele salami meetvursti kebab lohi kala tonnikala katkarapu \
      silli kirjolohi seiti muikku pihvi fileesuikale suikale paisti kassler maksalaatikko lihapulla
      """)
    add(.dairy, """
      maito kevytmaito rasvaton täysmaito piimä kerma kuohukerma ruokakerma vispikerma jogurtti \
      viili rahka raejuusto juusto voi margariini levite muna kananmuna smetana ranskankerma \
      tuorejuusto mozzarella feta halloumi parmesan kaurajuoma soijajuoma kauramaito vanukas \
      maitorahka ruokajuoma kaurajogurtti oltermanni edam emmental
      """)
    add(.dryGoods, """
      pasta spagetti makaroni nuudeli riisi puuro kaurahiutale hiutale mysli murot muro jauho \
      vehnäjauho sokeri suola pippuri mauste öljy oliiviöljy rypsiöljy etikka ketsuppi sinappi \
      majoneesi kastike pesto säilyke murska tomaattimurska papu kikherne linssi keitto \
      liemikuutio liemi hunaja hillo marmeladi kahvi tee kaakao leivinjauhe hiiva vanilja \
      kaneli pähkinä manteli rusina siemen tacokastike tacokuori kookosmaito soija
      """)
    add(.frozen, """
      pakaste jäätelö pakastepizza pizza ranskanperuna pakastemarja pakastevihannes kalapuikko \
      jäävesi jääpala pinaattiohukainen ohukainen lihapiirakka
      """)
    add(.drinks, """
      mehu tuoremehu appelsiinimehu limsa limonadi kivennäisvesi vesi olut siideri viini \
      energiajuoma juoma kokis pillimehu smoothie
      """)
    add(.snacks, """
      suklaa karkki karamelli irtokarkki sipsi popcorn keksi pikkuleipä nachot lakritsi \
      salmiakki pastilli purukumi välipalapatukka patukka sipsit jälkiruoka
      """)
    add(.household, """
      wc-paperi talouspaperi vessapaperi pesuaine pyykinpesuaine astianpesuaine tiskiaine \
      konetiskiaine huuhtelukirkaste roskapussi jätesäkki foliot folio leivinpaperi kelmu \
      pakastepussi tiskiharja tiskisieni siivous puhdistusaine kynttilä paristo lamppu tulitikku
      """)
    add(.hygiene, """
      shampoo hoitoaine saippua suihkusaippua hammastahna hammasharja deodorantti deo \
      aurinkorasva rasva voide terveyssite tampooni partahöylä vanupuikko lääke laastari \
      kuumemittari särkylääke nenäliina käsidesi
      """)
    add(.kids, """
      vaippa vaipat lastenruoka soseet sose korvike tutti kosteuspyyhe vauva
      """)
    add(.pets, """
      kissanruoka koiranruoka kissanhiekka hiekka herkkuluu lemmikki
      """)
    return list
  }()

  /// Words that decide the section wherever they are in the name.
  static let overriding: [(String, StoreSection)] = [
    ("pakaste", .frozen), ("jäätelö", .frozen),
  ]

  public static func guess(_ name: String) -> StoreSection {
    let normalized = ListRules.normalizedName(name)
    for (word, section) in overriding where normalized.contains(word) {
      return section
    }
    var best: (end: Int, length: Int, section: StoreSection)?
    for (word, section) in keywords {
      guard let range = normalized.range(of: word, options: .backwards) else { continue }
      let end = normalized.distance(from: normalized.startIndex, to: range.upperBound)
      let candidate = (end: end, length: word.count, section: section)
      if let current = best {
        // The head of a compound ends at the end of the word; a plural "t" or "a" may follow it.
        if (candidate.end, candidate.length) > (current.end, current.length) { best = candidate }
      } else {
        best = candidate
      }
    }
    return best?.section ?? .other
  }
}

// MARK: - Learned habits

public struct ShoppingHabits: FamilyRecord {
  public static let recordType = "ShoppingHabits"

  public struct SectionPosition: Codable, Equatable, Sendable {
    /// 0 = first in the store, 1 = last.
    public var average: Double
    public var trips: Int

    public init(average: Double, trips: Int) {
      self.average = average
      self.trips = trips
    }
  }

  public struct SectionChoice: Codable, Equatable, Sendable {
    public var section: StoreSection
    public var date: Date

    public init(section: StoreSection, date: Date) {
      self.section = section
      self.date = date
    }
  }

  /// Same as the member id: each adult's phone writes only its own.
  public var id: UUID
  /// Shopping list id → section → where it comes in the store.
  public var sectionOrder: [String: [String: SectionPosition]]
  /// Normalized item name → the section someone moved it to.
  public var sectionChoices: [String: SectionChoice]
  /// Normalized item name → recent days it was bought, oldest first.
  public var purchases: [String: [Day]]
  /// Normalized item name → how it was last written, for suggestions.
  public var spellings: [String: String]
  public var modifiedAt: Date

  public init(
    memberID: UUID,
    sectionOrder: [String: [String: SectionPosition]] = [:],
    sectionChoices: [String: SectionChoice] = [:],
    purchases: [String: [Day]] = [:],
    spellings: [String: String] = [:],
    modifiedAt: Date = Date()
  ) {
    self.id = memberID
    self.sectionOrder = sectionOrder
    self.sectionChoices = sectionChoices
    self.purchases = purchases
    self.spellings = spellings
    self.modifiedAt = modifiedAt
  }

  static let maxPurchaseDays = 12
  /// Older trips weigh less, so a changed store layout is learned within a few visits.
  static let memoryTrips = 6

  /*
   * Learns from one shopping trip: the order in which this person
   * ticked items gives the order of sections in the store, and
   * every bought item adds a purchase day.
   */
  public mutating func learnTrip(listID: UUID, myTicks: [ListItem], bought: [ListItem], sectionOf: (ListItem) -> StoreSection, day: Day) {
    var sequence: [StoreSection] = []
    for item in myTicks.sorted(by: { ($0.checkedAt ?? .distantPast) < ($1.checkedAt ?? .distantPast) }) {
      let section = sectionOf(item)
      if !sequence.contains(section) { sequence.append(section) }
    }
    if sequence.count >= 2 {
      var order = sectionOrder[listID.uuidString] ?? [:]
      for (index, section) in sequence.enumerated() {
        let position = Double(index) / Double(sequence.count - 1)
        if var known = order[section.rawValue] {
          let weight = Double(min(known.trips, Self.memoryTrips))
          known.average = (known.average * weight + position) / (weight + 1)
          known.trips += 1
          order[section.rawValue] = known
        } else {
          order[section.rawValue] = SectionPosition(average: position, trips: 1)
        }
      }
      sectionOrder[listID.uuidString] = order
    }

    for item in bought {
      let key = ListRules.normalizedName(item.title)
      guard !key.isEmpty else { continue }
      var days = purchases[key] ?? []
      if days.last != day { days.append(day) }
      purchases[key] = Array(days.suffix(Self.maxPurchaseDays))
      spellings[key] = item.displayTitle
    }
  }

  public mutating func remember(section: StoreSection, for title: String, now: Date = Date()) {
    let key = ListRules.normalizedName(title)
    guard !key.isEmpty else { return }
    sectionChoices[key] = SectionChoice(section: section, date: now)
  }
}

/// Everything the family's phones have learned, read together.
public struct ShoppingKnowledge: Sendable {
  public var sectionOrder: [String: [String: ShoppingHabits.SectionPosition]] = [:]
  public var sectionChoices: [String: ShoppingHabits.SectionChoice] = [:]
  public var purchases: [String: [Day]] = [:]
  public var spellings: [String: String] = [:]

  public init(_ habits: [ShoppingHabits]) {
    for record in habits.sorted(by: { $0.modifiedAt < $1.modifiedAt }) {
      for (listID, positions) in record.sectionOrder {
        var merged = sectionOrder[listID] ?? [:]
        for (section, position) in positions {
          if let known = merged[section] {
            let trips = known.trips + position.trips
            let average = (known.average * Double(known.trips) + position.average * Double(position.trips)) / Double(trips)
            merged[section] = ShoppingHabits.SectionPosition(average: average, trips: trips)
          } else {
            merged[section] = position
          }
        }
        sectionOrder[listID] = merged
      }
      for (name, choice) in record.sectionChoices where (sectionChoices[name]?.date ?? .distantPast) <= choice.date {
        sectionChoices[name] = choice
      }
      for (name, days) in record.purchases {
        purchases[name] = Array(Set((purchases[name] ?? []) + days)).sorted()
      }
      spellings.merge(record.spellings) { _, newer in newer }
    }
  }

  public func section(for item: ListItem) -> StoreSection {
    if let raw = item.section, let section = StoreSection(rawValue: raw) { return section }
    return section(forTitle: item.title)
  }

  public func section(forTitle title: String) -> StoreSection {
    if let choice = sectionChoices[ListRules.normalizedName(title)] { return choice.section }
    return ShoppingClassifier.guess(title)
  }

  /// Sections in walking order for this list: the default order, bent by what was learned.
  public func orderedSections(listID: UUID) -> [StoreSection] {
    let learned = sectionOrder[listID.uuidString] ?? [:]
    func score(_ section: StoreSection) -> Double {
      guard let known = learned[section.rawValue] else { return section.defaultPosition }
      // The default counts as one trip, so a single odd trip moves a section only halfway.
      let trips = Double(known.trips)
      return (section.defaultPosition + known.average * trips) / (1 + trips)
    }
    return StoreSection.allCases.sorted {
      let (left, right) = (score($0), score($1))
      if left != right { return left < right }
      return $0.defaultPosition < $1.defaultPosition
    }
  }

  public struct SectionGroup: Equatable, Sendable {
    public var section: StoreSection
    public var items: [ListItem]
  }

  /// Open items grouped by section, sections in walking order.
  public func grouped(_ items: [ListItem], listID: UUID) -> [SectionGroup] {
    let bySection = Dictionary(grouping: items) { section(for: $0) }
    return orderedSections(listID: listID).compactMap { section in
      guard let items = bySection[section], !items.isEmpty else { return nil }
      return SectionGroup(section: section, items: items.sorted { $0.createdAt < $1.createdAt })
    }
  }

  public struct Suggestion: Equatable, Sendable {
    public var name: String
    public var title: String
    /// Typical days between purchases.
    public var intervalDays: Int
    public var daysSinceLast: Int
  }

  /*
   * "Taas aika ostaa?": items bought at least three times whose
   * usual interval has (nearly) passed and that are not on the
   * list now. Most overdue first.
   */
  public func dueSuggestions(today: Day, excluding titles: [String], limit: Int = 8) -> [Suggestion] {
    let onList = Set(titles.map(ListRules.normalizedName))
    var result: [(Suggestion, Double)] = []
    for (name, days) in purchases where days.count >= 3 && !onList.contains(name) {
      guard let first = days.first, let last = days.last else { continue }
      let interval = Double(first.days(until: last)) / Double(days.count - 1)
      guard interval >= 1, interval <= 60 else { continue }
      let since = last.days(until: today)
      let ratio = Double(since) / interval
      // Long overdue means the habit changed or it is bought elsewhere.
      guard ratio >= 0.85, ratio <= 2.5 else { continue }
      let suggestion = Suggestion(
        name: name,
        title: spellings[name] ?? name,
        intervalDays: Int(interval.rounded()),
        daysSinceLast: since
      )
      result.append((suggestion, ratio))
    }
    return result.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }.prefix(limit).map(\.0)
  }

  /// Earlier purchases that start with what is being typed, most often bought first.
  public func completions(for text: String, excluding titles: [String], limit: Int = 5) -> [String] {
    let typed = ListRules.normalizedName(text)
    guard typed.count >= 2 else { return [] }
    let onList = Set(titles.map(ListRules.normalizedName))
    return purchases
      .filter { $0.key.hasPrefix(typed) && $0.key != typed && !onList.contains($0.key) }
      .sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
      .prefix(limit)
      .map { spellings[$0.key] ?? $0.key }
  }
}

public extension FamilyState {
  var shoppingKnowledge: ShoppingKnowledge { ShoppingKnowledge(shoppingHabits) }

  /*
   * "Kauppareissu tehty": learns from the trip into this member's
   * habits and clears what was bought. Only this person's own ticks
   * teach the store order: two people shopping at once walk
   * different routes.
   */
  mutating func finishShoppingTrip(listID: UUID, by memberID: UUID, today: Day = .today(), now: Date = Date()) {
    let bought = items(in: listID).filter(\.isChecked)
    guard !bought.isEmpty else { return }
    let knowledge = shoppingKnowledge
    var habits = shoppingHabits.first { $0.id == memberID } ?? ShoppingHabits(memberID: memberID)
    habits.learnTrip(
      listID: listID,
      myTicks: bought.filter { $0.checkedByID == memberID },
      bought: bought,
      sectionOf: { knowledge.section(for: $0) },
      day: today
    )
    save(habits, now: now)
    removeChecked(in: listID)
  }

  /// Moves an item to another section and remembers the choice for next time.
  mutating func move(itemID: UUID, to section: StoreSection, by memberID: UUID, now: Date = Date()) {
    guard var item = listItems.first(where: { $0.id == itemID }) else { return }
    item.section = section.rawValue
    save(item, now: now)
    var habits = shoppingHabits.first { $0.id == memberID } ?? ShoppingHabits(memberID: memberID)
    habits.remember(section: section, for: item.title, now: now)
    save(habits, now: now)
  }

  /*
   * Ticked shopping items left over from a trip nobody finished:
   * after six hours this member's own ticks count as a finished
   * trip. Run on app launch.
   */
  mutating func finishStaleShoppingTrips(by memberID: UUID, today: Day = .today(), now: Date = Date()) {
    for list in lists(of: .shopping) {
      let mine = items(in: list.id).filter { $0.isChecked && $0.checkedByID == memberID }
      guard let latest = mine.compactMap(\.checkedAt).max(), now.timeIntervalSince(latest) > 6 * 3600 else { continue }
      // Other people's ticks are left for their own phones to learn from.
      let knowledge = shoppingKnowledge
      var habits = shoppingHabits.first { $0.id == memberID } ?? ShoppingHabits(memberID: memberID)
      habits.learnTrip(listID: list.id, myTicks: mine, bought: mine, sectionOf: { knowledge.section(for: $0) }, day: Day(date: latest))
      save(habits, now: now)
      for item in mine { delete(ListItem.self, id: item.id) }
    }
  }
}
