import Foundation

/*
 * Delegating so that it actually lands:
 *
 * - A handed-over task carries concrete steps, written in the way
 *   the receiver likes instructions (short, detailed or relaxed).
 *   Both see the same checklist and how far it has got.
 * - Tasan! follows the task up for the person who handed it over:
 *   the receiver's phone reminds them the day before and for a few
 *   days if it runs late, the delegator hears when it is done, and
 *   if it still is not, Tasan! tells the delegator once instead of
 *   them having to ask. "Muistuta nyt" sends one reminder from
 *   Tasan!, not from the person, so nobody has to nag.
 */

/// One concrete step of a task, e.g. "Tarkista Liisan kenkäkoko (31 viime syksynä)".
public struct TaskStep: Codable, Equatable, Identifiable, Sendable {
  public var id: UUID
  public var title: String
  /// Why or how, when the receiver wants details: where to buy, what to check.
  public var detail: String?
  public var isDone: Bool
  public var doneAt: Date?
  public var doneByID: UUID?

  public init(id: UUID = UUID(), title: String, detail: String? = nil, isDone: Bool = false, doneAt: Date? = nil, doneByID: UUID? = nil) {
    self.id = id
    self.title = title
    self.detail = detail
    self.isDone = isDone
    self.doneAt = doneAt
    self.doneByID = doneByID
  }
}

/// How an adult likes delegated work explained to them.
public enum InstructionStyle: String, Codable, CaseIterable, Sendable {
  /// Few short imperative steps, no explanations.
  case brief
  /// Every step says what, where and how to know it is done.
  case detailed
  /// Warm and light, with the reason behind the task.
  case relaxed
}

public extension Member {
  var preferredInstructionStyle: InstructionStyle { instructionStyle ?? .brief }
}

public extension FamilyTask {
  /// Steps done and all steps; nil when the task has none.
  var stepProgress: (done: Int, total: Int)? {
    guard let steps, !steps.isEmpty else { return nil }
    return (steps.filter(\.isDone).count, steps.count)
  }

  /// The first step not yet done.
  var nextStep: TaskStep? { steps?.first { !$0.isDone } }

  /// Handed over by someone else and still with someone other than them.
  var isDelegated: Bool { delegatedByID != nil && delegatedByID != responsibleID }
}

/// One task the user handed over, as the follow-up list shows it.
public struct FollowUp: Equatable, Identifiable, Sendable {
  public enum Status: Equatable, Sendable {
    /// The request waits for the receiver's answer.
    case awaitingAnswer
    /// A help request nobody has taken yet.
    case untaken
    case upcoming
    case dueToday
    /// Days past the action day.
    case late(Int)
    case done
  }

  public var task: FamilyTask
  /// Who has it, or who was asked.
  public var assigneeID: UUID?
  public var status: Status
  public var id: UUID { task.id }
}

public enum DelegationError: Error, Equatable, LocalizedError {
  case notFound
  case notDelegator
  case nudgeTooSoon

  public var errorDescription: String? {
    switch self {
    case .notFound: return CoreText.text("Asiaa ei löytynyt.")
    case .notDelegator: return CoreText.text("Vain tehtävän siirtäjä voi pyytää muistutusta.")
    case .nudgeTooSoon: return CoreText.text("Tasan! muistutti jo hetki sitten. Annetaan vähän aikaa.")
    }
  }
}

public extension FamilyState {
  /// How long a "Muistuta nyt" waits before another one is allowed.
  static let nudgeCooldown: TimeInterval = 4 * 3600
  /// Done tasks stay in the follow-up list this long, so the delegator sees them finished.
  static let followUpDoneDays = 2

  // MARK: Steps

  /// Replaces the task's steps, e.g. after writing them in the transfer sheet. An empty list removes them.
  mutating func setSteps(_ steps: [TaskStep], on taskID: UUID, now: Date = Date()) throws {
    guard var task = task(taskID) else { throw DelegationError.notFound }
    let cleaned = steps
      .map { step -> TaskStep in
        var step = step
        step.title = step.title.trimmingCharacters(in: .whitespacesAndNewlines)
        step.detail = step.detail?.nilIfBlank
        return step
      }
      .filter { !$0.title.isEmpty }
    let new = cleaned.isEmpty ? nil : cleaned
    guard new != task.steps else { return }
    task.steps = new
    save(task, now: now)
  }

