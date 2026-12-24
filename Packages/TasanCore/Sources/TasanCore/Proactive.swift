import Foundation

/*
 * "Ennakoiva Tasan!": suggestions the family did not ask for.
 *
 * - prepare: something to do before a coming event ("Osta
 *   uimapuku ennen rantalomaa"). Written by Claude through the
 *   Worker's /suggest-prep from the event, the child's sizes and
 *   the family's memory; accepting makes it a preparation task
 *   under the event.
 * - followMove: when an event moves, the tasks that go with it
 *   ("Hae Eetu musiikkitunnilta") or its own preparation day are
 *   offered to move by the same amount ("Musiikkitunti siirtyi,
 *   siirretäänkö myös nouto?"). Worked out on the phone, no AI.
 *
 * Suggestions sync, so a suggestion turned down on one phone is
 * gone from the other too. Their ids are derived from what they
 * suggest, so both phones noticing the same move make one record.
 */

public enum SuggestionKind: String, Codable, Sendable {
  case prepare
  case followMove
}

public enum SuggestionStatus: String, Codable, Sendable {
  case pending
  case accepted
  case dismissed
}

public struct Suggestion: FamilyRecord {
  public static let recordType = "Suggestion"

  public var id: UUID
  public var kind: SuggestionKind
  public var status: SuggestionStatus
  /// The event to prepare for, or the task that moved.
  public var taskID: UUID
  /// Who sees it; empty = every adult.
  public var memberIDs: [UUID]

  // prepare
  public var title: String?
  public var detail: String?
  /// When to do it, days before the event.
  public var daysBefore: Int?
  /// Why Tasan! thinks so, in a few words.
  public var reason: String?

  // followMove
  /// The task to move along; the same as `taskID` when it is the task's own preparation day.
  public var relatedTaskID: UUID?
  public var fromDay: Day?
  public var fromMinutes: Int?
  public var toDay: Day?
  public var toMinutes: Int?
  /// Where the related task was when the move was noticed; the suggestion lapses once it is moved some other way.
  public var relatedDay: Day?
  public var relatedMinutes: Int?

  public var createdAt: Date
  public var resolvedByID: UUID?
  public var modifiedAt: Date

  public init(
    id: UUID = UUID(),
    kind: SuggestionKind,
    status: SuggestionStatus = .pending,
    taskID: UUID,
    memberIDs: [UUID] = [],
    title: String? = nil,
    detail: String? = nil,
    daysBefore: Int? = nil,
    reason: String? = nil,
    relatedTaskID: UUID? = nil,
    fromDay: Day? = nil,
    fromMinutes: Int? = nil,
    toDay: Day? = nil,
    toMinutes: Int? = nil,
    relatedDay: Day? = nil,
    relatedMinutes: Int? = nil,
    createdAt: Date = Date(),
    resolvedByID: UUID? = nil,
    modifiedAt: Date = Date()
  ) {
    self.id = id
    self.kind = kind
    self.status = status
    self.taskID = taskID
    self.memberIDs = memberIDs
    self.title = title
    self.detail = detail
    self.daysBefore = daysBefore
    self.reason = reason
    self.relatedTaskID = relatedTaskID
    self.fromDay = fromDay
    self.fromMinutes = fromMinutes
    self.toDay = toDay
    self.toMinutes = toMinutes
    self.relatedDay = relatedDay
    self.relatedMinutes = relatedMinutes
    self.createdAt = createdAt
    self.resolvedByID = resolvedByID
    self.modifiedAt = modifiedAt
  }

  /// Moving the task's own preparation day rather than another task.
  public var movesPreparation: Bool { kind == .followMove && relatedTaskID == taskID }

  public var dayShift: Int {
    guard let fromDay, let toDay else { return 0 }
    return fromDay.days(until: toDay)
  }

  public var minuteShift: Int {
    guard let fromMinutes, let toMinutes else { return 0 }
    return toMinutes - fromMinutes
  }

  /// Where the related task ends up if the suggestion is accepted.
  public var relatedTarget: (day: Day, minutes: Int?)? {
    guard let relatedDay else { return nil }
    guard !movesPreparation, let minutes = relatedMinutes else { return (relatedDay.adding(days: dayShift), relatedMinutes) }
    var total = minutes + minuteShift
    var day = relatedDay.adding(days: dayShift)
    while total < 0 { total += 1440; day = day.adding(days: -1) }
    while total >= 1440 { total -= 1440; day = day.adding(days: 1) }
    return (day, total)
  }

