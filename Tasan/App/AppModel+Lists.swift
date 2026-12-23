import Foundation
import TasanCore

/*
 * Shared lists, notes, info cards, gear lists and the shopping
 * list. The rules live in TasanCore (Lists.swift, Shopping.swift);
 * these go through `commit` like every other change.
 */
extension AppModel {
  var shoppingKnowledge: ShoppingKnowledge { state.shoppingKnowledge }

  /// The family's shopping list, made on first use.
  func shoppingListID() -> UUID? {
    if let existing = state.lists(of: .shopping).first { return existing.id }
    var id: UUID?
    commit { id = $0.ensureShoppingList(createdBy: meID).id }
    return id
  }

  @discardableResult
  func createList(kind: ListKind, title: String, subjectMemberID: UUID?, template: ListTemplate?, members: [Member]) -> UUID? {
    var id: UUID?
    commit { state in
      id = try state.createList(
        kind: kind,
        title: title,
        subjectMemberID: subjectMemberID,
        template: template,
        members: members,
        createdBy: meID
      ).id
    }
    return id
  }

  func save(_ list: FamilyList) {
    guard state.list(list.id) != list else { return }
    commit { $0.save(list) }
  }

  func deleteList(_ listID: UUID) {
    commit { $0.deleteList(listID) }
  }

  func addItems(_ text: String, to listID: UUID, forMemberID: UUID? = nil) {
    guard !ListRules.splitItems(text).isEmpty else { return }
    commit { $0.addItems(text, to: listID, forMemberID: forMemberID, addedBy: meID) }
  }

  func save(_ item: ListItem) {
    guard state.listItems.first(where: { $0.id == item.id }) != item else { return }
    commit { $0.save(item) }
  }

  func deleteItem(_ itemID: UUID) {
    commit { $0.delete(ListItem.self, id: itemID) }
  }

  func toggle(_ item: ListItem) {
    commit { $0.setChecked(item.id, !item.isChecked, by: meID) }
  }

  func resetChecks(in listID: UUID) {
    commit { $0.resetChecks(in: listID) }
  }

  func removeChecked(in listID: UUID) {
    commit { $0.removeChecked(in: listID) }
  }

  func move(_ item: ListItem, to section: StoreSection) {
    guard let meID else { return }
    commit { $0.move(itemID: item.id, to: section, by: meID) }
  }

  func finishShoppingTrip(_ listID: UUID) {
    guard let meID else { return }
    commit { $0.finishShoppingTrip(listID: listID, by: meID) }
  }

  /// Ticks left from a trip that was never marked done teach the store order after six hours.
  func finishStaleShoppingTrips() {
    guard let meID, hasFamily else { return }
    let now = Date()
    let hasStale = state.listItems.contains { item in
      item.isChecked && item.checkedByID == meID && now.timeIntervalSince(item.checkedAt ?? now) > 6 * 3600
        && state.list(item.listID)?.kind == .shopping
    }
    guard hasStale else { return }
    commit { $0.finishStaleShoppingTrips(by: meID, now: now) }
  }

  /// Opens the Lists tab on the shopping list.
  func openShoppingList() {
    selectedTab = .lists
    openedListID = shoppingListID()
  }
}
