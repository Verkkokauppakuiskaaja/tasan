import SwiftUI
import TasanCore

/*
 * "Perhepalaveri": the app prepares the agenda, the adults go
 * through it together (on one phone or both) and act on the spot:
 * take open tasks, move responsibilities, mark things done. At
 * the end the app shows what was agreed and saves it.
 */
struct MeetingView: View {
  @Environment(AppModel.self) private var model
  @State private var kind: MeetingKind = .weekly
  @State private var log: MeetingChangeLog?
  @State private var summary: [String]?
  @State private var transferring: UUID?
  @State private var grouping: Grouping = .adults
  @State private var focus: PersonWeek?
  /// Children already gone through in this meeting, so nobody is skipped.
  @State private var told: Set<String> = []

  private enum Grouping { case adults, children }

  var body: some View {
    let state = model.state
    let agenda = MeetingAgenda.make(kind, state: state, today: .today(), busy: state.busyIntervals)

    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
          TitleSection(
            title: kind == .weekly ? String(localized: "Viikkopalaveri") : String(localized: "Kuukausipalaveri"),
            subtitle: kind == .weekly
              ? String(localized: "Seuraavat 7 päivää, noin 15 minuuttia")
              : String(localized: "Seuraavat 6 viikkoa ja vuosikellon tulevat asiat, noin 30 minuuttia")
          )

          Picker("Palaveri", selection: $kind) {
            Text("Viikko").tag(MeetingKind.weekly)
            Text("Kuukausi").tag(MeetingKind.monthly)
          }
          .pickerStyle(.segmented)

          if log == nil {
            PrimaryButton(title: String(localized: "Aloita palaveri"), systemImage: "play.fill") {
              log = MeetingChangeLog(startedAt: Date())
            }
          } else {
            Label("Palaveri käynnissä. Muutokset kirjataan yhteenvetoon.", systemImage: "record.circle")
              .font(AppTypography.caption.weight(.semibold))
              .foregroundColor(AppColor.detail)
          }

          if let previous = agenda.previous, !previous.agreedChanges.isEmpty {
            SectionHeader(title: String(localized: "Viimeksi sovittiin"), subtitle: previous.date.formatted(.dateTime.day().month()))
            Card {
              ForEach(previous.agreedChanges, id: \.self) { Text(verbatim: "• \($0)").font(AppTypography.body) }
            }
          }

          // Overlaps and pending requests first: they need a decision.
          if !agenda.overlaps.isEmpty {
            SectionHeader(title: String(localized: "Päällekkäisyydet"), count: agenda.overlaps.count)
            ForEach(agenda.overlaps) { overlap in
              Card {
                Text(state.task(overlap.taskID).map(state.displayTitle(of:)) ?? "").font(AppTypography.headline)
                Group {
                  if let conflict = overlap.conflictingTitle {
                    Text("\(state.member(overlap.memberID)?.name ?? "") on silloin varattu: \(conflict).")
                  } else {
                    Text("\(state.member(overlap.memberID)?.name ?? "") on silloin varattu.")
                  }
                }
                  .font(AppTypography.body)
                  .foregroundColor(AppColor.textSecondary)
                if let suggested = state.member(overlap.suggestedMemberID) {
                  SecondaryButton(title: String(localized: "Siirrä: \(suggested.name)"), systemImage: "arrow.left.arrow.right") {
                    model.requestTransfer(.task(overlap.taskID), to: suggested.id, message: String(localized: "Sovittu palaverissa"), returnDay: nil, direct: state.mayTransferDirectly(actorID: model.meID ?? UUID()))
                  }
                }
              }
            }
          }

          if !agenda.pendingTransfers.isEmpty {
            SectionHeader(title: String(localized: "Odottavat siirrot"), count: agenda.pendingTransfers.count)
            Card {
              ForEach(agenda.pendingTransfers) { request in
                HStack {
                  VStack(alignment: .leading) {
                    Text(state.subjectTitle(request.subject)).font(AppTypography.bodyMedium)
                    Text(verbatim: "\(state.member(request.fromID)?.name ?? String(localized: "avoin")) → \(state.member(request.toID)?.name ?? "")")
                      .font(AppTypography.caption).foregroundColor(AppColor.textSecondary)
                  }
                  Spacer()
                  if request.toID == model.meID {
                    Button("Hyväksy") { model.acceptTransfer(request.id) }.buttonStyle(.borderedProminent)
                  }
                }
              }
            }
          }

          SectionHeader(
            title: grouping == .adults ? String(localized: "Kenellä on mitäkin") : String(localized: "Muistettavaa lapsittain"),
            subtitle: "\(DateText.dayMonth(agenda.from))–\(DateText.dayMonth(agenda.to))"
          )
          if !state.children.isEmpty {
            Picker("Ryhmittely", selection: $grouping) {
              Text("Aikuisittain").tag(Grouping.adults)
              Text("Lapsittain").tag(Grouping.children)
            }
            .pickerStyle(.segmented)
          }
          if grouping == .children && !state.children.isEmpty {
            ForEach(agenda.upcomingByChild(in: state)) { group in
              childCard(group)
            }
          } else {
            adultCards(agenda)
          }
          if agenda.upcoming.isEmpty && (grouping == .adults || state.children.isEmpty) {
            EmptyState(systemImage: "checkmark.seal", title: String(localized: "Rauhallinen jakso"), message: String(localized: "Ei tehtäviä tällä aikavälillä."))
          }

          if !agenda.overdue.isEmpty {
            SectionHeader(title: String(localized: "Myöhässä"), count: agenda.overdue.count)
            Card {
              ForEach(agenda.overdue) { meetingTaskRow($0) }
            }
          }

          if !agenda.birthdays.isEmpty {
            SectionHeader(title: String(localized: "Synttärit"))
            Card {
              ForEach(agenda.birthdays) { item in
                Label((state.member(item.memberID)?.name ?? "") + " " + item.day.relativeText(), systemImage: "gift.fill")
                  .font(AppTypography.body)
              }
            }
          }

          if kind == .monthly && !agenda.comingFromYearClock.isEmpty {
            SectionHeader(title: String(localized: "Vuosikellosta tulossa"), subtitle: String(localized: "Luodaan automaattisesti ajoissa"))
            Card {
              ForEach(agenda.comingFromYearClock, id: \.key) { occurrence in
                HStack {
                  VStack(alignment: .leading, spacing: 2) {
                    Text(occurrence.displayTitle(in: state))
                      .font(AppTypography.bodyMedium)
                    Text("\(occurrence.eventDay.relativeText()) · valmistelu \(occurrence.prepDay.relativeText())")
                      .font(AppTypography.caption).foregroundColor(AppColor.textSecondary)
                  }
                  Spacer()
                  Button("Luo nyt") { model.createNow(occurrence) }
                    .font(AppTypography.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                }
              }
            }
          }

          SectionHeader(title: kind == .weekly ? String(localized: "Kuorma tällä viikolla") : String(localized: "Miten jako on mennyt"))
          Card {
            ForEach(agenda.load.rows) { row in
              HStack {
                MemberAvatar(member: state.member(row.memberID), size: 26)
                Text(state.member(row.memberID)?.name ?? "")
                Spacer()
                Text("\(row.openTasks) avointa · \(row.completedInPeriod) hoidettu")
                  .font(AppTypography.caption)
                  .foregroundColor(AppColor.textSecondary)
              }
            }
            if kind == .monthly {
              Text("Vaihtakaa tarvittaessa osa-aluevastuita Jako-näkymässä tai muokatkaa vuosikellon malleja.")
                .font(AppTypography.caption)
                .foregroundColor(AppColor.textSecondary)
            }
          }

          if log != nil {
            PrimaryButton(title: String(localized: "Lopeta ja näytä yhteenveto"), systemImage: "checkmark") {
              summary = log?.changes(in: model.state) ?? []
            }
          }
        }
      }
      .navigationDestination(for: UUID.self) { TaskDetailView(taskID: $0) }
      .sheet(item: Binding(get: { transferring.map(IdentifiedID.init) }, set: { transferring = $0?.id })) { item in
        TransferSheet(subject: .task(item.id))
      }
      .sheet(item: $focus) { week in
        PersonWeekView(week: week, from: agenda.from, to: agenda.to, isTold: told.contains(week.id)) {
          told.insert(week.id)
        }
      }
      .sheet(isPresented: Binding(get: { summary != nil }, set: { if !$0 { summary = nil } })) {
        MeetingSummaryView(kind: kind, changes: summary ?? []) {
          model.saveMeeting(kind: kind, changes: summary ?? [])
          summary = nil
          log = nil
          told = []
        }
      }
    }
  }

  private func adultCards(_ agenda: MeetingAgenda) -> some View {
    let state = model.state
    return ForEach(agenda.upcomingByResponsible(order: state.adults.map(\.id))) { group in
      let member = state.member(group.memberID)
      Card {
        HStack {
          MemberAvatar(member: member, size: 30)
          Text(member?.name ?? String(localized: "Avoimet")).font(AppTypography.headline)
          Spacer()
          Text(verbatim: "\(group.tasks.count)").font(AppTypography.headline).foregroundColor(AppColor.textSecondary)
          if member != nil {
            goThroughButton {
              focus = PersonWeek(
                id: group.id,
                member: member,
                title: member?.name ?? "",
                days: MeetingAgenda.byDay(group.tasks) { $0.actionDay },
                birthday: nil,
                isChild: false
              )
            }
          }
        }
        ForEach(group.tasks) { task in
          meetingTaskRow(task)
        }
      }
    }
  }

  private func childCard(_ group: MeetingAgenda.ChildGroup) -> some View {
    let state = model.state
    let member = state.member(group.memberID)
    let name = member?.name ?? String(localized: "Koko perhe")
    return Card {
      HStack {
        if let member {
          MemberAvatar(member: member, size: 30)
        } else {
          Image(systemName: "house.fill").font(.title3).foregroundColor(AppColor.primaryForeground).frame(width: 30)
        }
        Text(name).font(AppTypography.headline)
        if told.contains(group.id) {
          Image(systemName: "checkmark.circle.fill").foregroundColor(AppColor.success)
            .accessibilityLabel(Text("Kerrottu"))
        }
        Spacer()
        Text(verbatim: "\(group.tasks.count)").font(AppTypography.headline).foregroundColor(AppColor.textSecondary)
        if !group.isEmpty {
          goThroughButton {
            focus = PersonWeek(
              id: group.id,
              member: member,
              title: name,
              days: MeetingAgenda.byDay(group.tasks, day: MeetingAgenda.happeningDay(of:)),
              birthday: group.birthday,
              isChild: true
            )
          }
        }
      }
      if let birthday = group.birthday {
        Label(String(localized: "Synttärit \(birthday.relativeText())"), systemImage: "gift.fill")
          .font(AppTypography.bodyMedium)
      }
      ForEach(group.tasks) { task in
        NavigationLink(value: task.id) { TaskRow(task: task, showsResponsible: true) }
          .buttonStyle(.plain)
      }
      if group.isEmpty {
        Text("Ei muistettavaa tällä jaksolla.")
          .font(AppTypography.body)
          .foregroundColor(AppColor.textSecondary)
      }
    }
  }

  private func goThroughButton(action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Label("Käy läpi", systemImage: "person.wave.2")
        .font(AppTypography.caption.weight(.semibold))
    }
    .buttonStyle(.bordered)
  }

  private func meetingTaskRow(_ task: FamilyTask) -> some View {
    HStack(spacing: AppSpacing.xs) {
      NavigationLink(value: task.id) { TaskRow(task: task, showsResponsible: false) }
        .buttonStyle(.plain)
      Menu {
        if task.responsibleID == nil {
          Button("Ota itselle", systemImage: "hand.raised") { model.take(task.id) }
        } else {
          Button("Siirrä vastuu", systemImage: "arrow.left.arrow.right") { transferring = task.id }
        }
        Button("Kuittaa hoidetuksi", systemImage: "checkmark.circle") { model.complete(task.id) }
      } label: {
        Image(systemName: "ellipsis.circle")
          .font(.title3)
          .foregroundColor(AppColor.primaryForeground)
      }
    }
  }
}