  public static func prepareID(taskID: UUID, title: String) -> UUID {
    UUID(deterministic: "suggestion|prepare|\(taskID)|\(MemoryLearner.normalizedTitle(title))")
  }
}

public enum SuggestionError: Error, Equatable {
  case notFound
  case noLongerValid
}

public enum ProactiveRules {
  /// Tasks around an event this close to it are taken to go with it.
  public static let windowMinutes = 120
  /// A task this close to the event goes with it even without a fetching word.
  public static let closeGapMinutes = 30
  /// Events this far ahead are looked at for preparation.
  public static let prepareFromDays = 2
  public static let prepareUntilDays = 60
  /// At most this many events go to the service at a time.
  public static let prepareBatch = 6

  /// Words that say a task takes someone to or from somewhere.
  public static let transportWords = [
    "nouto", "nouda", "hae", "haku", "hakee", "hakeminen", "vie", "vienti", "viedä", "kyyti", "kyydit", "kuljetus", "saatto", "saata",
    "hämta", "hämtning", "skjuts", "lämna", "lämning",
    "pick", "pickup", "drop", "ride", "lift",
  ]

  public static func isTransport(_ title: String) -> Bool {
    let words = Set(MemoryLearner.normalizedTitle(title).split(separator: " ").map(String.init))
    return transportWords.contains { word in
      words.contains(word) || words.contains { $0.hasPrefix(word) && word.count >= 4 }
    }
  }

  /*
   * What moved between `before` and `after`, and what to offer to
   * move with it. A task moved in the same change is left alone,
   * so accepting one suggestion never offers to move the first
   * task back.
   */
  public static func moveSuggestions(before: FamilyState, after: FamilyState, actorID: UUID?, now: Date = Date()) -> [Suggestion] {
    let old = Dictionary(before.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let moved = after.tasks.filter { task in
      guard task.status == .open, let previous = old[task.id], let oldDay = previous.eventDay, let newDay = task.eventDay else { return false }
      return oldDay != newDay || (previous.eventMinutes != nil && task.eventMinutes != nil && previous.eventMinutes != task.eventMinutes)
    }
    guard !moved.isEmpty else { return [] }
    let movedIDs = Set(moved.map(\.id))
    // A task moved by accepting a suggestion followed another task; it does not lead a move of its own.
    let wasPending = Set(before.suggestions.filter { $0.status == .pending }.map(\.id))
    let followers = Set(after.suggestions.filter { $0.status == .accepted && wasPending.contains($0.id) }.compactMap(\.relatedTaskID))
    var result: [Suggestion] = []

    for task in moved where !followers.contains(task.id) {
      let previous = old[task.id]!
      let fromDay = previous.eventDay!
      let toDay = task.eventDay!
      let fromMinutes = previous.eventMinutes
      let toMinutes = previous.eventMinutes == nil ? nil : task.eventMinutes

      func suggestion(for related: FamilyTask, preparation: Bool) -> Suggestion {
        let relatedDay = preparation ? related.prepDay : related.eventDay
        let target = preparation ? "prep" : "\(related.id)"
        return Suggestion(
          id: UUID(deterministic: "suggestion|move|\(task.id)|\(target)|\(relatedDay?.description ?? "-")|\(toDay)|\(toMinutes ?? -1)"),
          kind: .followMove,
          taskID: task.id,
          memberIDs: unique([related.responsibleID, task.responsibleID, actorID]),
          relatedTaskID: related.id,
          fromDay: fromDay,
          fromMinutes: fromMinutes,
          toDay: toDay,
          toMinutes: toMinutes,
          relatedDay: relatedDay,
          relatedMinutes: preparation ? nil : related.eventMinutes,
          createdAt: now,
          modifiedAt: now
        )
      }

      // The task's own preparation day stayed behind while the event moved by whole days.
      let dayShift = fromDay.days(until: toDay)
      if dayShift != 0, let prep = task.prepDay, prep == previous.prepDay, prep != fromDay {
        result.append(suggestion(for: task, preparation: true))
      }

      let start = fromMinutes ?? 0
      let end = start + (previous.eventDurationMinutes ?? 60)
      for other in after.tasks where other.status == .open && other.id != task.id && !movedIDs.contains(other.id) {
        guard let day = other.eventDay else { continue }
        if other.parentTaskID == task.id {
          // A help or preparation task under the event moves only when it was on the event's own day.
          if day == fromDay { result.append(suggestion(for: other, preparation: false)) }
          continue
        }
        guard day == fromDay, other.parentTaskID == nil else { continue }
        let sameChild = other.subjectMemberID != nil && other.subjectMemberID == task.subjectMemberID
        let samePlace = (other.location?.nilIfBlank).map { $0.lowercased() } == (task.location?.nilIfBlank).map { $0.lowercased() } && other.location?.nilIfBlank != nil
        guard sameChild || samePlace else { continue }
        let transport = isTransport(other.title)
        if let minutes = other.eventMinutes, fromMinutes != nil {
          let otherEnd = minutes + (other.eventDurationMinutes ?? 0)
          let gap = max(0, max(minutes - end, start - otherEnd))
          guard gap <= windowMinutes, transport || gap <= closeGapMinutes else { continue }
        } else if !transport {
          continue
        }
        result.append(suggestion(for: other, preparation: false))
      }
    }
    return result
  }

  /*
   * The coming events worth asking about, soonest first: open,
   * still a few days away, no routine (a weekly lesson needs no new
   * plan every week), and not asked about before on this phone.
   */
  public static func prepareCandidates(in state: FamilyState, memberID: UUID, today: Day, asked: Set<String>) -> [FamilyTask] {
    let first = today.adding(days: prepareFromDays)
    let last = today.adding(days: prepareUntilDays)
    return state.tasks
      .filter { task in
        guard task.status == .open, task.parentTaskID == nil, task.source != .yearClock, let day = task.eventDay else { return false }
        guard day >= first, day <= last else { return false }
        guard task.responsibleID == memberID || (task.responsibleID == nil && task.delegatedByID == nil && state.member(memberID)?.role.isAdmin == true) else { return false }
        guard !asked.contains(askedKey(task)) else { return false }
        guard state.routine(matching: task) == nil else { return false }
        return !state.suggestions.contains { $0.kind == .prepare && $0.taskID == task.id }
      }
      .sorted { ($0.eventDay!, $0.createdAt) < ($1.eventDay!, $1.createdAt) }
      .prefix(prepareBatch)
      .map { $0 }
  }

  /// Asked once per event and day: when the event moves, it is looked at again.
  public static func askedKey(_ task: FamilyTask) -> String {
    "\(task.id.uuidString)|\(task.eventDay?.description ?? "-")"
  }

  static func unique(_ ids: [UUID?]) -> [UUID] {
    var seen: Set<UUID> = []
    return ids.compactMap { $0 }.filter { seen.insert($0).inserted }
  }
}

public extension FamilyState {
  func suggestion(_ id: UUID?) -> Suggestion? {
    guard let id else { return nil }
    return suggestions.first { $0.id == id }
  }

