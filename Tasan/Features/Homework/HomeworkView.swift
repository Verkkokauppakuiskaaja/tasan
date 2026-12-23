import SwiftUI
import TasanCore

/*
 * "Läksyt": the homework and exams on this adult's list, by due
 * day, with the afternoon check's setting. Items come in from a
 * screenshot or text of the school-home app (HomeworkImportView)
 * or are added by hand.
 */
struct HomeworkView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var editing: Homework?
  @State private var isAdding = false
  @State private var timetableChildID: UUID?

  var body: some View {
    @Bindable var model = model
    let today = Day.today()
    let items = model.myHomework
    let days = Array(Set(items.map(\.dueDay))).sorted()

    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
          TitleSection(
            title: String(localized: "Läksyt ja kokeet"),
            subtitle: String(localized: "Jaa kuvakaappaus tai viesti koulun ja kodin välisestä sovelluksesta Tasaniin, niin läksyt tulevat tälle listalle.")
          )

          ActionCard(
            title: String(localized: "Tuo läksyt"),
            subtitle: String(localized: "Kuvakaappauksesta, kuvasta tai kopioidusta tekstistä"),
            icon: "text.viewfinder",
            color: AppColor.primary
          ) { model.homeworkImportRequested = true }

          if items.isEmpty {
            EmptyState(
              systemImage: "books.vertical",
              title: String(localized: "Ei läksyjä listalla"),
              message: String(localized: "Tuodut läksyt ja kokeet näkyvät tässä palautuspäivän mukaan.")
            )
          }

          ForEach(days, id: \.self) { day in
            let dayItems = items.filter { $0.dueDay == day }
            SectionHeader(title: day.relativeText(today: today).firstUppercased, count: dayItems.filter { !$0.isDone }.count)
            Card {
              ForEach(dayItems) { item in
                HomeworkRow(item: item, onToggle: { model.toggleHomework(item.id) }, onOpen: { editing = item }, onHelp: { model.helpHomeworkID = item.id })
                if item.id != dayItems.last?.id { Divider() }
              }
            }
          }

          if !model.state.children.isEmpty {
            SectionHeader(
              title: String(localized: "Lukujärjestys"),
              subtitle: String(localized: "Läksy ilman palautuspäivää osuu seuraavalle saman aineen tunnille.")
            )
            Card {
              ForEach(model.state.children) { child in
                Button { timetableChildID = child.id } label: {
                  TimetableSummaryRow(child: child, timetable: model.state.timetable(for: child.id), today: today)
                }
                .buttonStyle(.plain)
                if child.id != model.state.children.last?.id { Divider() }
              }
            }
          }

          SectionHeader(title: String(localized: "Muistutus"))
          Card {
            Toggle("Iltapäivän läksymuistutus", isOn: $model.homeworkCheck.enabled)
              .font(AppTypography.headline)
            if model.homeworkCheck.enabled {
              DatePicker(
                "Kellonaika",
                selection: Binding(
                  get: { today.date(minutes: model.homeworkCheck.minutes) },
                  set: { date in
                    let parts = Calendar.finnish.dateComponents([.hour, .minute], from: date)
                    model.homeworkCheck.minutes = (parts.hour ?? 15) * 60 + (parts.minute ?? 0)
                  }
                ),
                displayedComponents: .hourAndMinute
              )
            }
            Text("Ilmoitus kertoo kahden seuraavan koulupäivän läksyt ja kokeet, perjantaina siis maanantain ja tiistain.")
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
            Divider()
            Picker("Koemuistutus", selection: $model.homeworkCheck.examLeadDays) {
              ForEach(HomeworkCheckSettings.examLeadChoices, id: \.self) { days in
                if days == 0 {
                  Text("Ei").tag(days)
                } else {
                  Text("\(days) päivää ennen").tag(days)
                }
              }
            }
            Text("Koemuistutus tulee samaan kellonaikaan, jotta kertaamisen ehtii aloittaa ajoissa.")
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Sulje") { dismiss() } }
        ToolbarItem(placement: .primaryAction) {
          Button { isAdding = true } label: { Label("Lisää läksy", systemImage: "plus") }
        }
      }
      .sheet(item: $editing) { item in
        HomeworkEditorView(item: item, onSave: { model.saveHomework([$0]) }, onDelete: { model.deleteHomework(item.id) })
      }
      .sheet(isPresented: $isAdding) {
        HomeworkEditorView(item: model.newHomework(), onSave: { model.saveHomework([$0]) }, onDelete: nil)
      }
      .sheet(item: Binding(get: { timetableChildID.map(IdentifiedID.init) }, set: { timetableChildID = $0?.id })) { item in
        TimetableView(childID: item.id)
      }
      .sheet(isPresented: $model.homeworkImportRequested) {
        HomeworkImportView()
      }
      .sheet(
        item: Binding(
          get: { model.helpHomeworkID.flatMap { id in model.state.homework.first { $0.id == id } } },
          set: { model.helpHomeworkID = $0?.id }
        )
      ) { item in
        HomeworkHelpView(item: item)
      }
    }
  }
}

