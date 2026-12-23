import SwiftUI
import TasanCore

/*
 * "Tilatut kalenterit": calendars the family follows, such as the
 * football club's games, the school's term dates or a parent's
 * published work calendar. Added once, shared with the other adult,
 * shown in the family calendar with the child's colour.
 */
struct SubscriptionsView: View {
  @Environment(AppModel.self) private var model
  @State private var editing: CalendarSubscription?
  @State private var isAdding = false

  var body: some View {
    let state = model.state
    Form {
      Section {
        if state.subscriptions.isEmpty {
          Text("Ei vielä tilattuja kalentereita.").foregroundColor(AppColor.textSecondary)
        }
        ForEach(state.subscriptions) { subscription in
          Button { editing = subscription } label: { row(subscription, state: state) }
        }
        Button("Lisää kalenteri", systemImage: "plus") { isAdding = true }
      } footer: {
        Text("Kopioi seuran, koulun tai työpaikan kalenterin tilauslinkki (webcal:// tai .ics) ja liitä se tähän. Tapahtumat näkyvät perheen kalenterissa molemmille aikuisille. Tasan! vain lukee tilattuja kalentereita eikä muuta niitä.")
      }
      Section("Mistä linkki löytyy?") {
        hint("Urheiluseurat", "Seuran tai joukkueen sivuilta: Kalenteri → Tilaa / Synkronoi / iCal.")
        hint("Koulu ja päiväkoti", "Koulun verkkosivuilta lukuvuoden tapahtumat, jos koulu julkaisee kalenterin.")
        hint("Outlook (työ)", "Outlook verkossa: Asetukset → Kalenteri → Jaetut kalenterit → Julkaise kalenteri → ICS-linkki.")
        hint("Google-kalenteri", "Kalenterin asetukset → Integroi kalenteri → Salainen osoite iCal-muodossa.")
      }
    }
    .navigationTitle("Tilatut kalenterit")
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $editing) { SubscriptionEditorView(subscription: $0, isNew: false) }
    .sheet(isPresented: $isAdding) {
      SubscriptionEditorView(subscription: CalendarSubscription(name: "", url: "", addedByID: model.meID), isNew: true)
    }
    .task { await model.refreshSubscriptions() }
  }

  private func row(_ subscription: CalendarSubscription, state: FamilyState) -> some View {
    HStack {
      if let member = state.member(subscription.subjectMemberID) {
        MemberAvatar(member: member, size: 30)
      } else {
        Image(systemName: "calendar.badge.plus").frame(width: 30)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(subscription.name).foregroundColor(subscription.enabled ? AppColor.textPrimary : AppColor.textSecondary)
        if let error = model.feeds.errors[subscription.id] {
          Text(error).font(.caption).foregroundColor(AppColor.error)
        } else {
          let count = model.subscribedEvents[subscription.id]?.filter { $0.start >= Date() }.count ?? 0
          Text("\(count) tulevaa tapahtumaa").font(.caption).foregroundColor(AppColor.textSecondary)
        }
      }
    }
  }

  private func hint(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(AppTypography.bodyMedium)
      Text(text).font(.caption).foregroundColor(AppColor.textSecondary)
    }
  }
}

