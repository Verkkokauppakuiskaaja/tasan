import SwiftUI
import TasanCore

extension ChoreRepeat {
  var title: String {
    switch self {
    case .once: return String(localized: "Kerran")
    case .daily: return String(localized: "Joka päivä")
    case .weekly: return String(localized: "Joka viikko")
    }
  }

  /// The chosen weekdays in plain words: "Joka sunnuntai", "Joka maanantai ja torstai", "Arkipäivisin".
  static func weekdaysText(_ weekdays: [Int]) -> String {
    let days = Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
    switch days {
    case []: return String(localized: "Valitse vähintään yksi päivä")
    case Array(1...7): return ChoreRepeat.daily.title
    case Array(1...5): return String(localized: "Arkipäivisin")
    case [6, 7]: return String(localized: "Viikonloppuisin")
    default:
      let formatter = ListFormatter()
      formatter.locale = Locale(identifier: AppLanguage.current)
      let names = days.map { DateText.weekdayName($0) }
      let list = formatter.string(from: names) ?? names.joined(separator: ", ")
      return String(localized: "Joka \(list)")
    }
  }
}

extension Chore {
  /// "Joka päivä", "ma, to" or "pe 15.1.", with the reminder time.
  var scheduleText: String {
    let when: String
    switch repeatRule {
    case .once: when = DateText.weekdayDayMonth(day)
    case .daily: when = ChoreRepeat.daily.title
    case .weekly: when = ChoreRepeat.weekdaysText(weekdays)
    }
    guard let remindMinutes else { return when }
    return "\(when) · \(DateText.time(minutes: remindMinutes))"
  }
}

extension FamilyTask {
  /// "Joka päivä", "Joka sunnuntai"; nil when the task does not repeat.
  var repeatText: String? {
    switch repeatRule ?? .once {
    case .once: return nil
    case .daily: return ChoreRepeat.daily.title
    case .weekly: return ChoreRepeat.weekdaysText(repeatWeekdays ?? [])
    }
  }
}

/// On the Lists tab: the children's chores and how this week has gone.
struct ChoresCard: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    let children = model.state.children
    NavigationLink {
      ChoresView()
    } label: {
      HStack(alignment: .top, spacing: AppSpacing.sm) {
        Image(systemName: "house.fill")
          .font(.system(size: 20, weight: .semibold))
          .foregroundColor(.white)
          .frame(width: 44, height: 44)
          .background(Circle().fill(AppColor.detail))
        VStack(alignment: .leading, spacing: AppSpacing.xxs) {
          Text("Lasten kotityöt")
            .font(AppTypography.headline)
            .foregroundColor(AppColor.textPrimary)
          if model.state.chores.isEmpty {
            Text("Anna lapsille kotitöitä. Ne näkyvät lapsen omassa näkymässä.")
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
              .multilineTextAlignment(.leading)
          } else {
            Text(children.map { child in
              let week = model.state.choreWeek(for: child.id, today: .today())
              return "\(child.name) \(week.done)/\(week.total)"
            }.joined(separator: " · "))
            .font(AppTypography.caption)
            .foregroundColor(AppColor.textSecondary)
          }
        }
        Spacer()
        Image(systemName: "chevron.right")
          .font(.footnote.weight(.semibold))
          .foregroundColor(AppColor.textSecondary)
          .padding(.top, AppSpacing.xs)
      }
      .padding(AppSpacing.md)
      .background(
        RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
          .fill(AppColor.card)
          .appShadow(AppShadow.small)
      )
    }
    .buttonStyle(.plain)
  }
}

/// The parents' chore list: per child, today's ticks and this week's count; add, edit, pause and remove.
struct ChoresView: View {
  @Environment(AppModel.self) private var model
  @State private var editing: Chore?