  /// Saves the follow-move suggestions for what changed since `before`. Ones already made, answered or not, are not made again.
  @discardableResult
  mutating func noteMoves(since before: FamilyState, actorID: UUID?, now: Date = Date()) -> [Suggestion] {
    let new = ProactiveRules.moveSuggestions(before: before, after: self, actorID: actorID, now: now)
      .filter { candidate in !suggestions.contains { $0.id == candidate.id } }
    for suggestion in new { save(suggestion, now: now) }
    return new
  }

  /// Saves the preparation ideas the service gave for `taskID`, skipping ones already made or already a task.
  @discardableResult
  mutating func addPrepareSuggestions(
    _ ideas: [(title: String, detail: String?, daysBefore: Int, reason: String?)],
    for taskID: UUID,
    now: Date = Date()
  ) -> [Suggestion] {
    guard let task = task(taskID) else { return [] }
    let existingTitles = Set(subtasks(of: taskID).map { MemoryLearner.normalizedTitle($0.title) })
    var added: [Suggestion] = []
    for idea in ideas {
      let title = idea.title.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !title.isEmpty, !existingTitles.contains(MemoryLearner.normalizedTitle(title)) else { continue }
      let id = Suggestion.prepareID(taskID: taskID, title: title)
      guard suggestion(id) == nil, !added.contains(where: { $0.id == id }) else { continue }
      let suggestion = Suggestion(
        id: id,
        kind: .prepare,
        taskID: taskID,
        memberIDs: ProactiveRules.unique([task.responsibleID]),
        title: title,
        detail: idea.detail?.nilIfBlank,
        daysBefore: max(0, idea.daysBefore),
        reason: idea.reason?.nilIfBlank,
        createdAt: now,
        modifiedAt: now
      )
      save(suggestion, now: now)
      added.append(suggestion)
    }
    return added
  }

