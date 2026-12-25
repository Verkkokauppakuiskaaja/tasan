import Foundation
import TasanCore

/*
 * The children's own view and what the parents manage for it:
 * chores, lists shared with a child and the child's homework. The
 * rules live in TasanCore (Children.swift); these go through
 * `commit` like every other change.
 */
extension AppModel {
  /// This phone belongs to a child, who sees the children's view.
  var isChild: Bool {
    guard let role = me?.role else { return false }
    return role == .child || role == .teen
  }

  /// Today's chores, homework and lists on the child's own phone.
  var childAgenda: ChildAgenda {
    guard let meID, isChild else { return ChildAgenda(chores: [], homework: [], lists: []) }
    return ChildAgenda.make(state: state, childID: meID, today: .today())
  }

  // MARK: Chores

  @discardableResult
  func saveChore(_ chore: Chore) -> Bool {
    var chore = chore
    if chore.createdByID == nil { chore.createdByID = meID }
    return commit { try $0.saveChore(chore) }
  }

  func deleteChore(_ choreID: UUID) {
    commit { $0.deleteChore(choreID) }
  }

  func setChorePaused(_ choreID: UUID, _ paused: Bool) {
    guard var chore = state.chore(choreID), chore.paused != paused else { return }
    chore.paused = paused
    commit { $0.save(chore) }
  }

  func toggle(_ occurrence: ChoreOccurrence) {
    commit { $0.setChoreDone(occurrence.chore.id, by: occurrence.memberID, on: occurrence.day, !occurrence.isDone) }
  }

  // MARK: Homework and lists

  func setHomeworkDone(_ homeworkID: UUID, _ done: Bool) {
    commit { $0.setHomeworkDone(homeworkID, done, by: meID) }
  }

  func setListSharing(_ listID: UUID, with childIDs: [UUID]) {
    guard Set(state.list(listID)?.sharedWithIDs ?? []) != Set(childIDs) else { return }
    commit { $0.setListSharing(listID, with: childIDs) }
  }
}