/// One person's coming days, opened from the meeting to go through with them.
struct PersonWeek: Identifiable {
  let id: String
  let member: Member?
  let title: String
  let days: [MeetingAgenda.DayGroup]
  let birthday: Day?
  /// A child's list shows when things happen and who takes care of them; an adult's what they need to do.
  let isChild: Bool
}

/*
 * "Käy läpi": a calm, large-print day-by-day list for one person,
 * so a parent can sit down with one child at a time (or hand the
 * phone over) and say everything to remember in the coming week.
 */
struct PersonWeekView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let week: PersonWeek
  let from: Day
  let to: Day
  let isTold: Bool
  let onTold: () -> Void

  var body: some View {
    let state = model.state
    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
          HStack(spacing: AppSpacing.sm) {
            if let member = week.member {
              MemberAvatar(member: member, size: 52)
            }
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
              Text(verbatim: week.title).font(AppTypography.largeTitle)
              Text(verbatim: "\(DateText.dayMonth(from))–\(DateText.dayMonth(to))")
                .font(AppTypography.body)
                .foregroundColor(AppColor.textSecondary)
            }
          }

          ForEach(days, id: \.day) { group in
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
              Text(heading(group.day))
                .font(AppTypography.title)
              if group.day == week.birthday {
                Label("Synttärit", systemImage: "gift.fill")
                  .font(AppTypography.title.weight(.regular))
                  .foregroundColor(AppColor.detail)
              }
              ForEach(group.tasks) { task in
                VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                  Text(state.displayTitle(of: task))
                    .font(.title3.weight(.semibold))
                  if let detail = detail(task) {
                    Text(detail).font(AppTypography.body).foregroundColor(AppColor.textSecondary)
                  }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(AppSpacing.md)
                .background(
                  RoundedRectangle(cornerRadius: AppRadius.small, style: .continuous)
                    .fill(AppColor.card)
                )
              }
            }
          }

          if days.isEmpty {
            EmptyState(systemImage: "checkmark.seal", title: String(localized: "Rauhallinen jakso"), message: String(localized: "Ei muistettavaa tällä jaksolla."))
          }

          if week.isChild {
            if isTold {
              Label("Kerrottu", systemImage: "checkmark.circle.fill")
                .font(AppTypography.headline)
                .foregroundColor(AppColor.success)
            } else {
              PrimaryButton(title: String(localized: "Merkitse kerrotuksi"), systemImage: "checkmark") {
                onTold()
                dismiss()
              }
            }
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Sulje") { dismiss() }
        }
      }
    }
  }

  /// The days to show, with the child's birthday as a day of its own when nothing else happens then.
  private var days: [MeetingAgenda.DayGroup] {
    var days = week.days
    if let birthday = week.birthday, !days.contains(where: { $0.day == birthday }) {
      days.append(MeetingAgenda.DayGroup(day: birthday, tasks: []))
      days.sort { $0.day < $1.day }
    }
    return days
  }

  private func heading(_ day: Day) -> String {
    let text = day.relativeText()
    return text.prefix(1).uppercased() + String(text.dropFirst())
  }

  private func detail(_ task: FamilyTask) -> String? {
    guard week.isChild else { return task.timeText() }
    var parts: [String] = []
    if let minutes = task.eventMinutes {
      parts.append(String(localized: "klo \(DateText.time(minutes: minutes))"))
    }
    if let location = task.location, !location.isEmpty {
      parts.append(location)
    }
    let who = model.state.member(task.responsibleID)?.name ?? String(localized: "avoin")
    parts.append(String(localized: "Hoitaa: \(who)"))
    return parts.joined(separator: " · ")
  }
}

struct MeetingSummaryView: View {
  let kind: MeetingKind
  let changes: [String]
  let onSave: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
          TitleSection(title: String(localized: "Sovitut muutokset"), subtitle: kind == .weekly ? String(localized: "Viikkopalaveri") : String(localized: "Kuukausipalaveri"))
          Card {
            if changes.isEmpty {
              Text("Ei muutoksia. Kaikki pysyy ennallaan.").foregroundColor(AppColor.textSecondary)
            }
            ForEach(changes, id: \.self) { change in
              Label(change, systemImage: "checkmark.circle.fill")
                .font(AppTypography.body)
            }
          }
          PrimaryButton(title: String(localized: "Tallenna ja lopeta"), systemImage: "checkmark") {
            onSave()
            dismiss()
          }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}