  /// Ticks a step done or back open.
  mutating func setStep(_ stepID: UUID, done: Bool, on taskID: UUID, actorID: UUID, now: Date = Date()) throws {
    guard var task = task(taskID), var steps = task.steps, let index = steps.firstIndex(where: { $0.id == stepID }) else {
      throw DelegationError.notFound
    }
    guard steps[index].isDone != done else { return }
    steps[index].isDone = done
    steps[index].doneAt = done ? now : nil
    steps[index].doneByID = done ? actorID : nil
    task.steps = steps
    save(task, now: now)
  }

  // MARK: Follow-up

  /*
   * "Muistuta nyt": the delegator asks Tasan! to remind the
   * receiver. Only the time is stored; the receiver's phone sees
   * the change when it syncs and shows a reminder from Tasan!.
   */
  mutating func nudge(_ taskID: UUID, actorID: UUID, now: Date = Date()) throws {
    guard var task = task(taskID), task.status == .open else { throw DelegationError.notFound }
    guard task.isDelegated, task.responsibleID != nil, task.delegatedByID == actorID || member(actorID)?.role.isAdmin == true,
      task.responsibleID != actorID
    else { throw DelegationError.notDelegator }
    if let last = task.nudgedAt, now.timeIntervalSince(last) < Self.nudgeCooldown { throw DelegationError.nudgeTooSoon }
    task.nudgedAt = now
    save(task, now: now)
  }

  func canNudge(_ task: FamilyTask, actorID: UUID, now: Date = Date()) -> Bool {
    guard task.status == .open, task.isDelegated, task.responsibleID != nil, task.responsibleID != actorID,
      task.delegatedByID == actorID
    else { return false }
    return task.nudgedAt.map { now.timeIntervalSince($0) >= Self.nudgeCooldown } ?? true
  }

  /// Everything `memberID` has handed over and not yet seen finished: requests waiting for an answer first, then by day.
  func followUps(for memberID: UUID, today: Day = .today()) -> [FollowUp] {
    var result: [FollowUp] = []
    var seen = Set<UUID>()

    for request in transfers where request.status == .pending && request.requestedByID == memberID && request.toID != memberID {
      guard case let .task(id) = request.subject, let task = task(id), task.status == .open else { continue }
      result.append(FollowUp(task: task, assigneeID: request.toID, status: .awaitingAnswer))
      seen.insert(id)
    }

    for task in tasks where task.delegatedByID == memberID && !seen.contains(task.id) {
      switch task.status {
      case .skipped:
        continue
      case .done:
        guard task.completedByID != memberID, let completed = task.completedAt,
          Day(date: completed).days(until: today) < Self.followUpDoneDays
        else { continue }
        result.append(FollowUp(task: task, assigneeID: task.completedByID ?? task.responsibleID, status: .done))
      case .open:
        if task.responsibleID == memberID { continue }
        guard let assignee = task.responsibleID else {
          result.append(FollowUp(task: task, assigneeID: nil, status: .untaken))
          continue
        }
        let status: FollowUp.Status
        if let day = task.actionDay {
          let distance = today.days(until: day)
          status = distance > 0 ? .upcoming : distance == 0 ? .dueToday : .late(-distance)
        } else {
          status = .upcoming
        }
        result.append(FollowUp(task: task, assigneeID: assignee, status: status))
      }
    }

    func rank(_ item: FollowUp) -> Int {
      switch item.status {
      case .late: return 0
      case .awaitingAnswer: return 1
      case .untaken: return 2
      case .dueToday: return 3
      case .upcoming: return 4
      case .done: return 5
      }
    }
    return result.sorted { lhs, rhs in
      if rank(lhs) != rank(rhs) { return rank(lhs) < rank(rhs) }
      return (lhs.task.actionDay ?? Day(9999, 12, 31)) < (rhs.task.actionDay ?? Day(9999, 12, 31))
    }
  }
}