/// A UUID as a sheet item.
struct IdentifiedID: Identifiable {
  let id: UUID
}

/// "Eetu · Huomenna 8.15–13.45: MA, ÄI, LI", or how to add a timetable.
struct TimetableSummaryRow: View {
  let child: Member
  let timetable: Timetable?
  let today: Day

  var body: some View {
    HStack(spacing: AppSpacing.sm) {
      MemberAvatar(member: child, size: 32)
      VStack(alignment: .leading, spacing: AppSpacing.xxs) {
        Text(child.name).font(AppTypography.headline).foregroundColor(AppColor.textPrimary)
        Text(summary)
          .font(AppTypography.caption)
          .foregroundColor(AppColor.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
      Image(systemName: "chevron.right").foregroundColor(AppColor.textSecondary)
    }
    .contentShape(Rectangle())
  }

  private var summary: String {
    guard let timetable, !timetable.lessons.isEmpty else {
      return String(localized: "Lisää lukujärjestys kuvasta")
    }
    // The next school day by the timetable: tomorrow, or Monday on a Friday.
    var day = today.adding(days: 1)
    for _ in 0..<7 where timetable.lessons(on: day).isEmpty { day = day.adding(days: 1) }
    let subjects = timetable.subjects(on: day).joined(separator: ", ")
    let when = day.relativeText(today: today).firstUppercased
    if let hours = timetable.schoolHours(on: day) {
      return "\(when) \(DateText.time(minutes: hours.start))–\(DateText.time(minutes: hours.end)): \(subjects)"
    }
    return "\(when): \(subjects)"
  }
}

struct HomeworkRow: View {
  @Environment(AppModel.self) private var model
  let item: Homework
  let onToggle: () -> Void
  let onOpen: () -> Void
  let onHelp: () -> Void

  var body: some View {
    let child = model.state.member(item.childID)
    HStack(alignment: .top, spacing: AppSpacing.sm) {
      Button(action: onToggle) {
        Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
          .font(.system(size: 24))
          .foregroundColor(item.isDone ? AppColor.success : AppColor.textSecondary)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(item.isDone ? Text("Merkitse tekemättömäksi") : Text("Merkitse tehdyksi"))

      Button(action: onOpen) {
        VStack(alignment: .leading, spacing: AppSpacing.xxs) {
          HStack(spacing: AppSpacing.xs) {
            if item.kind == .exam {
              Pill(text: String(localized: "Koe"), systemImage: "graduationcap.fill", color: AppColor.detail)
            }
            if let child {
              Text(child.name)
                .font(AppTypography.caption.weight(.semibold))
                .foregroundColor(AppColor.textSecondary)
            }
          }
          Text(item.displayText)
            .font(AppTypography.body)
            .foregroundColor(item.isDone ? AppColor.textSecondary : AppColor.textPrimary)
            .strikethrough(item.isDone)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      Button(action: onHelp) {
        Image(systemName: "sparkles")
          .font(.system(size: 18, weight: .semibold))
          .foregroundColor(AppColor.primary)
          .frame(width: 36, height: 36)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Läksyapu"))
    }
    .contextMenu {
      Button("Läksyapu", systemImage: "sparkles", action: onHelp)
    }
  }
}

/// Edit one homework item, or check one read from a screenshot before it is saved.
struct HomeworkEditorView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var item: Homework
  @State private var dueDate: Date
  let onSave: (Homework) -> Void
  let onDelete: (() -> Void)?

  init(item: Homework, onSave: @escaping (Homework) -> Void, onDelete: (() -> Void)?) {
    _item = State(initialValue: item)
    _dueDate = State(initialValue: item.dueDay.date(minutes: 12 * 60))
    self.onSave = onSave
    self.onDelete = onDelete
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker("Tyyppi", selection: $item.kind) {
            Text("Läksy").tag(HomeworkKind.homework)
            Text("Koe").tag(HomeworkKind.exam)
          }
          .pickerStyle(.segmented)
          Picker("Lapsi", selection: $item.childID) {
            Text("Ei valittu").tag(UUID?.none)
            ForEach(model.state.children) { Text($0.name).tag(UUID?.some($0.id)) }
          }
          TextField("Oppiaine", text: Binding(get: { item.subject ?? "" }, set: { item.subject = $0.isEmpty ? nil : $0 }))
          TextField("Mitä pitää tehdä", text: $item.text, axis: .vertical)
          DatePicker(item.kind == .exam ? "Kokeen päivä" : "Tehtävä viimeistään", selection: $dueDate, displayedComponents: .date)
        }
        if let onDelete {
          Section {
            Button("Poista", role: .destructive) {
              onDelete()
              dismiss()
            }
          }
        }
      }
      .navigationTitle(item.kind == .exam ? Text("Koe") : Text("Läksy"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Tallenna") {
            var saved = item
            saved.text = saved.text.trimmingCharacters(in: .whitespacesAndNewlines)
            saved.dueDay = Day(date: dueDate)
            onSave(saved)
            dismiss()
          }
          .disabled(item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
  }
}

// MARK: - Today card

/// On the Today screen: what is due in the next two school days, and the way into the list.
struct HomeworkCard: View {
  @Environment(AppModel.self) private var model
  let onOpen: () -> Void

  var body: some View {
    let upcoming = model.upcomingHomework
    Button(action: onOpen) {
      Card {
        HStack(spacing: AppSpacing.sm) {
          Image(systemName: "books.vertical.fill")
            .font(.system(size: 20, weight: .semibold))
            .foregroundColor(AppColor.primary)
          VStack(alignment: .leading, spacing: 2) {
            Text("Läksyt ja kokeet")
              .font(AppTypography.headline)
              .foregroundColor(AppColor.textPrimary)
            Group {
              if upcoming.isEmpty {
                Text("Ei mitään kahden seuraavan koulupäivän aikana")
              } else {
                Text("\(upcoming.count) seuraavan kahden koulupäivän aikana")
              }
            }
            .font(AppTypography.caption)
            .foregroundColor(AppColor.textSecondary)
          }
          Spacer()
          Image(systemName: "chevron.right").foregroundColor(AppColor.textSecondary)
        }
        ForEach(upcoming.prefix(3)) { item in
          Text(verbatim: "\(item.dueDay.relativeText().firstUppercased) · \(item.kind == .exam ? String(localized: "Koe: \(item.displayText)") : item.displayText)")
            .font(AppTypography.body)
            .foregroundColor(AppColor.textPrimary)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
        }
      }
    }
    .buttonStyle(.plain)
  }
}

// MARK: - Device settings

extension DeviceSettings {
  /// This phone's afternoon homework check. Each adult chooses their own, so it does not sync.
  static var homeworkCheck: HomeworkCheckSettings {
    get {
      UserDefaults.standard.data(forKey: "tasan.homeworkCheck")
        .flatMap { try? JSONDecoder().decode(HomeworkCheckSettings.self, from: $0) } ?? HomeworkCheckSettings()
    }
    set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "tasan.homeworkCheck") }
  }

  /// The child picked at the last import, so the next one starts there.
  static var lastHomeworkChildID: UUID? {
    get { UserDefaults.standard.string(forKey: "tasan.lastHomeworkChildID").flatMap(UUID.init(uuidString:)) }
    set { UserDefaults.standard.set(newValue?.uuidString, forKey: "tasan.lastHomeworkChildID") }
  }
}
