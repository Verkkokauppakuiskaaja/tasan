import Foundation

/*
 * Shared lists: everyday checklists, the shopping list, gear lists
 * for practices and trips, notes and info cards.
 *
 * A list and each of its items are separate records, so two
 * phones adding items at the same moment never overwrite each
 * other: only edits to the very same item race, and the later one
 * wins as everywhere else.
 */

public enum ListKind: String, Codable, CaseIterable, Sendable {
  /// A shared to-do or packing list that anyone can tick.
  case checklist
  /// Grouped by store section in the order this family walks the store.
  case shopping
  /// Gear for a practice or a trip. Ticks are reset before the next packing.
  case gear
  /// Free text.
  case note
  /// Labelled facts: the nurse's number, the coach, the wifi password.
  case infoCard

  public var finnishTitle: String {
    switch self {
    case .checklist: return "Lista"
    case .shopping: return "Ostoslista"
    case .gear: return "Varustelista"
    case .note: return "Muistiinpano"
    case .infoCard: return "Tietokortti"
    }
  }

  public var title: String { CoreText.text(finnishTitle) }

  public var symbolName: String {
    switch self {
    case .checklist: return "checklist"
    case .shopping: return "cart.fill"
    case .gear: return "bag.fill"
    case .note: return "note.text"
    case .infoCard: return "person.text.rectangle.fill"
    }
  }

  public var hasItems: Bool {
    switch self {
    case .checklist, .shopping, .gear: return true
    case .note, .infoCard: return false
    }
  }
}

/// One labelled line on an info card.
public struct InfoField: Codable, Equatable, Identifiable, Sendable {
  public var id: UUID
  public var label: String
  public var value: String

  public init(id: UUID = UUID(), label: String, value: String = "") {
    self.id = id
    self.label = label
    self.value = value
  }

  /// Built-in labels are stored in Finnish and shown in the current language.
  public var displayLabel: String { CoreText.text(label) }

  /// A value that looks like a phone number, for a call button.
  public var phoneNumber: String? {
    let allowed = CharacterSet(charactersIn: "+0123456789 -()")
    let trimmed = value.trimmingCharacters(in: .whitespaces)
    guard trimmed.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
    let digits = trimmed.filter(\.isNumber)
    guard digits.count >= 6, digits.count <= 15 else { return nil }
    return trimmed.filter { $0.isNumber || $0 == "+" }
  }
}

public struct FamilyList: FamilyRecord {
  public static let recordType = "FamilyList"

  public var id: UUID
  public var kind: ListKind
  public var title: String
  /// The child or member the list is about, e.g. "Liisan futisvarusteet".
  public var subjectMemberID: UUID?
  /// Note text.
  public var body: String
  /// Info card lines.
  public var fields: [InfoField]
  /// Gear lists: words that link the list to tasks whose title contains one of them.
  public var keywords: [String]
  /// The built-in template the list came from, so its texts can be shown translated.
  public var templateKey: String?
  public var pinned: Bool
  /// The children who see the list in their own view, e.g. a trip packing list. nil = adults only.
  public var sharedWithIDs: [UUID]?
  public var createdByID: UUID?
  public var createdAt: Date
  public var modifiedAt: Date

  public init(
    id: UUID = UUID(),
    kind: ListKind,
    title: String,
    subjectMemberID: UUID? = nil,
    body: String = "",
    fields: [InfoField] = [],
    keywords: [String] = [],
    templateKey: String? = nil,
    pinned: Bool = false,
    sharedWithIDs: [UUID]? = nil,
    createdByID: UUID? = nil,
    createdAt: Date = Date(),
    modifiedAt: Date = Date()
  ) {
    self.id = id
    self.kind = kind
    self.title = title
    self.subjectMemberID = subjectMemberID
    self.body = body
    self.fields = fields
    self.keywords = keywords
    self.templateKey = templateKey
    self.pinned = pinned
    self.sharedWithIDs = sharedWithIDs
    self.createdByID = createdByID
    self.createdAt = createdAt
    self.modifiedAt = modifiedAt
  }
}

public struct ListItem: FamilyRecord {
  public static let recordType = "ListItem"