  /// Pending suggestions this adult should see now, oldest first. Ones the data has since overtaken are left out.
  func pendingSuggestions(for memberID: UUID, today: Day) -> [Suggestion] {
    suggestions
      .filter { $0.status == .pending && ($0.memberIDs.isEmpty || $0.memberIDs.contains(memberID)) }
      .filter { isStillValid($0, today: today) }
      .sorted { $0.createdAt < $1.createdAt }
  }

  func isStillValid(_ suggestion: Suggestion, today: Day) -> Bool {
    guard let task = task(suggestion.taskID), task.status == .open else { return false }
    switch suggestion.kind {
    case .prepare:
      guard let eventDay = task.eventDay, eventDay >= today else { return false }
      let titles = Set(subtasks(of: task.id).map { MemoryLearner.normalizedTitle($0.title) })
      return !titles.contains(MemoryLearner.normalizedTitle(suggestion.title ?? ""))
    case .followMove:
      // The moved task is still where it moved to, and the related one is still where it was.
      guard task.eventDay == suggestion.toDay, suggestion.toMinutes == nil || task.eventMinutes == suggestion.toMinutes else { return false }
      guard let related = self.task(suggestion.relatedTaskID), related.status == .open else { return false }
      if suggestion.movesPreparation { return related.prepDay == suggestion.relatedDay }
      return related.eventDay == suggestion.relatedDay && related.eventMinutes == suggestion.relatedMinutes
    }
  }

  /*
   * "Lisää tehtäväksi" / "Siirrä myös": a preparation becomes a task
   * under the event, for the event's adult; a follow-move moves the
   * related task by as much as the event moved. Returns the task
   * that was made or moved.
   */
  @discardableResult
  mutating func acceptSuggestion(_ id: UUID, actorID: UUID?, today: Day, now: Date = Date()) throws -> FamilyTask {
    guard var suggestion = suggestion(id), suggestion.status == .pending else { throw SuggestionError.notFound }
    guard isStillValid(suggestion, today: today), let event = task(suggestion.taskID) else { throw SuggestionError.noLongerValid }
    let result: FamilyTask
    switch suggestion.kind {
    case .prepare:
      let eventDay = event.eventDay!
      let day = max(today, eventDay.adding(days: -(suggestion.daysBefore ?? 0)))
      let task = FamilyTask(
        title: suggestion.title ?? "",
        notes: suggestion.detail,
        areaID: event.areaID,
        responsibleID: event.responsibleID,
        subjectMemberID: event.subjectMemberID,
        eventDay: day,
        source: .manual,
        parentTaskID: event.id,
        createdAt: now
      )
      save(task, now: now)
      save(HistoryEntry(subject: .task(task.id), kind: .created, actorID: actorID, toID: task.responsibleID, note: HistoryEntry.suggestionNote, date: now), now: now)
      result = task
    case .followMove:
      guard var related = task(suggestion.relatedTaskID), let target = suggestion.relatedTarget else { throw SuggestionError.noLongerValid }
      if suggestion.movesPreparation {
        related.prepDay = target.day
      } else {
        if let prep = related.prepDay, let day = related.eventDay, prep != day {
          related.prepDay = prep.adding(days: day.days(until: target.day))
        } else if related.prepDay != nil {
          related.prepDay = target.day
        }
        related.eventDay = target.day
        related.eventMinutes = target.minutes
      }
      save(related, now: now)
      result = related
    }
    suggestion.status = .accepted
    suggestion.resolvedByID = actorID
    save(suggestion, now: now)
    return result
  }

  mutating func dismissSuggestion(_ id: UUID, actorID: UUID?, now: Date = Date()) {
    guard var suggestion = suggestion(id), suggestion.status == .pending else { return }
    suggestion.status = .dismissed
    suggestion.resolvedByID = actorID
    save(suggestion, now: now)
  }

  /// Removes suggestions whose task is gone or whose day is more than two weeks past.
  mutating func removeOldSuggestions(today: Day) {
    let limit = today.adding(days: -14)
    for suggestion in suggestions {
      let task = task(suggestion.taskID)
      let day = task?.eventDay ?? suggestion.toDay
      if task == nil || (day.map { $0 < limit } ?? true) {
        delete(Suggestion.self, id: suggestion.id)
      }
    }
  }
}

public extension HistoryEntry {
  /// Marks a task made from a Tasan! suggestion.
  static let suggestionNote = "Tasan! ehdotti"
}