  var body: some View {
    let state = model.state
    let today = Day.today()

    Screen {
      VStack(alignment: .leading, spacing: AppSpacing.md) {
        Text("Kotityöt näkyvät lapsen omassa Tasan!-näkymässä, ja lapsi merkitsee ne itse tehdyiksi. Kutsu lapsi asetuksista lapsen kohdalta.")
          .font(AppTypography.caption)
          .foregroundColor(AppColor.textSecondary)

        if state.children.isEmpty {
          EmptyState(systemImage: "person.2", title: String(localized: "Ei lapsia"), message: String(localized: "Lisää lapsi asetuksista."))
        }

        ForEach(state.children) { child in
          let chores = state.chores.filter { $0.isAssigned(to: child.id) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
          let week = state.choreWeek(for: child.id, today: today)
          HStack(spacing: AppSpacing.xs) {
            MemberAvatar(member: child, size: 26)
            Text(child.name).font(AppTypography.headline)
            Spacer()
            if week.total > 0 {
              Text("Tällä viikolla \(week.done)/\(week.total)")
                .font(AppTypography.caption)
                .foregroundColor(AppColor.textSecondary)
            }
          }
          .padding(.top, AppSpacing.xs)
          if child.cloudUserID == nil {
            Text("\(child.name) ei ole vielä liittynyt omalla puhelimellaan.")
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
          }
          if chores.isEmpty {
            Text("Ei kotitöitä.")
              .font(AppTypography.body)
              .foregroundColor(AppColor.textSecondary)
          } else {
            Card {
              ForEach(chores) { chore in
                Button { editing = chore } label: { row(chore, child: child, today: today) }
                  .buttonStyle(.plain)
                  .contextMenu {
                    Button(chore.paused ? LocalizedStringKey("Jatka") : LocalizedStringKey("Tauko"), systemImage: chore.paused ? "play" : "pause") {
                      model.setChorePaused(chore.id, !chore.paused)
                    }
                    Button("Poista", systemImage: "trash", role: .destructive) { model.deleteChore(chore.id) }
                  }
                if chore.id != chores.last?.id { Divider() }
              }
            }
          }
        }
      }
    }
    .navigationTitle(Text("Lasten kotityöt"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      Button {
        editing = Chore(title: "", assigneeIDs: state.children.count == 1 ? state.children.map(\.id) : [], day: today)
      } label: {
        Image(systemName: "plus")
      }
      .accessibilityLabel(String(localized: "Uusi kotityö"))
      .disabled(state.children.isEmpty)
    }
    .sheet(item: $editing) { ChoreEditorView(chore: $0, isNew: model.state.chore($0.id) == nil) }
  }

  private func row(_ chore: Chore, child: Member, today: Day) -> some View {
    let occursToday = chore.occurs(on: today)
    let done = model.state.isChoreDone(chore.id, by: child.id, on: chore.repeatRule == .once ? chore.day : today)
    return HStack(spacing: AppSpacing.sm) {
      Image(systemName: done ? "checkmark.circle.fill" : (occursToday || chore.repeatRule == .once ? "circle" : "circle.dotted"))
        .font(.system(size: 22))
        .foregroundColor(done ? AppColor.success : AppColor.textSecondary)
      VStack(alignment: .leading, spacing: 2) {
        Text(chore.title)
          .font(AppTypography.body)
          .foregroundColor(chore.paused ? AppColor.textSecondary : AppColor.textPrimary)
        Text(chore.paused ? String(localized: "Tauolla") : chore.scheduleText)
          .font(AppTypography.caption)
          .foregroundColor(AppColor.textSecondary)
      }
      Spacer()
      if chore.assigneeIDs.count > 1 {
        Image(systemName: "person.2.fill")
          .font(.caption)
          .foregroundColor(AppColor.textSecondary)
          .accessibilityLabel(String(localized: "Usealle lapselle"))
      }
    }
    .contentShape(Rectangle())
  }
}

/// New or edited chore: what, for whom, how often and when to remind.
struct ChoreEditorView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var chore: Chore
  @State private var reminds: Bool
  @State private var isConfirmingDelete = false
  let isNew: Bool

  init(chore: Chore, isNew: Bool) {
    self.isNew = isNew
    _chore = State(initialValue: chore)
    _reminds = State(initialValue: chore.remindMinutes != nil)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("esim. Vie roskat", text: $chore.title)
          TextField("Ohje lapselle (valinnainen)", text: Binding(get: { chore.notes ?? "" }, set: { chore.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
        }

        Section {
          ForEach(model.state.children) { child in
            Toggle(isOn: Binding(
              get: { chore.assigneeIDs.contains(child.id) },
              set: { on in
                chore.assigneeIDs.removeAll { $0 == child.id }
                if on { chore.assigneeIDs.append(child.id) }
              }
            )) {
              HStack(spacing: AppSpacing.xs) {
                MemberAvatar(member: child, size: 24)
                Text(child.name)
              }
            }
          }
        } header: {
          Text("Kenelle")
        } footer: {
          if chore.assigneeIDs.count > 1 {
            Text("Jokainen valittu lapsi tekee ja merkitsee tämän omanaan.")
          }
        }

        Section("Milloin") {
          Picker("Toistuu", selection: $chore.repeatRule) {
            ForEach(ChoreRepeat.allCases, id: \.self) { Text($0.title).tag($0) }
          }
          if chore.repeatRule == .weekly {
            WeekdayPicker(selection: $chore.weekdays)
            Label(ChoreRepeat.weekdaysText(chore.weekdays), systemImage: "repeat")
              .font(AppTypography.headline)
              .foregroundColor(chore.weekdays.isEmpty ? AppColor.textSecondary : AppColor.primary)
          }
          DatePicker(
            chore.repeatRule == .once ? String(localized: "Päivä") : String(localized: "Alkaen"),
            selection: Binding(get: { chore.day.date() }, set: { chore.day = Day(date: $0) }),
            displayedComponents: .date
          )
          Toggle("Muistutus lapsen puhelimeen", isOn: $reminds)
          if reminds {
            DatePicker(
              "Kello",
              selection: Binding(
                get: { Day.today().date(minutes: chore.remindMinutes ?? 18 * 60) },
                set: {
                  let parts = Calendar.finnish.dateComponents([.hour, .minute], from: $0)
                  chore.remindMinutes = (parts.hour ?? 18) * 60 + (parts.minute ?? 0)
                }
              ),
              displayedComponents: .hourAndMinute
            )
          }
        }

        if !isNew {
          Section {
            Toggle("Tauolla", isOn: $chore.paused)
            Button("Poista kotityö", role: .destructive) { isConfirmingDelete = true }
          } footer: {
            Text("Tauolla oleva kotityö ei näy lapselle, mutta pysyy tallessa.")
          }
        }
      }
      .navigationTitle(isNew ? String(localized: "Uusi kotityö") : chore.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Tallenna") {
            if reminds, chore.remindMinutes == nil { chore.remindMinutes = 18 * 60 }
            if !reminds { chore.remindMinutes = nil }
            if model.saveChore(chore) { dismiss() }
          }
          .disabled(chore.title.trimmingCharacters(in: .whitespaces).isEmpty || chore.assigneeIDs.isEmpty)
        }
      }
      .confirmationDialog("Poistetaanko \(chore.title)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
        Button("Poista", role: .destructive) {
          model.deleteChore(chore.id)
          dismiss()
        }
      }
      .onChange(of: chore.repeatRule) { _, rule in
        if rule == .weekly, chore.weekdays.isEmpty { chore.weekdays = [chore.day.isoWeekday()] }
      }
    }
  }
}

