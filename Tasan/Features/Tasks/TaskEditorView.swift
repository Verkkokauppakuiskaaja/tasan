import SwiftUI
import TasanCore

/// Create or edit a task: title, area, responsible, event day, preparation day, reminder.
struct TaskEditorView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  private let original: FamilyTask?
  private var source: TaskSource
  /// A new task prefilled elsewhere, e.g. from a subscribed calendar event.
  private var isDraft = false
  /// Called after saving, e.g. to tick the item off a list of things found in a photo.
  private var savedAction: (() -> Void)?

  @State private var title: String
  @State private var areaID: UUID?
  @State private var isAddingArea = false
  /// The "Uusi osa-alue…" row in the area menu; never stored.
  private static let newAreaTag = UUID(uuidString: "00000000-0000-0000-0000-00000000A4EA")!
  @State private var responsibleID: UUID?
  @State private var subjectIDs: [UUID] = []
  @State private var hasEvent: Bool
  @State private var eventDate: Date
  @State private var hasTime: Bool
  @State private var durationMinutes: Int
  @State private var hasPrep: Bool
  @State private var prepDate: Date
  @State private var hasCustomReminder: Bool
  @State private var reminder: Date
  @State private var location: String
  @State private var notes: String
  @State private var didSetResponsible = false
  @State private var repeatRule: ChoreRepeat = .once
  @State private var repeatWeekdays: [Int] = []

  /// `displayTitle`/`displayNotes`: a year clock task opens in the current language; saving unchanged text keeps the stored Finnish.
  init(task: FamilyTask?, displayTitle: String? = nil, displayNotes: String? = nil) {
    original = task
    source = task?.source ?? .manual
    let calendar = Calendar.finnish
    let event = task?.eventDay.map { day in task?.eventMinutes.map { day.date(minutes: $0) } ?? day.date(minutes: 12 * 60) }
      ?? calendar.date(byAdding: .day, value: 7, to: Date())!
    _title = State(initialValue: displayTitle ?? task?.title ?? "")
    _areaID = State(initialValue: task?.areaID)
    _responsibleID = State(initialValue: task?.responsibleID)
    _subjectIDs = State(initialValue: task?.subjectIDs ?? [])
    _hasEvent = State(initialValue: task == nil || task?.eventDay != nil)
    _eventDate = State(initialValue: event)
    _hasTime = State(initialValue: task?.eventMinutes != nil)
    _durationMinutes = State(initialValue: task?.eventDurationMinutes ?? 60)
    _hasPrep = State(initialValue: task?.prepDay != nil && task?.prepDay != task?.eventDay)
    _prepDate = State(initialValue: task?.prepDay?.date() ?? calendar.date(byAdding: .day, value: -3, to: event)!)
    _hasCustomReminder = State(initialValue: task?.reminder != nil)
    _reminder = State(initialValue: task?.reminderDate() ?? event)
    _location = State(initialValue: task?.location ?? "")
    _notes = State(initialValue: displayNotes ?? task?.notes ?? "")
    _didSetResponsible = State(initialValue: task != nil)
    _repeatRule = State(initialValue: task?.repeatRule ?? .once)
    _repeatWeekdays = State(initialValue: task?.repeatWeekdays ?? [])
  }

  /// A new task prefilled from a subscribed calendar ("Tee tehtäväksi"); it keeps its link to the feed.
  init(draft: FamilyTask) {
    self.init(task: draft)
    isDraft = true
  }

  /// Prefilled from a photo ("Kuvasta tapahtumaksi") or a spoken note.
  init(imported: ImportedEvent, areaID: UUID?, prepLeadDays: Int, people: CapturedPeople = CapturedPeople()) {
    self.init(task: nil)
    source = imported.fromPhoto ? .image : .manual
    applyPeople(people)
    let start = imported.start ?? Calendar.finnish.date(byAdding: .day, value: 7, to: Date())!
    _title = State(initialValue: imported.title)
    _areaID = State(initialValue: areaID)
    _eventDate = State(initialValue: start)
    _hasTime = State(initialValue: !imported.isAllDay && imported.start != nil)
    if let end = imported.end, let begin = imported.start, end > begin {
      _durationMinutes = State(initialValue: Int(end.timeIntervalSince(begin) / 60))
    }
    _hasPrep = State(initialValue: prepLeadDays > 0)
    _prepDate = State(initialValue: Calendar.finnish.date(byAdding: .day, value: -prepLeadDays, to: start)!)
    _location = State(initialValue: imported.location ?? "")
    let preparation = imported.preparation.map { String(localized: "Valmistele: \($0)") }
    _notes = State(initialValue: [preparation, imported.notes].compactMap { $0 }.joined(separator: "\n"))
  }

  /// A to-do from a photo or a spoken note ("Kuvasta tehtävä", "Sano se"): its deadline is the task's day.
  init(importedTask: ImportedTask, areaID: UUID?, people: CapturedPeople = CapturedPeople()) {
    self.init(task: nil)
    source = importedTask.fromPhoto ? .image : .manual
    applyPeople(people)
    _title = State(initialValue: importedTask.title)
    _areaID = State(initialValue: areaID)
    _hasEvent = State(initialValue: importedTask.dueDay != nil)
    if let due = importedTask.dueDay {
      _eventDate = State(initialValue: due.date(minutes: importedTask.dueMinutes ?? 12 * 60))
    }
    _hasTime = State(initialValue: importedTask.dueMinutes != nil)
    _hasPrep = State(initialValue: false)
    _notes = State(initialValue: importedTask.notes ?? "")
  }

  private mutating func applyPeople(_ people: CapturedPeople) {
    if let responsible = people.responsibleID {
      _responsibleID = State(initialValue: responsible)
      _didSetResponsible = State(initialValue: true)
    }
    if let subject = people.subjectID {
      _subjectIDs = State(initialValue: [subject])
    }
  }

  func onSaved(_ action: @escaping () -> Void) -> TaskEditorView {
    var copy = self
    copy.savedAction = action
    return copy
  }

  var body: some View {
    let state = model.state
    NavigationStack {
      Form {
        Section {
          TextField("Otsikko, esim. Osta lahja Eetun synttäreille", text: $title, axis: .vertical)
            .font(AppTypography.headline)
          Picker("Osa-alue", selection: Binding(
            get: { areaID },
            set: { picked in
              if picked == Self.newAreaTag { isAddingArea = true } else { areaID = picked }
            }
          )) {
            Text("Ei osa-aluetta").tag(UUID?.none)
            ForEach(state.areas.filter(\.enabled)) { area in
              Label(area.displayName, systemImage: area.kind.symbolName).tag(UUID?.some(area.id))
            }
            Label("Uusi osa-alue…", systemImage: "plus").tag(UUID?.some(Self.newAreaTag))
          }
          .sheet(isPresented: $isAddingArea) {
            AreaEditorView(onSaved: { areaID = $0 })
          }
          .onChange(of: areaID) { _, newArea in
            // New tasks go to the area owner unless someone was picked by hand.
            if !didSetResponsible, let owner = state.area(newArea)?.ownerID { responsibleID = owner }
          }
          Picker("Vastuuhenkilö", selection: Binding(get: { responsibleID }, set: { responsibleID = $0; didSetResponsible = true })) {
            Text("Avoin, kuka tahansa voi ottaa").tag(UUID?.none)
            ForEach(state.responsibleCandidates) { member in
              Text(member.name).tag(UUID?.some(member.id))
            }
          }
          if !state.children.isEmpty {
            NavigationLink {
              SubjectPicker(selection: $subjectIDs)
            } label: {
              LabeledContent("Koskee") {
                let names = subjectIDs.compactMap { state.member($0)?.name }
                Text(names.isEmpty ? String(localized: "Koko perhettä") : DateText.list(names))
              }
            }
          }
        }

        Section("Tapahtuma") {
          Toggle("Tapahtumalla on päivä", isOn: $hasEvent)
          if hasEvent {
            DatePicker("Päivä", selection: $eventDate, displayedComponents: .date)
            Toggle("Kellonaika", isOn: $hasTime)
            if hasTime {
              DatePicker("Alkaa", selection: $eventDate, displayedComponents: .hourAndMinute)
              Stepper("Kesto \(durationText)", value: $durationMinutes, in: 15...600, step: 15)
            }
            TextField("Paikka", text: $location)
          }
        }

        if original?.parentTaskID == nil {
          Section {
            Picker("Toistuu", selection: $repeatRule) {
              ForEach(ChoreRepeat.allCases, id: \.self) { rule in
                Text(rule == .once ? String(localized: "Ei toistu") : rule.title).tag(rule)
              }
            }
            if repeatRule == .weekly {
              WeekdayPicker(selection: $repeatWeekdays)
              Label(ChoreRepeat.weekdaysText(repeatWeekdays), systemImage: "repeat")
                .font(AppTypography.headline)
                .foregroundColor(repeatWeekdays.isEmpty ? AppColor.textSecondary : AppColor.primary)
            }
          } header: {
            Text("Toisto")
          } footer: {
            if repeatRule != .once {
              Text("Kun merkitset tehtävän tehdyksi, seuraava kerta ilmestyy listalle.")
            }
          }
          .onChange(of: repeatRule) { _, rule in
            if rule == .weekly, repeatWeekdays.isEmpty {
              repeatWeekdays = [Day(date: hasEvent ? eventDate : Date()).isoWeekday()]
            }
          }
        }

        Section {
          Toggle("Erillinen valmistelupäivä", isOn: $hasPrep)
          if hasPrep {
            DatePicker("Valmistelu", selection: $prepDate, in: ...eventDate, displayedComponents: .date)
          }
          Toggle("Oma muistutusaika", isOn: $hasCustomReminder)
          if hasCustomReminder {
            DatePicker("Muistutus", selection: $reminder)
          }
        } header: {
          Text("Valmistelu ja muistutus")
        } footer: {
          Text("Valmistelu näkyy kalenterissa omana merkintänään. Ilman omaa aikaa muistutus tulee valmistelupäivänä klo 9.")
        }

        Section("Muistiinpanot") {
          TextField("Lisätiedot", text: $notes, axis: .vertical)
            .lineLimit(3...8)
        }
      }
      .scrollContentBackground(.hidden)
      .background(AppColor.background)
      .navigationTitle(original == nil || isDraft ? Text("Uusi tehtävä") : Text("Muokkaa"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Tallenna") { save() }
            .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (repeatRule == .weekly && repeatWeekdays.isEmpty))
        }
      }
      .onAppear {
        if original == nil, !didSetResponsible {
          responsibleID = state.area(areaID)?.ownerID ?? model.meID
        }
      }
    }
  }

  private var durationText: String {
    let formatter = DateComponentsFormatter()
    formatter.unitsStyle = .abbreviated
    formatter.allowedUnits = [.hour, .minute]
    return formatter.string(from: TimeInterval(durationMinutes * 60)) ?? "\(durationMinutes) min"
  }

  private func save() {
    let calendar = Calendar.finnish
    var task = original ?? FamilyTask(title: "", source: source)
    let newTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    // Unchanged translated text keeps the stored Finnish, so the other phone still shows it in its own language.
    if let original, newTitle == model.state.displayTitle(of: original) {
      task.title = original.title
    } else {
      task.title = newTitle
    }
    task.areaID = areaID
    task.responsibleID = responsibleID
    task.subjectIDs = subjectIDs
    if hasEvent {
      task.eventDay = Day(date: eventDate, calendar: calendar)
      let parts = calendar.dateComponents([.hour, .minute], from: eventDate)
      task.eventMinutes = hasTime ? (parts.hour ?? 0) * 60 + (parts.minute ?? 0) : nil
      task.eventDurationMinutes = hasTime ? durationMinutes : nil
      task.location = location.isEmpty ? nil : location
    } else {
      task.eventDay = nil
      task.eventMinutes = nil
      task.eventDurationMinutes = nil
      task.location = nil
    }
    task.prepDay = hasPrep ? Day(date: prepDate, calendar: calendar) : nil
    task.reminder = hasCustomReminder ? reminder : nil
    task.repeatRule = repeatRule == .once ? nil : repeatRule
    task.repeatWeekdays = repeatRule == .weekly ? repeatWeekdays.sorted() : nil
    // A weekly task starts on its first chosen weekday: the days move forward to it.
    if repeatRule == .weekly, !repeatWeekdays.isEmpty, let start = task.eventDay ?? task.prepDay,
      let shift = (0..<7).first(where: { repeatWeekdays.contains(start.adding(days: $0).isoWeekday()) }), shift > 0
    {
      task.eventDay = task.eventDay?.adding(days: shift)
      task.prepDay = task.prepDay?.adding(days: shift)
      task.reminder = task.reminder.flatMap { calendar.date(byAdding: .day, value: shift, to: $0) }
    }
    if let original, notes == (model.state.displayNotes(of: original) ?? "") {
      task.notes = original.notes
    } else {
      task.notes = notes.isEmpty ? nil : notes
    }

    // Changing the responsible person here is a transfer; that goes through approval.
    if let original, !isDraft, original.responsibleID != task.responsibleID, let receiver = task.responsibleID, receiver != model.meID {
      task.responsibleID = original.responsibleID
      model.save(task, isNew: false)
      model.requestTransfer(.task(task.id), to: receiver, message: nil, returnDay: nil, direct: model.state.mayTransferDirectly(actorID: model.meID ?? UUID()))
    } else {
      model.save(task, isNew: original == nil || isDraft)
    }
    savedAction?()
    dismiss()
  }
}

/// "Koskee": the whole family, or one or more children ticked one by one.
struct SubjectPicker: View {
  @Environment(AppModel.self) private var model
  @Binding var selection: [UUID]

  var body: some View {
    Form {
      Section {
        row(String(localized: "Koko perhettä"), on: selection.isEmpty) { selection = [] }
        ForEach(model.state.children) { child in
          row(child.name, member: child, on: selection.contains(child.id)) {
            if selection.contains(child.id) { selection.removeAll { $0 == child.id } } else { selection.append(child.id) }
          }
        }
      } footer: {
        Text("Valitse yksi tai useampi lapsi. Tehtävä on yksi yhteinen, ja vastuuhenkilö merkitsee sen tehdyksi.")
      }
    }
    .navigationTitle("Koskee")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func row(_ title: String, member: Member? = nil, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: AppSpacing.xs) {
        if let member { MemberAvatar(member: member, size: 24) }
        Text(title).foregroundColor(AppColor.textPrimary)
        Spacer()
        if on { Image(systemName: "checkmark").foregroundColor(AppColor.primary) }
      }
    }
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

