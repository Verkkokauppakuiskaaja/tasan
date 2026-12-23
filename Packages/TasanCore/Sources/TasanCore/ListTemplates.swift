import Foundation

/// A ready-made list to start from. Texts are Finnish and shown translated until edited.
public struct ListTemplate: Equatable, Identifiable, Sendable {
  public struct Entry: Equatable, Sendable {
    public var title: String
    /// One item for each person going ("Uimalasit: Liisa", "Uimalasit: Eetu").
    public var perPerson: Bool

    public init(_ title: String, perPerson: Bool = false) {
      self.title = title
      self.perPerson = perPerson
    }
  }

  public var key: String
  public var kind: ListKind
  public var title: String
  public var symbolName: String
  public var items: [Entry]
  public var fields: [String]
  public var keywords: [String]

  public var id: String { key }
  public var displayTitle: String { CoreText.text(title) }

  public init(
    key: String,
    kind: ListKind,
    title: String,
    symbolName: String,
    items: [Entry] = [],
    fields: [String] = [],
    keywords: [String] = []
  ) {
    self.key = key
    self.kind = kind
    self.title = title
    self.symbolName = symbolName
    self.items = items
    self.fields = fields
    self.keywords = keywords
  }
}

public enum ListTemplates {
  public static let shoppingKey = "shopping"

  public static let defaultInfoFields = ["Nimi", "Puhelin", "Sähköposti", "Osoite", "Lisätietoja"]

  public static let gear: [ListTemplate] = [
    ListTemplate(
      key: "gear.football", kind: .gear, title: "Jalkapallotreenit", symbolName: "soccerball",
      items: ["Nappikset", "Säärisuojat", "Pelisukat", "Treenipaita ja shortsit", "Juomapullo", "Pallo", "Pyyhe ja suihkutavarat"].map { .init($0) },
      keywords: ["jalkapallo", "futis", "fudis", "football"]
    ),
    ListTemplate(
      key: "gear.floorball", kind: .gear, title: "Salibandytreenit", symbolName: "figure.hockey",
      items: ["Maila", "Sisäpelikengät", "Suojalasit", "Treenivaatteet", "Juomapullo", "Pyyhe ja suihkutavarat"].map { .init($0) },
      keywords: ["salibandy", "sähly", "floorball"]
    ),
    ListTemplate(
      key: "gear.icehockey", kind: .gear, title: "Jääkiekko- tai luistelutreenit", symbolName: "figure.skating",
      items: ["Luistimet", "Kypärä", "Suojat", "Maila", "Alusasu", "Hanskat", "Juomapullo", "Teroitetut terät"].map { .init($0) },
      keywords: ["jääkiekko", "kiekko", "luistelu", "taitoluistelu", "hockey"]
    ),
    ListTemplate(
      key: "gear.swimming", kind: .gear, title: "Uimahalli", symbolName: "figure.pool.swim",
      items: ["Uimapuku", "Pyyhe", "Uimalasit", "Uimalakki", "Shampoo ja suihkusaippua", "Kolikko kaappiin", "Välipala"].map { .init($0) },
      keywords: ["uinti", "uima", "swim"]
    ),
    ListTemplate(
      key: "gear.gymnastics", kind: .gear, title: "Tanssi- tai voimistelutreenit", symbolName: "figure.dance",
      items: ["Treenivaatteet", "Tossut tai tanssikengät", "Hiuslenkki", "Juomapullo", "Välipala"].map { .init($0) },
      keywords: ["tanssi", "baletti", "voimistelu", "telinevoimistelu", "dance"]
    ),
    ListTemplate(
      key: "gear.ski", kind: .gear, title: "Hiihto ja laskettelu", symbolName: "figure.skiing.downhill",
      items: ["Sukset ja sauvat", "Monot", "Kypärä", "Laskettelulasit", "Kerrastot", "Lapaset ja varalapaset", "Kaulaliina tai tuubihuivi", "Hissikortti", "Kuuma juoma termarissa"].map { .init($0) },
      keywords: ["hiihto", "laskettelu", "lasketteluun", "ski"]
    ),
    ListTemplate(
      key: "gear.sleepover", kind: .gear, title: "Yökylä", symbolName: "moon.stars.fill",
      items: ["Pyjama", "Hammasharja ja -tahna", "Vaihtovaatteet", "Unilelu", "Makuupussi", "Lääkkeet", "Puhelimen laturi"].map { .init($0) },
      keywords: ["yökylä", "yökyläily", "sleepover"]
    ),
    ListTemplate(
      key: "trip.cottage", kind: .gear, title: "Mökkiviikonloppu", symbolName: "house.lodge.fill",
      items: [
        .init("Vaihtovaatteet", perPerson: true), .init("Sadevaatteet ja kumisaappaat", perPerson: true),
        .init("Pyyhe ja saunatavarat", perPerson: true), .init("Hammasharja", perPerson: true),
        .init("Ruoat ja juomat"), .init("Hyttysmyrkky"), .init("Laturit"), .init("Pelit ja kirjat"),
        .init("Liinavaatteet"), .init("Roskapussit"),
      ],
      keywords: ["mökki", "mökille", "cottage"]
    ),
    ListTemplate(
      key: "trip.beach", kind: .gear, title: "Rantaloma", symbolName: "beach.umbrella.fill",
      items: [
        .init("Uimapuku", perPerson: true), .init("Aurinkolasit", perPerson: true), .init("Lippalakki tai hattu", perPerson: true),
        .init("Kesävaatteet", perPerson: true), .init("Sandaalit", perPerson: true), .init("Aurinkorasva"),
        .init("Rantapyyhkeet"), .init("Rantalelut"), .init("Ensiapulaukku"), .init("Passit ja matkaliput"),
        .init("Matkavakuutuskortti"), .init("Laturit ja adapteri"),
      ],
      keywords: ["rantaloma", "etelänloma", "lomamatka", "beach"]
    ),
    ListTemplate(
      key: "trip.winter", kind: .gear, title: "Talviloma tai hiihtomatka", symbolName: "snowflake",
      items: [
        .init("Toppahaalari tai -takki ja -housut", perPerson: true), .init("Kerrastot", perPerson: true),
        .init("Pipo", perPerson: true), .init("Lapaset ja varalapaset", perPerson: true), .init("Villasukat", perPerson: true),
        .init("Talvikengät", perPerson: true), .init("Hammasharja", perPerson: true), .init("Sukset ja sauvat"),
        .init("Pulkka"), .init("Aurinkorasva ja huulirasva"), .init("Laturit"), .init("Ruoat matkalle"),
      ],
      keywords: ["hiihtoloma", "talviloma", "lappi", "lapin"]
    ),
    ListTemplate(
      key: "trip.flight", kind: .gear, title: "Lentomatka", symbolName: "airplane",
      items: [
        .init("Passi tai henkilökortti", perPerson: true), .init("Vaihtovaatteet", perPerson: true),
        .init("Hammasharja", perPerson: true), .init("Matkaliput ja tarkastuskortit"), .init("Matkavakuutuskortti"),
        .init("Lääkkeet"), .init("Laturit ja adapteri"), .init("Kuulokkeet"), .init("Tekemistä matkalle"),
        .init("Nesteet minigrip-pussissa"),
      ],
      keywords: ["lento", "flight"]
    ),
    ListTemplate(
      key: "trip.camp", kind: .gear, title: "Leiri tai leirikoulu", symbolName: "tent.fill",
      items: [
        "Makuupussi", "Tyyny ja lakana", "Lämmin kerrasto", "Sadevaatteet", "Kumisaappaat", "Vaihtovaatteet",
        "Pyyhe", "Hammasharja ja -tahna", "Taskulamppu", "Juomapullo", "Lääkkeet ja ohjeet", "Nimikoi vaatteet",
      ].map { .init($0) },
      keywords: ["leiri", "leirikoulu", "camp"]
    ),
  ]

