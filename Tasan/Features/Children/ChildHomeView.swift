import SwiftUI
import TasanCore

/*
 * The children's own view, on a child's phone: today's chores to
 * tick, homework and exams coming up, and the packing lists a
 * parent shared with them. Nothing here moves the adults' work.
 */
struct ChildHomeView: View {
  @Environment(AppModel.self) private var model
  @State private var isShowingSettings = false

  var body: some View {
    let agenda = model.childAgenda

    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
          header(agenda)
          choresSection(agenda.chores)
          homeworkSection(agenda.homework)
          listsSection(agenda.lists)
        }
      }
      .navigationDestination(for: ListRoute.self) { ChildListView(listID: $0.id) }
      .refreshable { await model.sync.syncNow() }
      .sheet(isPresented: $isShowingSettings) { ChildSettingsView() }
    }
  }

  private func header(_ agenda: ChildAgenda) -> some View {
    HStack(alignment: .top, spacing: AppSpacing.sm) {
      VStack(alignment: .leading, spacing: AppSpacing.xxs) {
        Wordmark(fontSize: 30)
        Text("Hei \(model.me?.name ?? "")!")
          .font(AppTypography.largeTitle)
          .foregroundColor(AppColor.textPrimary)
        Text(summary(agenda))
          .font(AppTypography.body)
          .foregroundColor(AppColor.textSecondary)
      }
      Spacer()
      CircleIconButton(systemName: "gearshape", accessibilityLabel: String(localized: "Asetukset")) { isShowingSettings = true }
    }
  }

  private func summary(_ agenda: ChildAgenda) -> String {
    if agenda.chores.isEmpty { return String(localized: "Ei kotitöitä tänään.") }
    if agenda.openChores == 0 { return String(localized: "Kaikki tämän päivän kotityöt tehty. Hienoa!") }
    return String(localized: "\(agenda.openChores) kotityötä tekemättä tänään.")
  }

  // MARK: Chores

  @ViewBuilder
  private func choresSection(_ chores: [ChoreOccurrence]) -> some View {
    SectionHeader(title: String(localized: "Kotityöt"), count: chores.filter { !$0.isDone }.count)
    if chores.isEmpty {
      EmptyState(systemImage: "house", title: String(localized: "Vapaapäivä"), message: String(localized: "Kun vanhempi antaa sinulle kotityön, se näkyy tässä."))
    } else {
      Card {
        ForEach(chores) { occurrence in
          ChoreTickRow(occurrence: occurrence) { model.toggle(occurrence) }
          if occurrence.id != chores.last?.id { Divider() }
        }
      }
    }
  }

  // MARK: Homework

  @ViewBuilder
  private func homeworkSection(_ items: [Homework]) -> some View {
    if !items.isEmpty {
      SectionHeader(title: String(localized: "Läksyt ja kokeet"), count: items.filter { !$0.isDone }.count)
      Card {
        ForEach(items) { item in
          Button {
            model.setHomeworkDone(item.id, !item.isDone)
          } label: {
            HStack(alignment: .top, spacing: AppSpacing.sm) {
              Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 26))
                .foregroundColor(item.isDone ? AppColor.success : AppColor.textSecondary)
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: AppSpacing.xs) {
                  Text(item.dueDay.relativeText().firstUppercased)
                    .font(AppTypography.caption)
                    .foregroundColor(AppColor.textSecondary)
                  if item.kind == .exam {
                    Pill(text: String(localized: "Koe"), systemImage: "graduationcap.fill", color: AppColor.detail)
                  }
                }
                Text(item.displayText)
                  .font(AppTypography.body)
                  .foregroundColor(item.isDone ? AppColor.textSecondary : AppColor.textPrimary)
                  .strikethrough(item.isDone)
                  .multilineTextAlignment(.leading)
              }
              Spacer()
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          if item.id != items.last?.id { Divider() }
        }
      }
    }
  }

  // MARK: Lists

  @ViewBuilder
  private func listsSection(_ lists: [FamilyList]) -> some View {
    if !lists.isEmpty {
      SectionHeader(title: String(localized: "Pakkauslistat"), count: nil)
      Card {
        ForEach(lists) { list in
          NavigationLink(value: ListRoute(id: list.id)) {
            let items = model.meID.map { model.state.items(in: list.id, visibleTo: $0) } ?? []
            let packed = items.filter(\.isChecked).count
            HStack(spacing: AppSpacing.sm) {
              ListIcon(symbolName: list.kind.symbolName, color: list.kind.color)
              VStack(alignment: .leading, spacing: 2) {
                Text(list.displayTitle)
                  .font(AppTypography.bodyMedium)
                  .foregroundColor(AppColor.textPrimary)
                Text(packed == items.count && !items.isEmpty ? String(localized: "Kaikki valmiina!") : String(localized: "\(packed)/\(items.count) valmiina"))
                  .font(AppTypography.caption)
                  .foregroundColor(packed == items.count && !items.isEmpty ? AppColor.success : AppColor.textSecondary)
              }
              Spacer()
              Image(systemName: "chevron.right").foregroundColor(AppColor.textSecondary)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          if list.id != lists.last?.id { Divider() }
        }
      }
    }
  }
}

/// One chore with a big tick, for the child's list.
struct ChoreTickRow: View {
  let occurrence: ChoreOccurrence
  let toggle: () -> Void

  var body: some View {
    Button(action: toggle) {
      HStack(alignment: .top, spacing: AppSpacing.sm) {
        Image(systemName: occurrence.isDone ? "checkmark.circle.fill" : "circle")
          .font(.system(size: 30))
          .foregroundColor(occurrence.isDone ? AppColor.success : AppColor.textSecondary)
        VStack(alignment: .leading, spacing: 2) {
          Text(occurrence.chore.title)
            .font(AppTypography.headline)
            .foregroundColor(occurrence.isDone ? AppColor.textSecondary : AppColor.textPrimary)
            .strikethrough(occurrence.isDone)
            .multilineTextAlignment(.leading)
          if let notes = occurrence.chore.notes, !notes.isEmpty {
            Text(notes)
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
              .multilineTextAlignment(.leading)
          }
          if occurrence.isLate {
            Text("Jäi tekemättä \(DateText.dayMonth(occurrence.day))")
              .font(.caption.weight(.semibold))
              .foregroundColor(AppColor.detail)
          } else if let minutes = occurrence.chore.remindMinutes, !occurrence.isDone {
            Label(DateText.time(minutes: minutes), systemImage: "bell.fill")
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
          }
        }
        Spacer()
      }
      .padding(.vertical, AppSpacing.xxs)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .sensoryFeedback(.success, trigger: occurrence.isDone) { _, done in done }
  }
}

/// A packing list on the child's phone: tick what is packed. Only shared items and the child's own show.
struct ChildListView: View {
  @Environment(AppModel.self) private var model
  let listID: UUID

  var body: some View {
    let list = model.state.list(listID)
    let items = model.meID.map { model.state.items(in: listID, visibleTo: $0) } ?? []
    let packed = items.filter(\.isChecked).count

    Screen {
      VStack(alignment: .leading, spacing: AppSpacing.md) {
        if !items.isEmpty {
          VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text(packed == items.count ? String(localized: "Kaikki valmiina!") : String(localized: "\(packed)/\(items.count) valmiina"))
              .font(AppTypography.headline)
              .foregroundColor(packed == items.count ? AppColor.success : AppColor.textPrimary)
            ProgressView(value: Double(packed), total: Double(max(items.count, 1)))
              .tint(AppColor.success)
          }
          Card {
            ForEach(items) { item in
              ItemRow(item: item) { model.toggle(item) }
              if item.id != items.last?.id { Divider() }
            }
          }
        } else {
          EmptyState(systemImage: "bag", title: String(localized: "Lista on tyhjä"), message: String(localized: "Vanhempi lisää listalle tavarat."))
        }
      }
    }
    .navigationTitle(list?.displayTitle ?? "")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// The few settings a child needs: reminders and leaving the family.
struct ChildSettingsView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var isConfirmingLeave = false

  var body: some View {
    @Bindable var model = model
    NavigationStack {
      Form {
        Section {
          Button("Salli muistutukset") {
            Task { _ = await model.notifications.requestAuthorization() }
          }
          Toggle("Läksymuistutus iltapäivällä", isOn: $model.homeworkCheck.enabled)
          if model.homeworkCheck.enabled {
            DatePicker(
              "Kello",
              selection: Binding(
                get: { Day.today().date(minutes: model.homeworkCheck.minutes) },
                set: {
                  let parts = Calendar.finnish.dateComponents([.hour, .minute], from: $0)
                  model.homeworkCheck.minutes = (parts.hour ?? 15) * 60 + (parts.minute ?? 0)
                }
              ),
              displayedComponents: .hourAndMinute
            )
          }
        } header: {
          Text("Muistutukset")
        } footer: {
          Text("Kotitöistä tulee muistutus siihen aikaan, jonka vanhempi valitsi.")
        }
        Section {
          Button("Poistu perheestä", role: .destructive) { isConfirmingLeave = true }
        } footer: {
          Text(verbatim: "Tasan! \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
        }
      }
      .navigationTitle("Asetukset")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Valmis") { dismiss() } }
      }
      .confirmationDialog("Oletko varma?", isPresented: $isConfirmingLeave, titleVisibility: .visible) {
        Button("Poistu", role: .destructive) {
          Task {
            await model.leaveFamily()
            dismiss()
          }
        }
      } message: {
        Text("Tiedot poistuvat tästä puhelimesta. Voit liittyä uudelleen kutsulla.")
      }
    }
  }
}
