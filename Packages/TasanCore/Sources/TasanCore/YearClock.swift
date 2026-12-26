import Foundation

/*
 * The year clock turns templates into tasks before anyone has to
 * remember them. A task is created once its preparation day comes
 * within `horizonDays`, it goes to the owner of the matching area,
 * and the occurrence key makes sure a template creates each
 * occurrence only once, even if the task is later deleted
 * or skipped.
 */
public struct YearClock {
  public var horizonDays: Int

  public init(horizonDays: Int = 45) {
    self.horizonDays = horizonDays
  }

  public struct Occurrence: Equatable, Sendable {
    public var template: YearTemplate
    public var eventDay: Day
    public var prepDay: Day
    public var memberID: UUID?
    public var key: String
  }

  /// All occurrences whose event day is within the window [from, to].
  public func occurrences(in state: FamilyState, from: Day, to: Day) -> [Occurrence] {
    guard let family = state.family else { return [] }
    let enabledKinds = Set(state.areas.filter(\.enabled).map(\.kind))
    let children = state.children
    var result: [Occurrence] = []

    for template in state.templates where template.enabled && enabledKinds.contains(template.areaKind) {
      for year in from.year...to.year {
        for (eventDay, birthdayMember) in template.rule.days(in: year, family: family, children: children) {
          guard eventDay >= from, eventDay <= to else { continue }
          let prepDay = eventDay.adding(days: -template.leadDays)
          let memberIDs: [UUID?]
          if let birthdayMember {
            memberIDs = [birthdayMember]
          } else if template.scope == .perChild {
            memberIDs = children.map(\.id)
          } else {
            memberIDs = [nil]
          }
          for memberID in memberIDs {
            result.append(
              Occurrence(
                template: template,
                eventDay: eventDay,
                prepDay: prepDay,
                memberID: memberID,
                key: Self.key(template: template, eventDay: eventDay, memberID: memberID)
              )
            )
          }
        }
      }
    }
    return result.sorted { ($0.prepDay, $0.template.title) < ($1.prepDay, $1.template.title) }
  }

  /// modifiedAt for records both phones may generate independently.
  public static let generatedStamp = Date(timeIntervalSince1970: 1)

  public static func key(template: YearTemplate, eventDay: Day, memberID: UUID?) -> String {
    let templateKey = template.builtInKey ?? template.id.uuidString
    return "\(templateKey)|\(eventDay.year)|\(memberID?.uuidString ?? "-")"
  }

  /// Creates the tasks that are due by now. Returns the created tasks.
  @discardableResult
  public func generateTasks(in state: inout FamilyState, today: Day, actorID: UUID?, now: Date = Date()) -> [FamilyTask] {
    if let actorID { Self.skipTasksOfStoppedTemplates(in: &state, actorID: actorID, now: now) }
    let existingKeys = Set(state.tasks.compactMap(\.occurrenceKey))
    let horizonEnd = today.adding(days: horizonDays)
    // The event may be far away even when its preparation is near (summer care, 60 days).
    let maxLead = state.templates.map(\.leadDays).max() ?? 0
    let candidates = occurrences(in: state, from: today, to: horizonEnd.adding(days: maxLead))

    var created: [FamilyTask] = []
    for occurrence in candidates where occurrence.prepDay <= horizonEnd && !existingKeys.contains(occurrence.key) {
      created.append(Self.createTask(for: occurrence, in: &state, today: today, actorID: actorID, now: now))
    }
    return created
  }

  /*
   * A template switched off before switching off skipped its tasks
   * (or on a phone with an older version) leaves open tasks behind.
   * They are skipped here, like "Älä muistuta enää" would. The task is
   * matched to its template by id, or by the template key in its
   * occurrence key.
   */
  static func skipTasksOfStoppedTemplates(in state: inout FamilyState, actorID: UUID, now: Date) {
    let stopped = state.templates.filter { !$0.enabled }
    guard !stopped.isEmpty else { return }
    let stoppedIDs = Set(stopped.map(\.id))
    let stoppedKeys = Set(stopped.map { $0.builtInKey ?? $0.id.uuidString })
    for task in state.tasks where task.status == .open && task.source == .yearClock {
      let byID = task.templateID.map(stoppedIDs.contains) ?? false
      let byKey = task.occurrenceKey.flatMap { $0.split(separator: "|").first.map(String.init) }.map(stoppedKeys.contains) ?? false
      guard byID || byKey else { continue }
      for sub in state.subtasks(of: task.id) { state.delete(FamilyTask.self, id: sub.id) }
      try? state.skip(task.id, actorID: actorID, now: now)
    }
  }

