import Foundation
import TasanCore

/*
 * "Perheen muisti" and "Ennakoiva Tasan!". The rules live in
 * TasanCore (Memory.swift, Proactive.swift); these go through
 * `commit` like every other change. Follow-move suggestions are
 * made inside `commit` itself, so every way a task can move (the
 * editor, a calendar edit, a subscribed feed) is covered.
 */
extension AppModel {
  // MARK: Memory

  var keptMemory: [MemoryFact] { state.keptMemory() }
  var suggestedMemory: [MemoryFact] { state.suggestedMemory }

  func saveMemory(_ fact: MemoryFact) {
    var fact = fact
    fact.text = fact.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !fact.text.isEmpty else { return }
    if fact.createdByID == nil { fact.createdByID = meID }
    // Editing a learned fact makes it the family's own words.
    if let old = state.memoryFact(fact.id), old.origin == .learned, old.text != fact.text {
      fact.origin = .manual
      fact.routine = nil
      fact.learnedValue = nil
    }
    commit { $0.save(fact) }
  }

  func deleteMemory(_ fact: MemoryFact) {
    if fact.origin == .learned {
      // Kept as turned down, so the same thing is not learned again.
      var dismissed = fact
      dismissed.status = .dismissed
      commit { $0.save(dismissed) }
    } else {
      commit { $0.delete(MemoryFact.self, id: fact.id) }
    }
  }

  func keepMemory(_ fact: MemoryFact) {
    var kept = fact
    kept.status = .confirmed
    commit { $0.save(kept) }
  }

  func dismissMemory(_ fact: MemoryFact) {
    var dismissed = fact
    dismissed.status = .dismissed
    commit { $0.save(dismissed) }
  }

  /// "Sano se": facts the note asked Tasan! to remember.
  func rememberSpoken(_ facts: [ImportedFact]) {
    guard !facts.isEmpty else { return }
    commit { state in
      for fact in facts {
        let member = state.member(matchingName: fact.person)
        state.save(MemoryFact(kind: fact.kind, text: fact.text, memberIDs: member.map { [$0.id] } ?? [], origin: .voice, createdByID: meID))
      }
    }
  }

  /// Learns routines and diets from what the family has done, at most once a day.
  func learnMemoryIfNeeded() {
    guard hasFamily, !isChild else { return }
    let today = Day.today()
    guard DeviceSettings.lastLearningDay != today.description else { return }
    DeviceSettings.lastLearningDay = today.description
    var draft = state
    draft.learnMemory(subscribed: subscribedEvents, today: today)
    guard draft.memoryFacts != state.memoryFacts else { return }
    commit { _ = $0.learnMemory(subscribed: subscribedEvents, today: today) }
  }

  /// Kept facts about the task's child and the whole family, for the task view and "Pilko askeliin".
  func memory(for task: FamilyTask) -> [MemoryFact] {
    let about = [task.subjectMemberID].compactMap { $0 }
    return state.keptMemory(about: about.isEmpty ? nil : about)
      .filter { $0.kind != .routine || $0.memberIDs.contains { about.contains($0) } }
  }

  // MARK: Suggestions

  var mySuggestions: [Suggestion] {
    guard let meID else { return [] }
    return state.pendingSuggestions(for: meID, today: .today())
  }

  func accept(_ suggestion: Suggestion) {
    commit { _ = try $0.acceptSuggestion(suggestion.id, actorID: meID, today: .today()) }
  }

  func dismiss(_ suggestion: Suggestion) {
    commit { $0.dismissSuggestion(suggestion.id, actorID: meID) }
  }

  /*
   * Asks the service for preparation ideas for this adult's coming
   * events, at most every six hours and only once per event and
   * day. Quietly does nothing when it is off or offline.
   */
  func refreshPrepSuggestions(force: Bool = false) async {
    guard hasFamily, !isChild, let meID, DeviceSettings.proactiveConsent == true, ProactiveService.isAvailable, !isAskingPrep else { return }
    if !force, let last = DeviceSettings.lastPrepCheck, Date().timeIntervalSince(last) < 6 * 3600 { return }
    let today = Day.today()
    let candidates = ProactiveRules.prepareCandidates(in: state, memberID: meID, today: today, asked: DeviceSettings.askedPrepKeys)
    DeviceSettings.lastPrepCheck = Date()
    guard !candidates.isEmpty else { return }

    isAskingPrep = true
    defer { isAskingPrep = false }
    do {
      let ideas = try await prepService.ideas(for: candidates, state: state, today: today)
      DeviceSettings.askedPrepKeys.formUnion(candidates.map(ProactiveRules.askedKey))
      let byTask = Dictionary(grouping: ideas, by: \.taskID)
      guard !byTask.isEmpty else { return }
      commit { state in
        for (taskID, ideas) in byTask {
          state.addPrepareSuggestions(ideas.map { (title: $0.title, detail: $0.detail, daysBefore: $0.daysBefore, reason: $0.reason) }, for: taskID)
        }
      }
    } catch {
      // Tried again at the next check; the events were not marked as asked.
    }
  }

  func setProactive(_ enabled: Bool) {
    DeviceSettings.proactiveConsent = enabled
    if enabled { Task { await refreshPrepSuggestions(force: true) } }
  }
}