  public var id: UUID
  public var listID: UUID
  public var title: String
  public var quantity: String?
  public var note: String?
  /// Shopping: the store section, a `StoreSection` raw value. nil = guessed from the title.
  public var section: String?
  /// Gear: whose item it is ("Liisa: uimalasit"). nil = shared.
  public var forMemberID: UUID?
  /// The title is a built-in text the user has not edited, so it is shown translated.
  public var isBuiltInText: Bool
  public var isChecked: Bool
  public var checkedAt: Date?
  public var checkedByID: UUID?
  public var addedByID: UUID?
  public var createdAt: Date
  public var modifiedAt: Date

  public init(
    id: UUID = UUID(),
    listID: UUID,
    title: String,
    quantity: String? = nil,
    note: String? = nil,
    section: String? = nil,
    forMemberID: UUID? = nil,
    isBuiltInText: Bool = false,
    isChecked: Bool = false,
    checkedAt: Date? = nil,
    checkedByID: UUID? = nil,
    addedByID: UUID? = nil,
    createdAt: Date = Date(),
    modifiedAt: Date = Date()
  ) {
    self.id = id
    self.listID = listID
    self.title = title
    self.quantity = quantity
    self.note = note
    self.section = section
    self.forMemberID = forMemberID
    self.isBuiltInText = isBuiltInText
    self.isChecked = isChecked
    self.checkedAt = checkedAt
    self.checkedByID = checkedByID
    self.addedByID = addedByID
    self.createdAt = createdAt
    self.modifiedAt = modifiedAt
  }

  public var displayTitle: String { isBuiltInText ? CoreText.text(title) : title }
}

// MARK: - Lookup and rules

public enum ListError: LocalizedError, Equatable {
  case emptyTitle

  public var errorDescription: String? {
    switch self {
    case .emptyTitle: return CoreText.text("Anna nimi.")
    }
  }
}

public extension FamilyState {
  func list(_ id: UUID?) -> FamilyList? {
    guard let id else { return nil }
    return lists.first { $0.id == id }
  }

  /// Pinned first, then by kind and name.
  func lists(of kind: ListKind) -> [FamilyList] {
    lists.filter { $0.kind == kind }.sorted {
      if $0.pinned != $1.pinned { return $0.pinned }
      return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
    }
  }

  /// Items in the order they were added.
  func items(in listID: UUID) -> [ListItem] {
    listItems.filter { $0.listID == listID }.sorted { $0.createdAt < $1.createdAt }
  }

  func listProgress(_ listID: UUID) -> (checked: Int, total: Int) {
    let items = listItems.filter { $0.listID == listID }
    return (items.filter(\.isChecked).count, items.count)
  }

  /*
   * The family's shopping list, made on first use so there is
   * always one to add to. It shares the family's id, so two phones
   * making it at the same time make the same record, not two lists.
   */
  @discardableResult
  mutating func ensureShoppingList(createdBy: UUID?, now: Date = Date()) -> FamilyList {
    if let existing = lists(of: .shopping).first { return existing }
    let list = FamilyList(
      id: family?.id ?? UUID(),
      kind: .shopping,
      title: ListKind.shopping.finnishTitle,
      templateKey: ListTemplates.shoppingKey,
      pinned: true,
      createdByID: createdBy,
      createdAt: now
    )
    save(list, now: now)
    return list
  }

  @discardableResult
  mutating func createList(
    kind: ListKind,
    title: String,
    subjectMemberID: UUID? = nil,
    template: ListTemplate? = nil,
    members: [Member] = [],
    createdBy: UUID?,
    now: Date = Date()
  ) throws -> FamilyList {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { throw ListError.emptyTitle }
    var list = FamilyList(
      kind: kind,
      title: name,
      subjectMemberID: subjectMemberID,
      keywords: template?.keywords ?? [],
      templateKey: template?.key,
      createdByID: createdBy,
      createdAt: now
    )
    if kind == .infoCard {
      list.fields = (template?.fields ?? ListTemplates.defaultInfoFields).map { InfoField(label: $0) }
    }
    if kind == .gear, list.keywords.isEmpty {
      list.keywords = ListRules.defaultKeywords(for: name)
    }
    save(list, now: now)

    if let template {
      // Items get increasing creation times so they keep the template's order.
      var offset = 0.0
      for entry in template.items {
        let owners: [UUID?] = entry.perPerson && !members.isEmpty ? members.map(\.id) : [nil]
        for owner in owners {
          offset += 0.001
          save(
            ListItem(
              listID: list.id,
              title: entry.title,
              forMemberID: owner,
              isBuiltInText: true,
              addedByID: createdBy,
              createdAt: now.addingTimeInterval(offset)
            ),
            now: now
          )
        }
      }
    }
    return list
  }

