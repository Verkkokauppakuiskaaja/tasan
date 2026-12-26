import CloudKit
import EventKit
import Foundation
import Observation
import SwiftUI
import TasanCore

enum AppTab: Hashable {
  case today
  case lists
  case calendar
  case yearClock
  case load
  case meeting
}

/*
 * The app's single source of truth. Views read `state` and call
 * the action methods below; every change goes through `commit`,
 * which saves to disk, queues the change for CloudKit and then
 * brings this phone's calendars, reminders and badge up to date.
 */
@MainActor
@Observable
final class AppModel {
  private(set) var state: FamilyState
  private(set) var meID: UUID?
  var selectedTab: AppTab = .today
  var openedTaskID: UUID?
  var openedListID: UUID?
  var errorMessage: String?
  var isJoiningFamily = false
  private(set) var myEvents: [ExternalEvent] = []
  /// This phone's reminder choices; they never sync, as each adult has their own phone.
  var reminderSettings = DeviceSettings.reminders {
    didSet {
      DeviceSettings.reminders = reminderSettings
      // A time picker sends many values while it spins; plan once it stops.
      reminderRefresh?.cancel()
      reminderRefresh = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        await self?.refreshNotifications()
      }
    }
  }
  var isShowingHomework = false
  var homeworkImportRequested = false
  /// The homework item whose "Läksyapu" is open.
  var helpHomeworkID: UUID?
  /// This phone's afternoon homework check; it never syncs.
  var homeworkCheck = DeviceSettings.homeworkCheck {
    didSet {
      DeviceSettings.homeworkCheck = homeworkCheck
      // A time picker sends many values while it spins; plan once it stops.
      homeworkRefresh?.cancel()
      homeworkRefresh = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        await self?.refreshNotifications()
      }
    }
  }
  /// The preparation-idea request is running.
  var isAskingPrep = false
  /// Occurrences of the family's subscribed calendars, by subscription, for the coming months.
  private(set) var subscribedEvents: [UUID: [CalendarOccurrence]] = [:]

  @ObservationIgnored private let store = FamilyStore()
  @ObservationIgnored private(set) var sync: CloudSync!
  @ObservationIgnored let calendars = CalendarSync()
  @ObservationIgnored let notifications = NotificationService()
  @ObservationIgnored let feeds = SubscriptionService()
  @ObservationIgnored let prepService = ProactiveService()
  @ObservationIgnored private var calendarObserver: NSObjectProtocol?
  @ObservationIgnored private var followUp: Task<Void, Never>?
  @ObservationIgnored private var reminderRefresh: Task<Void, Never>?
  @ObservationIgnored private var homeworkRefresh: Task<Void, Never>?

  init() {
    AppLanguage.install()
    state = store.load()
    meID = DeviceSettings.currentMemberID
    sync = CloudSync(
      handlers: CloudSync.Handlers(
        readState: { [weak self] in self?.state ?? FamilyState() },
        applyRemote: { [weak self] payloads, deletions in self?.applyRemote(payloads, deletions) },
        confirmSent: { [weak self] saved, deleted in self?.confirmSent(saved, deleted) },
        familyRemoved: { [weak self] in self?.familyRemoved() }
      )
    )
    notifications.onTransferAction = { [weak self] id, accept in
      if accept { self?.acceptTransfer(id) } else { self?.declineTransfer(id) }
    }
    notifications.onOpenTask = { [weak self] id in self?.open(taskID: id) }
    notifications.onOpenMeeting = { [weak self] in self?.selectedTab = .meeting }
    notifications.onOpenToday = { [weak self] in self?.selectedTab = .today }
    notifications.onCompleteTask = { [weak self] id in self?.complete(id) }
    notifications.onOpenHomework = { [weak self] importing in self?.openHomework(importing: importing) }
    notifications.onOpenHomeworkHelp = { [weak self] id in self?.openHomework(importing: false, helpFor: id) }
    // An edit in Calendar (including in the Tasan! calendar) comes back here.
    calendarObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.scheduleFollowUp(refreshBusy: true) }
    }
  }

  // MARK: Derived

  var me: Member? { state.member(meID) }
  var hasFamily: Bool { state.family != nil && me != nil }
  var isAdmin: Bool { me?.role.isAdmin == true }
  var partner: Member? { state.adults.first { $0.id != meID } }
  var isOwner: Bool { sync.role == .owner }

  var myOpenTasks: [FamilyTask] {
    state.tasks.filter { $0.status == .open && $0.responsibleID == meID }
      .sorted { ($0.actionDay ?? .distant) < ($1.actionDay ?? .distant) }
  }

  var openTasks: [FamilyTask] {
    state.tasks.filter(\.isOpenForTaking).sorted { ($0.actionDay ?? .distant) < ($1.actionDay ?? .distant) }
  }

  var requestsToMe: [TransferRequest] {
    guard let meID else { return [] }
    return state.pendingTransfers(to: meID).sorted { $0.createdAt > $1.createdAt }
  }

  var myPendingRequests: [TransferRequest] {
    state.transfers.filter { $0.status == .pending && $0.requestedByID == meID }
  }

  /// What this user handed over, for the follow-up list.
  var followUps: [FollowUp] {
    guard let meID else { return [] }
    return state.followUps(for: meID)
  }

  var overlaps: [Overlap] {
    OverlapDetector.overlaps(in: state, busy: state.busyIntervals)
  }

  // MARK: Lifecycle

  func launch() {
    sync.startIfConfigured()
    runDailyMaintenanceIfNeeded()
    scheduleFollowUp(refreshBusy: true)
    Task {
      await refreshSubscriptions()
      learnMemoryIfNeeded()
    }
  }

  func becameActive() {
    runDailyMaintenanceIfNeeded()
    if hasFamily && !isChild && !HomeworkInbox.isEmpty { openHomework(importing: true) }
    finishStaleShoppingTrips()
    Task {
      // Summaries are planned two weeks ahead; opening the app keeps the window moving.
      await refreshNotifications()
      await sync.syncNow()
      await refreshMyEvents()
      await refreshSubscriptions()
      learnMemoryIfNeeded()
      await refreshPrepSuggestions()
    }
  }

  private func runDailyMaintenanceIfNeeded() {
    // The adults' phones look after the family's data; a child's phone only shows it.
    guard hasFamily, !isChild else { return }
    let today = Day.today()
    guard DeviceSettings.lastMaintenanceDay != today.description else { return }
    DeviceSettings.lastMaintenanceDay = today.description
    commit { state in
      state.addMissingBuiltInTemplates()
      state.runDailyMaintenance(today: today, actorID: nil)
      for item in HomeworkRules.expired(in: state, today: today) { state.delete(Homework.self, id: item.id) }
      state.removeOldSuggestions(today: today)
      for check in state.expiredChoreChecks(today: today) { state.delete(ChoreCheck.self, id: check.id) }
      for chore in state.expiredChores(today: today) { state.deleteChore(chore.id) }
    }
  }

  // MARK: Committing changes

  /// Applies a change through the core rules. Shows the error and returns false when a rule says no.
  @discardableResult
  func commit(_ change: (inout FamilyState) throws -> Void) -> Bool {
    var draft = state
    do {
      try change(&draft)
      // An event that moved offers to move what goes with it ("siirrä myös nouto").
      draft.noteMoves(since: state, actorID: meID)
    } catch {
      errorMessage = error.localizedDescription
      return false
    }
    state = draft
    store.save(state)
    sync.enqueue(saves: Array(state.pendingSaves), deletes: Array(state.pendingDeletes))
    scheduleFollowUp(refreshBusy: false)
    return true
  }

  /// Calendar, reminders and notifications follow the data, a moment after the last change.
  private func scheduleFollowUp(refreshBusy: Bool) {
    followUp?.cancel()
    followUp = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(600))
      guard let self, !Task.isCancelled else { return }
      let outcome = await self.calendars.reconcile(state: self.state, me: self.meID)
      self.apply(outcome)
      self.notifications.announceTransfers(state: self.state, me: self.meID)
      self.notifications.announceFollowUps(state: self.state, me: self.meID)
      await self.refreshNotifications()
      if refreshBusy { await self.refreshMyEvents() }
    }
  }

  /// Reminders, summaries and the badge from the current data and this phone's settings.
  func refreshNotifications() async {
    if isChild {
      // A child's phone reminds only about the child's own chores and homework.
      await notifications.rescheduleHomeworkChecks(state: state, me: nil, settings: homeworkCheck)
      await notifications.rescheduleReminders(state: state, me: nil, settings: reminderSettings)
      await notifications.scheduleMeetingReminders(family: nil)
      await notifications.rescheduleChildReminders(state: state, childID: meID, homework: homeworkCheck)
      notifications.updateBadge(count: childAgenda.openChores)
      return
    }
    await notifications.rescheduleChildReminders(state: state, childID: nil, homework: homeworkCheck)
    // The homework checks go first, so the reminders can leave room for them under iOS's limit.
    let homework = await notifications.rescheduleHomeworkChecks(state: state, me: meID, settings: homeworkCheck)
    await notifications.rescheduleReminders(state: state, me: meID, settings: reminderSettings, reserved: homework)
    let today = meID.map { DayDigest.make(state: state, memberID: $0, day: .today()).count } ?? 0
    notifications.updateBadge(count: requestsToMe.count + today)
    await notifications.scheduleMeetingReminders(family: state.family)
  }

  private func applyRemote(_ payloads: [(type: String, data: Data)], _ deletions: [RecordRef]) {
    var changed = false
    for payload in payloads {
      changed = ((try? state.applyRemotePayload(type: payload.type, data: payload.data)) ?? false) || changed
    }
    for ref in deletions {
      state.applyRemoteDeletion(ref)
      changed = true
    }
    guard changed else { return }
    if meID == nil || state.member(meID) == nil {
      isJoiningFamily = state.family != nil
    }
    store.save(state)
    scheduleFollowUp(refreshBusy: false)
  }

  private func confirmSent(_ saved: [RecordRef], _ deleted: [RecordRef]) {
    state.pendingSaves.subtract(saved)
    state.pendingDeletes.subtract(deleted)
    store.save(state)
  }

  private func familyRemoved() {
    state = FamilyState()
    meID = nil
    DeviceSettings.currentMemberID = nil
    store.reset()
    calendars.forgetLinks()
    Task {
      await calendars.reconcile(state: state, me: nil)
      await notifications.rescheduleReminders(state: state, me: nil, settings: reminderSettings)
      await notifications.rescheduleHomeworkChecks(state: state, me: nil, settings: homeworkCheck)
    }
  }

  // MARK: Family setup

  struct NewChild {
    var name: String
    var birthday: Date?
  }

  func createFamily(name: String, myName: String, myColor: String, children: [NewChild], enabledAreas: Set<AreaKind>) async {
    var admin = Member(name: myName, colorHex: myColor, role: .adminAdult)
    admin.cloudUserID = await sync.currentUserRecordName()
    var newState = FamilyState.newFamily(name: name, admin: admin, enabledAreas: enabledAreas)
    for (index, child) in children.enumerated() where !child.name.trimmingCharacters(in: .whitespaces).isEmpty {
      newState.save(
        Member(
          name: child.name,
          colorHex: Member.palette[(index + 2) % Member.palette.count],
          role: .child,
          birthday: child.birthday.map { Day(date: $0) }
        )
      )
    }
    newState.runDailyMaintenance(today: .today(), actorID: admin.id)
    DeviceSettings.lastMaintenanceDay = Day.today().description
    state = newState
    meID = admin.id
    DeviceSettings.currentMemberID = admin.id
    store.save(state)

    do {
      try await sync.startAsOwner(familyID: newState.family!.id, initialRecords: newState.allRefs)
    } catch {
      errorMessage = String(localized: "Perhe tallentui tähän puhelimeen, mutta iCloud-yhteys ei onnistunut: \(error.localizedDescription). Kirjaudu iCloudiin, niin voit kutsua toisen aikuisen.")
    }
    _ = await notifications.requestAuthorization()
    scheduleFollowUp(refreshBusy: false)
  }

  /// The share the owner sends to the other adult ("Kutsu aikuinen").
  func invitationShare() async throws -> CKShare {
    try await sync.familyShare(title: "Tasan! – \(state.family?.name ?? String(localized: "perhe"))")
  }

  /// Opened from the iCloud share link on the invited adult's phone.
  func acceptShare(_ metadata: CKShare.Metadata) async {
    guard !hasFamily else {
      errorMessage = String(localized: "Tämä puhelin kuuluu jo perheeseen. Poistu ensin nykyisestä perheestä asetuksissa.")
      return
    }
    isJoiningFamily = true
    do {
      try await sync.accept(metadata)
      // If this Apple ID already has a profile (reinstall), use it straight away.
      if let cloudID = await sync.currentUserRecordName(), let existing = state.members.first(where: { $0.cloudUserID == cloudID }) {
        claim(existing.id)
      }
    } catch {
      isJoiningFamily = false
      errorMessage = String(localized: "Kutsun avaaminen ei onnistunut: \(error.localizedDescription)")
    }
  }

  /// "Tämä olen minä": the joining adult picks their profile, or creates one.
  func claim(_ memberID: UUID?, newName: String? = nil, color: String = Member.palette[1]) {
    Task {
      let cloudID = await sync.currentUserRecordName()
      commit { state in
        var member = state.member(memberID) ?? Member(name: newName ?? String(localized: "Aikuinen"), colorHex: color, role: .adult)
        member.cloudUserID = cloudID
        // A child who picks their own profile stays a child and gets the children's view.
        if !member.role.isAdult && member.role != .child && member.role != .teen { member.role = .adult }
        state.save(member)
      }
      let id = memberID ?? state.members.last { $0.cloudUserID == cloudID }?.id
      meID = id
      DeviceSettings.currentMemberID = id
      isJoiningFamily = false
      notifications.markAllTransfersSeen(state: state)
      _ = await notifications.requestAuthorization()
      scheduleFollowUp(refreshBusy: true)
    }
  }

  func leaveFamily() async {
    await sync.leave()
    familyRemoved()
  }

  // MARK: Tasks

  func save(_ task: FamilyTask, isNew: Bool) {
    commit { state in
      state.save(task)
      if isNew {
        state.save(HistoryEntry(subject: .task(task.id), kind: .created, actorID: meID, toID: task.responsibleID))
      }
    }
  }

  func delete(_ task: FamilyTask) {
    commit { state in
      for sub in state.subtasks(of: task.id) { state.delete(FamilyTask.self, id: sub.id) }
      if task.occurrenceKey != nil {
        // Year clock tasks are skipped, not deleted, so the template does not bring them back.
        try state.skip(task.id, actorID: meID ?? UUID())
      } else {
        state.delete(FamilyTask.self, id: task.id)
      }
    }
  }

  /// "Älä muistuta enää": switches the task's year clock template off and skips its open tasks.
  func stopReminding(_ task: FamilyTask) {
    guard let templateID = task.templateID else { return }
    commit { try $0.stopTemplate(templateID, actorID: meID ?? UUID()) }
  }

  /// The year clock switch: off skips the template's open tasks, on brings back the coming ones.
  func setEnabled(_ template: YearTemplate, _ enabled: Bool) {
    commit { state in
      if enabled {
        try state.resumeTemplate(template.id, actorID: meID ?? UUID(), today: .today())
        YearClock().generateTasks(in: &state, today: .today(), actorID: meID)
      } else {
        try state.stopTemplate(template.id, actorID: meID ?? UUID())
      }
    }
  }

  func complete(_ taskID: UUID) {
    guard let meID else { return }
    commit { try $0.complete(taskID, actorID: meID) }
  }

  func reopen(_ taskID: UUID) {
    guard let meID else { return }
    commit { try $0.reopen(taskID, actorID: meID) }
  }

  func take(_ taskID: UUID) {
    guard let meID else { return }
    commit { try $0.takeOpenTask(taskID, actorID: meID) }
  }

  func release(_ taskID: UUID) {
    guard let meID else { return }
    commit { try $0.releaseTask(taskID, actorID: meID) }
  }

  // MARK: Responsibility

  @discardableResult
  func requestTransfer(
    _ subject: TransferSubject, to receiverID: UUID, message: String?, returnDay: Day?, direct: Bool, steps: [TaskStep]? = nil
  ) -> Bool {
    guard let meID else { return false }
    return commit { state in
      // The steps travel with the request, so the receiver sees them before answering.
      if let steps, case let .task(id) = subject { try state.setSteps(steps, on: id) }
      try state.requestTransfer(subject, to: receiverID, actorID: meID, message: message, returnDay: returnDay, direct: direct)
    }
  }

  func acceptTransfer(_ requestID: UUID) {
    guard let meID else { return }
    commit { try $0.acceptTransfer(requestID, actorID: meID) }
  }

  func declineTransfer(_ requestID: UUID, reason: String? = nil) {
    guard let meID else { return }
    commit { try $0.declineTransfer(requestID, actorID: meID, reason: reason) }
  }

  func cancelTransfer(_ requestID: UUID) {
    guard let meID else { return }
    commit { try $0.cancelTransfer(requestID, actorID: meID) }
  }

  @discardableResult
  func askForHelp(on taskID: UUID, title: String, helperID: UUID?, day: Day?, message: String?, steps: [TaskStep]? = nil) -> Bool {
    guard let meID else { return false }
    return commit { try $0.askForHelp(on: taskID, title: title, helperID: helperID, day: day, actorID: meID, message: message, steps: steps) }
  }

  // MARK: Steps and follow-up

  func setSteps(_ steps: [TaskStep], on taskID: UUID) {
    commit { try $0.setSteps(steps, on: taskID) }
  }

  func setStep(_ stepID: UUID, done: Bool, on taskID: UUID) {
    guard let meID else { return }
    commit { try $0.setStep(stepID, done: done, on: taskID, actorID: meID) }
  }

  /// "Muistuta nyt": the other phone shows a reminder from Tasan! once it syncs.
  func nudge(_ taskID: UUID) {
    guard let meID else { return }
    commit { try $0.nudge(taskID, actorID: meID) }
  }

  // MARK: Family data

  func save(_ member: Member) { commit { $0.save(member) } }
  func save(_ area: Area) { commit { $0.save(area) } }
  func save(_ template: YearTemplate) { commit { $0.save(template) } }
  func save(_ family: Family) { commit { $0.save(family) } }

  func delete(_ member: Member) {
    commit { state in
      for var task in state.tasks where task.responsibleID == member.id || task.subjectMemberID == member.id {
        if task.responsibleID == member.id { task.responsibleID = nil }
        if task.subjectMemberID == member.id { task.subjectMemberID = nil }
        state.save(task)
      }
      if state.timetable(for: member.id) != nil { state.delete(Timetable.self, id: member.id) }
      state.delete(Member.self, id: member.id)
    }
  }

  func delete(_ template: YearTemplate) { commit { $0.delete(YearTemplate.self, id: template.id) } }
  func delete(_ area: Area) { commit { $0.delete(Area.self, id: area.id) } }

  /// Runs the year clock now, e.g. after templates or birthdays were edited.
  func refreshYearClock() {
    commit { state in
      YearClock().generateTasks(in: &state, today: .today(), actorID: meID)
    }
  }

  /// "Luo nyt": a coming year clock item becomes a task before its usual time.
  func createNow(_ occurrence: YearClock.Occurrence) {
    commit { YearClock.createTask(for: occurrence, in: &$0, today: .today(), actorID: meID) }
  }

  func saveMeeting(kind: MeetingKind, changes: [String]) {
    let participants = state.adults.map(\.id)
    commit { $0.save(MeetingRecord(kind: kind, participantIDs: participants, agreedChanges: changes)) }
  }

  // MARK: Homework

  /// This adult's homework from today on, soonest first.
  var myHomework: [Homework] {
    guard let meID else { return [] }
    return HomeworkRules.list(in: state, ownerID: meID, today: .today())
  }

  /// What the afternoon check would show now: due in the next two school days.
  var upcomingHomework: [Homework] {
    guard let meID else { return [] }
    return HomeworkRules.upcoming(in: state, ownerID: meID, after: .today())
  }

  /// A blank item for adding by hand: the last child, due on the next school day.
  func newHomework() -> Homework {
    let remembered = DeviceSettings.lastHomeworkChildID
    let child = state.children.first { $0.id == remembered } ?? state.children.first
    return Homework(childID: child?.id, ownerID: meID, text: "", dueDay: HomeworkRules.nextSchoolDay(after: .today()))
  }

  func saveHomework(_ items: [Homework]) {
    guard !items.isEmpty else { return }
    commit { state in
      for item in items { state.save(item) }
    }
  }

  // MARK: Timetables

  /// Saves the child's timetable; an empty one removes it.
  func saveTimetable(childID: UUID, lessons: [Lesson]) {
    if lessons.isEmpty {
      guard state.timetable(for: childID) != nil else { return }
      commit { $0.delete(Timetable.self, id: childID) }
      return
    }
    var timetable = state.timetable(for: childID) ?? Timetable(childID: childID)
    guard timetable.lessons != lessons else { return }
    timetable.lessons = lessons
    commit { $0.save(timetable) }
  }

  func toggleHomework(_ id: UUID) {
    guard var item = state.homework.first(where: { $0.id == id }) else { return }
    item.doneAt = item.isDone ? nil : Date()
    commit { $0.save(item) }
  }

  func deleteHomework(_ id: UUID) {
    commit { $0.delete(Homework.self, id: id) }
  }

  func openHomework(importing: Bool, helpFor itemID: UUID? = nil) {
    guard hasFamily else { return }
    selectedTab = .today
    isShowingHomework = true
    if importing { homeworkImportRequested = true }
    if let itemID, state.homework.contains(where: { $0.id == itemID }) { helpHomeworkID = itemID }
  }

  // MARK: Calendars

  func refreshMyEvents() async {
    let start = Calendar.finnish.startOfDay(for: Date()).addingTimeInterval(-7 * 86_400)
    myEvents = await calendars.myEvents(from: start, to: start.addingTimeInterval(70 * 86_400))
    guard let meID, hasFamily, calendars.appleEnabled || calendars.googleEnabled else { return }
    let busy = await calendars.busyRecord(for: meID, shareTitles: DeviceSettings.shareBusyTitles)
    if state.busy.first(where: { $0.id == meID })?.blocks != busy.blocks {
      commit { $0.save(busy) }
    }
  }

  func calendarSettingsChanged() {
    scheduleFollowUp(refreshBusy: true)
  }

  /// Takes edits made in the Tasan! calendar into this user's tasks, and new events there as new tasks.
  private func apply(_ outcome: CalendarSync.Outcome) {
    guard let meID, hasFamily, !outcome.isEmpty else { return }
    var adopted: [(CalendarSync.Outcome.Import, UUID)] = []
    commit { state in
      for edit in outcome.edits where state.task(edit.taskID)?.responsibleID == meID {
        state.applyCalendarEdit(taskID: edit.taskID, part: edit.part, snapshot: edit.snapshot)
      }
      for imported in outcome.imports {
        let task = state.importCalendarEvent(imported.snapshot, notes: imported.notes, responsibleID: meID)
        adopted.append((imported, task.id))
      }
    }
    for (imported, taskID) in adopted { calendars.adopt(imported, as: taskID) }
  }

  // MARK: Subscribed calendars

  /// Fetches the family's subscribed calendars and moves tasks made from them when the feed moved the event.
  func refreshSubscriptions(force: Bool = false) async {
    guard hasFamily else { return }
    await feeds.refresh(state.subscriptions, maxAge: force ? 0 : 3600)
    let start = Calendar.finnish.startOfDay(for: Date()).addingTimeInterval(-7 * 86_400)
    subscribedEvents = feeds.occurrences(for: state.subscriptions, from: start, to: start.addingTimeInterval(400 * 86_400))
    let changes = subscribedEvents.filter { id, occurrences in
      var draft = state
      return !draft.followSubscription(id, occurrences: occurrences).isEmpty
    }
    guard !changes.isEmpty else { return }
    commit { state in
      for (id, occurrences) in changes { state.followSubscription(id, occurrences: occurrences) }
    }
  }

  func save(_ subscription: CalendarSubscription) {
    commit { $0.save(subscription) }
    Task { await refreshSubscriptions(force: true) }
  }

  func delete(_ subscription: CalendarSubscription) {
    commit { $0.delete(CalendarSubscription.self, id: subscription.id) }
    feeds.forget(subscription.id)
    subscribedEvents[subscription.id] = nil
  }

  /// "Tee tehtäväksi": a task draft from a subscribed event, for the task editor.
  func taskDraft(from occurrence: CalendarOccurrence, in subscriptionID: UUID) -> FamilyTask? {
    guard let subscription = state.subscription(subscriptionID) else { return nil }
    return state.taskDraft(from: occurrence, in: subscription, fallbackResponsibleID: meID)
  }

  // MARK: Navigation

  func open(taskID: UUID) {
    selectedTab = .today
    openedTaskID = taskID
  }

  func handle(url: URL) {
    guard url.scheme == "tasan", url.host == "task", let id = UUID(uuidString: url.lastPathComponent) else { return }
    open(taskID: id)
  }
}

extension Day {
  /// Sorts undated tasks last.
  static let distant = Day(9999, 12, 31)
}