  /*
   * One occurrence as a task. Also used by the monthly meeting to
   * create a coming task early ("Luo nyt"); the id is the same as
   * the year clock would give it later, so nothing is duplicated.
   */
  @discardableResult
  public static func createTask(for occurrence: Occurrence, in state: inout FamilyState, today: Day, actorID: UUID?, now: Date = Date()) -> FamilyTask {
    let area = area(for: occurrence.template.areaKind, subject: occurrence.memberID, in: state)
    let title = taskTitle(occurrence.template.title, subject: state.member(occurrence.memberID)?.name)
    let familyID = state.family?.id.uuidString ?? ""
    let task = FamilyTask(
      id: UUID(deterministic: "\(familyID)|task|\(occurrence.key)"),
      title: title,
      notes: occurrence.template.notes,
      areaID: area?.id,
      responsibleID: area?.ownerID,
      subjectMemberID: occurrence.memberID,
      eventDay: occurrence.eventDay,
      prepDay: max(occurrence.prepDay, today),
      source: .yearClock,
      templateID: occurrence.template.id,
      occurrenceKey: occurrence.key,
      createdAt: now
    )
    // An old stamp: if the other phone already created and edited this task, its edits win.
    state.save(task, now: generatedStamp)
    state.save(
      HistoryEntry(
        id: UUID(deterministic: "\(familyID)|created|\(occurrence.key)"),
        subject: .task(task.id), kind: .created, actorID: actorID, toID: task.responsibleID, note: HistoryEntry.yearClockNote, date: now
      ),
      now: generatedStamp
    )
    return task
  }

  /// "Toppahaalarin koko: Liisa" for a per-child task, the template title otherwise.
  public static func taskTitle(_ templateTitle: String, subject: String?) -> String {
    subject.map { "\(templateTitle): \($0)" } ?? templateTitle
  }

  /// The most specific enabled area: one narrowed to the child first, then the general one.
  public static func area(for kind: AreaKind, subject: UUID?, in state: FamilyState) -> Area? {
    let areas = state.areas.filter { $0.kind == kind && $0.enabled }
    if let subject, let specific = areas.first(where: { $0.subjectMemberID == subject }) {
      return specific
    }
    return areas.first { $0.subjectMemberID == nil } ?? areas.first
  }

  /// Year clock overview for one month, for the Vuosikello screen.
  public func monthOverview(in state: FamilyState, year: Int, month: Int) -> [Occurrence] {
    let from = Day(year, month, 1)
    let to = Day(year, month, Day.daysInMonth(month, year: year))
    return occurrences(in: state, from: from, to: to).sorted { $0.eventDay < $1.eventDay }
  }
}

public extension FamilyState {
  /*
   * "Älä muistuta enää": the template is switched off, so the year
   * clock creates nothing from it on either phone, and its tasks
   * still open are skipped. Done and skipped tasks keep their history.
   * The template can be switched back on in Vuosikello.
   */
  mutating func stopTemplate(_ templateID: UUID, actorID: UUID, now: Date = Date()) throws {
    if var stored = template(templateID), stored.enabled {
      stored.enabled = false
      save(stored, now: now)
    }
    for task in tasks where task.templateID == templateID && task.status == .open {
      for sub in subtasks(of: task.id) { delete(FamilyTask.self, id: sub.id) }
      try skip(task.id, actorID: actorID, now: now)
    }
  }

  /*
   * Switching a template back on brings back its tasks whose event
   * is still ahead (skipped when it was switched off), and the year
   * clock then creates the rest as usual.
   */
  mutating func resumeTemplate(_ templateID: UUID, actorID: UUID, today: Day, now: Date = Date()) throws {
    if var stored = template(templateID), !stored.enabled {
      stored.enabled = true
      save(stored, now: now)
    }
    for task in tasks where task.templateID == templateID && task.status == .skipped {
      guard let day = task.eventDay, day >= today else { continue }
      try reopen(task.id, actorID: actorID, now: now)
    }
  }
}