  /// Adds one item per comma or line: "maito, leipä, banaanit".
  @discardableResult
  mutating func addItems(_ text: String, to listID: UUID, forMemberID: UUID? = nil, addedBy: UUID?, now: Date = Date()) -> [ListItem] {
    let titles = ListRules.splitItems(text)
    var added: [ListItem] = []
    let existing = items(in: listID).filter { !$0.isChecked }
    for (index, title) in titles.enumerated() {
      let key = ListRules.normalizedName(title)
      // Already on the list and not yet bought: don't add a twin.
      if list(listID)?.kind == .shopping, existing.contains(where: { ListRules.normalizedName($0.title) == key }) {
        continue
      }
      let item = ListItem(
        listID: listID,
        title: title,
        forMemberID: forMemberID,
        addedByID: addedBy,
        createdAt: now.addingTimeInterval(Double(index) * 0.001)
      )
      save(item, now: now)
      added.append(item)
    }
    return added
  }

  mutating func setChecked(_ itemID: UUID, _ checked: Bool, by memberID: UUID?, now: Date = Date()) {
    guard var item = listItems.first(where: { $0.id == itemID }), item.isChecked != checked else { return }
    item.isChecked = checked
    item.checkedAt = checked ? now : nil
    item.checkedByID = checked ? memberID : nil
    save(item, now: now)
  }

  /// Unticks everything, e.g. before packing the gear bag again.
  mutating func resetChecks(in listID: UUID, now: Date = Date()) {
    for item in items(in: listID) where item.isChecked {
      var item = item
      item.isChecked = false
      item.checkedAt = nil
      item.checkedByID = nil
      save(item, now: now)
    }
  }

  /// Removes ticked items, e.g. what was bought.
  mutating func removeChecked(in listID: UUID) {
    for item in items(in: listID) where item.isChecked {
      delete(ListItem.self, id: item.id)
    }
  }

  mutating func deleteList(_ listID: UUID) {
    for item in listItems where item.listID == listID {
      delete(ListItem.self, id: item.id)
    }
    delete(FamilyList.self, id: listID)
  }

  /// Gear lists that fit a task: same child (or no child) and a keyword in the task's title.
  func gearLists(for task: FamilyTask) -> [FamilyList] {
    let title = task.title.lowercased()
    let subject = task.subjectMemberID ?? area(task.areaID)?.subjectMemberID
    return lists(of: .gear).filter { list in
      if let listSubject = list.subjectMemberID, let subject, listSubject != subject { return false }
      return list.keywords.contains { keyword in
        let word = keyword.trimmingCharacters(in: .whitespaces).lowercased()
        return word.count >= 3 && title.contains(word)
      }
    }
  }
}

public enum ListRules {
  /// Splits quick-add text at commas, semicolons and new lines.
  public static func splitItems(_ text: String) -> [String] {
    text.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private static let units: Set<String> = [
    "kpl", "pkt", "pak", "paketti", "pussi", "prk", "purkki", "tlk", "rasia", "pullo", "plo",
    "l", "dl", "cl", "ml", "kg", "g", "gr", "x", "st", "pcs",
  ]

  /*
   * The name an item is learned by: lower case, without amounts.
   * "Kevytmaito 2 l", "2 kevytmaito" and "kevytmaito 2kpl" all
   * become "kevytmaito".
   */
  public static func normalizedName(_ title: String) -> String {
    let words = title.lowercased()
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
    let kept = words.filter { word in
      let letters = word.trimmingCharacters(in: CharacterSet.decimalDigits.union(CharacterSet(charactersIn: ".,x×")))
      if letters.isEmpty { return false }
      if units.contains(word) { return false }
      // "2kpl", "500g", "1,5l"
      if word.first?.isNumber == true, units.contains(letters) { return false }
      return true
    }
    let name = (kept.isEmpty ? words : kept).joined(separator: " ")
    return name.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
  }

  /// Words that link a new gear list to tasks, taken from its name.
  public static func defaultKeywords(for title: String) -> [String] {
    let stop: Set<String> = ["varusteet", "varustelista", "lista", "ja", "the", "och", "gear"]
    return title.lowercased()
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { $0.count >= 4 && !stop.contains($0) }
  }
}