/// Seven round buttons, Monday first.
struct WeekdayPicker: View {
  @Binding var selection: [Int]

  var body: some View {
    HStack(spacing: AppSpacing.xs) {
      ForEach(1...7, id: \.self) { weekday in
        let on = selection.contains(weekday)
        Button {
          if on { selection.removeAll { $0 == weekday } } else { selection.append(weekday) }
        } label: {
          Text(DateText.weekdayShortName(weekday).prefix(2).capitalized)
            .font(.footnote.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 36)
            .foregroundColor(on ? .white : AppColor.textPrimary)
            .background(Circle().fill(on ? AppColor.primary : AppColor.card))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(DateText.weekdayName(weekday))
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
  }
}

/// One switch per child, for sharing a list to the children's view.
struct ChildShareToggles: View {
  @Environment(AppModel.self) private var model
  @Binding var selection: [UUID]

  var body: some View {
    ForEach(model.state.children) { child in
      Toggle(isOn: Binding(
        get: { selection.contains(child.id) },
        set: { on in
          selection.removeAll { $0 == child.id }
          if on { selection.append(child.id) }
        }
      )) {
        HStack(spacing: AppSpacing.xs) {
          MemberAvatar(member: child, size: 24)
          Text(child.name)
        }
      }
    }
  }
}


/// On the parents' Today view: chores a child has left undone past their time. The child saw them first.
struct ChoreAlertSection: View {
  @Environment(AppModel.self) private var model
  let items: [ChoreEscalation]

  var body: some View {
    let state = model.state
    SectionHeader(title: String(localized: "Lapsilta jäi tekemättä"), subtitle: String(localized: "Lapsi näki nämä ensin omalla puhelimellaan"))
    Card {
      ForEach(items) { item in
        HStack(alignment: .top, spacing: AppSpacing.sm) {
          MemberAvatar(member: state.member(item.occurrence.memberID), size: 34)
          VStack(alignment: .leading, spacing: AppSpacing.xxs) {
            Text(item.occurrence.chore.title)
              .font(AppTypography.bodyMedium)
              .foregroundColor(AppColor.textPrimary)
              .multilineTextAlignment(.leading)
            Text(verbatim: "\(state.member(item.occurrence.memberID)?.name ?? "") · \(item.occurrence.day.relativeText())")
              .font(AppTypography.caption)
              .foregroundColor(AppColor.detail)
          }
          Spacer(minLength: 0)
          Button {
            model.toggle(item.occurrence)
          } label: {
            Image(systemName: "checkmark.circle")
              .font(.system(size: 26))
              .foregroundColor(AppColor.success)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text("Merkitse tehdyksi"))
        }
        .padding(.vertical, AppSpacing.xxs)
        if item.id != items.last?.id { Divider() }
      }
    }
  }
}