struct SubscriptionEditorView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var subscription: CalendarSubscription
  @State private var preview: [CalendarOccurrence]?
  @State private var previewError: String?
  @State private var isChecking = false
  @State private var isConfirmingDelete = false
  let isNew: Bool

  init(subscription: CalendarSubscription, isNew: Bool) {
    _subscription = State(initialValue: subscription)
    self.isNew = isNew
  }

  var body: some View {
    let state = model.state
    NavigationStack {
      Form {
        Section {
          TextField("Linkki, esim. webcal://…", text: $subscription.url, axis: .vertical)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: subscription.url) { _, _ in
              preview = nil
              previewError = nil
            }
          TextField("Nimi, esim. Liisan jalkapallo", text: $subscription.name)
        }

        Section {
          Picker("Koskee", selection: $subscription.subjectMemberID) {
            Text("Koko perhettä").tag(UUID?.none)
            ForEach(state.members) { Text($0.name).tag(UUID?.some($0.id)) }
          }
          Picker("Osa-alue", selection: $subscription.areaKind) {
            Text("Ei osa-aluetta").tag(AreaKind?.none)
            ForEach(AreaKind.allCases, id: \.self) { kind in
              Label(kind.title, systemImage: kind.symbolName).tag(AreaKind?.some(kind))
            }
          }
          Toggle("Näytä perheen kalenterissa", isOn: $subscription.enabled)
        } footer: {
          Text("Kun teet tapahtumasta tehtävän, se menee osa-alueen vastuuhenkilölle. Jos seura siirtää tapahtumaa, tehtävä ja sen valmistelupäivä siirtyvät mukana.")
        }

        Section {
          Button {
            Task { await check() }
          } label: {
            HStack {
              Text("Tarkista linkki")
              if isChecking { Spacer(); ProgressView() }
            }
          }
          .disabled(subscription.url.isEmpty || isChecking)
          if let previewError {
            Text(previewError).font(.caption).foregroundColor(AppColor.error)
          }
          if let preview {
            if preview.isEmpty {
              Text("Kalenteri löytyi, mutta siinä ei ole tapahtumia seuraavan neljän kuukauden aikana.").font(.caption).foregroundColor(AppColor.textSecondary)
            }
            ForEach(preview.prefix(5)) { occurrence in
              VStack(alignment: .leading, spacing: 2) {
                Text(occurrence.title)
                Text(verbatim: SubscribedEventSheet.when(occurrence)).font(.caption).foregroundColor(AppColor.textSecondary)
              }
            }
          }
        }

        if !isNew {
          Section {
            Button("Poista tilaus", role: .destructive) { isConfirmingDelete = true }
          } footer: {
            Text("Tehtävät, jotka on jo tehty tämän kalenterin tapahtumista, jäävät.")
          }
        }
      }
      .navigationTitle(isNew ? String(localized: "Tilaa kalenteri") : subscription.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Tallenna") {
            Task {
              if isNew, preview == nil { await check() }
              guard previewError == nil else { return }
              if subscription.name.trimmingCharacters(in: .whitespaces).isEmpty {
                subscription.name = CalendarSubscription.fetchURL(for: subscription.url)?.host ?? String(localized: "Kalenteri")
              }
              model.save(subscription)
              dismiss()
            }
          }
          .disabled(CalendarSubscription.fetchURL(for: subscription.url) == nil || isChecking)
        }
      }
      .confirmationDialog("Poistetaanko \(subscription.name)?", isPresented: $isConfirmingDelete) {
        Button("Poista", role: .destructive) {
          model.delete(subscription)
          dismiss()
        }
      }
    }
  }

  private func check() async {
    isChecking = true
    defer { isChecking = false }
    do {
      preview = try await SubscriptionService.preview(subscription.url)
      previewError = nil
    } catch {
      preview = nil
      previewError = error.localizedDescription
    }
  }
}

/// A subscribed calendar's event in the family calendar, with "Tee tehtäväksi".
struct SubscribedEventSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let subscriptionID: UUID
  let occurrence: CalendarOccurrence
  @State private var draft: FamilyTask?

  var body: some View {
    let state = model.state
    let subscription = state.subscription(subscriptionID)
    let existing = subscription.flatMap { state.task(externalKey: $0.externalKey(for: occurrence)) }
    NavigationStack {
      Form {
        Section {
          Text(occurrence.title).font(AppTypography.headline)
          Label(Self.when(occurrence), systemImage: "clock")
          if let location = occurrence.location { Label(location, systemImage: "mappin.and.ellipse") }
          if let name = subscription?.name { Label(name, systemImage: "calendar") }
        }
        if let notes = occurrence.notes {
          Section("Lisätiedot") { Text(notes).font(AppTypography.body) }
        }
        Section {
          if let existing {
            NavigationLink { TaskDetailView(taskID: existing.id) } label: {
              Label("Avaa tehtävä: \(state.displayTitle(of: existing))", systemImage: "checklist")
            }
          } else {
            Button("Tee tehtäväksi", systemImage: "checklist") {
              draft = model.taskDraft(from: occurrence, in: subscriptionID)
            }
          }
        } footer: {
          Text("Tehtävästä näkyy, kuka hoitaa esimerkiksi kuljetuksen tai varusteet. Jos tapahtuma siirtyy, tehtävä siirtyy mukana.")
        }
      }
      .navigationTitle("Tilattu tapahtuma")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Valmis") { dismiss() } }
      }
      .sheet(item: $draft) { TaskEditorView(draft: $0) }
    }
  }

  static func when(_ occurrence: CalendarOccurrence) -> String {
    let day = occurrence.day
    let date = "\(DateText.weekdayName(day.isoWeekday())) \(DateText.dayMonth(day))"
    guard !occurrence.isAllDay else { return date }
    return "\(date) \(DateText.time(occurrence.start))–\(DateText.time(occurrence.end))"
  }
}