  public static let checklists: [ListTemplate] = [
    ListTemplate(
      key: "list.gifts", kind: .checklist, title: "Lahjaideat", symbolName: "gift.fill"
    ),
    ListTemplate(
      key: "list.summer", kind: .checklist, title: "Kesän tekemiset", symbolName: "sun.max.fill"
    ),
    ListTemplate(
      key: "list.home", kind: .checklist, title: "Korjattavaa kotona", symbolName: "hammer.fill"
    ),
  ]

  public static let infoCards: [ListTemplate] = [
    ListTemplate(
      key: "info.health", kind: .infoCard, title: "Neuvola ja lääkäri", symbolName: "cross.case.fill",
      fields: ["Terveydenhoitaja", "Puhelin", "Ajanvaraus", "Osoite", "Asiakasnumero"]
    ),
    ListTemplate(
      key: "info.dentist", kind: .infoCard, title: "Hammaslääkäri", symbolName: "mouth.fill",
      fields: ["Hammaslääkäri", "Puhelin", "Ajanvaraus", "Osoite", "Seuraava tarkastus"]
    ),
    ListTemplate(
      key: "info.school", kind: .infoCard, title: "Koulu ja päiväkoti", symbolName: "backpack.fill",
      fields: ["Opettaja tai hoitaja", "Puhelin", "Sähköposti", "Luokka tai ryhmä", "Iltapäiväkerho", "Poissaoloilmoitus"]
    ),
    ListTemplate(
      key: "info.hobby", kind: .infoCard, title: "Harrastus", symbolName: "figure.soccer",
      fields: ["Valmentaja tai ohjaaja", "Puhelin", "Treenipaikka", "Treeniajat", "Kausimaksu", "Seuran sivut"]
    ),
    ListTemplate(
      key: "info.allergies", kind: .infoCard, title: "Allergiat ja lääkkeet", symbolName: "pills.fill",
      fields: ["Allergiat", "Ruokavalio", "Lääkkeet", "Annostus", "Toimi näin, jos oireita"]
    ),
    ListTemplate(
      key: "info.sitter", kind: .infoCard, title: "Hoitajalle", symbolName: "figure.and.child.holdinghands",
      fields: ["Nukkumaanmeno", "Ruoka", "Hätänumero", "Naapuri", "Isovanhemmat", "Lisätietoja"]
    ),
    ListTemplate(
      key: "info.wifi", kind: .infoCard, title: "Wifi", symbolName: "wifi",
      fields: ["Verkko", "Salasana"]
    ),
  ]

  public static func templates(for kind: ListKind) -> [ListTemplate] {
    switch kind {
    case .gear: return gear
    case .checklist: return checklists
    case .infoCard: return infoCards
    case .shopping, .note: return []
    }
  }

  public static let byKey: [String: ListTemplate] = Dictionary(
    uniqueKeysWithValues: (gear + checklists + infoCards).map { ($0.key, $0) }
  )
}

public extension FamilyList {
  /// A template's name is shown in the current language until someone renames the list.
  var displayTitle: String {
    if kind == .shopping, templateKey == ListTemplates.shoppingKey, title == ListKind.shopping.finnishTitle {
      return ListKind.shopping.title
    }
    guard let key = templateKey, let template = ListTemplates.byKey[key], template.title == title else { return title }
    return template.displayTitle
  }

  var symbolName: String {
    templateKey.flatMap { ListTemplates.byKey[$0]?.symbolName } ?? kind.symbolName
  }
}
