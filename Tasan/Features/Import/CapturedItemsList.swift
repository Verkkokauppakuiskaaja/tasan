import SwiftUI
import TasanCore

/*
 * What a photo or a spoken note turned into: events and to-dos,
 * each opened in the task editor for checking before saving, and
 * shopping items that go to the family's shopping list in one tap.
 * Shared by "Kuvasta tapahtuma tai tehtävä" and "Sano se".
 */
struct CapturedItemsList: View {
  @Environment(AppModel.self) private var model

  let items: CapturedItems

  @State private var addedIDs: Set<UUID> = []
  @State private var openEvent: ImportedEvent?
  @State private var openTask: ImportedTask?
  @State private var excludedShopping: Set<String> = []
  @State private var shoppingAdded = false
  @State private var excludedFacts: Set<UUID> = []
  @State private var factsSaved = false

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.md) {
      if !items.events.isEmpty {
        SectionHeader(title: String(localized: "Tapahtumat"), subtitle: String(localized: "Napauta tarkistaaksesi ja lisätäksesi"), count: items.events.count)
        ForEach(items.events) { event in
          row(isAdded: addedIDs.contains(event.id), action: { openEvent = event }) {
            Text(event.title.isEmpty ? String(localized: "Nimetön tapahtuma") : event.title)
              .font(AppTypography.headline)
              .foregroundColor(AppColor.textPrimary)
            if let start = event.start {
              Text(start.formatted(event.isAllDay
                ? .dateTime.weekday().day().month()
                : .dateTime.weekday().day().month().hour().minute()))
                .font(AppTypography.body)
                .foregroundColor(AppColor.textSecondary)
            }
            if let location = event.location {
              Label(location, systemImage: "mappin").font(AppTypography.caption).foregroundColor(AppColor.textSecondary)
            }
            if let preparation = event.preparation {
              Label(preparation, systemImage: "checklist").font(AppTypography.caption).foregroundColor(AppColor.textSecondary)
            }
            personLabel(event.person)
            if !event.isComplete {
              Pill(text: String(localized: "Tarkista tiedot"), systemImage: "exclamationmark.circle", color: AppColor.detail)
            }
          }
        }
      }

      if !items.tasks.isEmpty {
        SectionHeader(title: String(localized: "Tehtävät"), subtitle: String(localized: "Napauta tarkistaaksesi ja lisätäksesi"), count: items.tasks.count)
        ForEach(items.tasks) { task in
          row(isAdded: addedIDs.contains(task.id), action: { openTask = task }) {
            Text(task.title)
              .font(AppTypography.headline)
              .foregroundColor(AppColor.textPrimary)
            if let due = task.dueDay {
              let time = task.dueMinutes.map { " " + DateText.time(minutes: $0) } ?? ""
              Label(due.relativeText().firstUppercased + time, systemImage: "calendar")
                .font(AppTypography.body)
                .foregroundColor(AppColor.textSecondary)
            }
            if let notes = task.notes {
              Text(notes).font(AppTypography.caption).foregroundColor(AppColor.textSecondary)
            }
            personLabel(task.person)
          }
        }
      }

      if !items.shopping.isEmpty {
        shopping
      }

      if !items.facts.isEmpty {
        facts
      }
    }
    .sheet(item: $openEvent) { event in
      let area = ImageImportView.guessArea(kind: event.areaKind, text: [event.title, event.notes ?? "", event.location ?? ""], in: model.state)
      TaskEditorView(
        imported: event,
        areaID: area?.id,
        prepLeadDays: event.preparation == nil && !event.fromPhoto ? 0 : area?.kind.defaultLeadDays ?? 2,
        people: CapturedPeople(person: event.person, in: model.state, meID: model.meID)
      )
      .onSaved { addedIDs.insert(event.id) }
    }
    .sheet(item: $openTask) { task in
      let area = ImageImportView.guessArea(kind: task.areaKind, text: [task.title, task.notes ?? ""], in: model.state)
      TaskEditorView(
        importedTask: task,
        areaID: area?.id,
        people: CapturedPeople(person: task.person, in: model.state, meID: model.meID)
      )
      .onSaved { addedIDs.insert(task.id) }
    }
  }

  // MARK: Shopping

  @ViewBuilder
  private var shopping: some View {
    let chosen = items.shopping.filter { !excludedShopping.contains($0) }
    SectionHeader(title: String(localized: "Ostoslistalle"), count: items.shopping.count)
    Card {
      ForEach(items.shopping, id: \.self) { name in
        Toggle(
          isOn: Binding(
            get: { !excludedShopping.contains(name) },
            set: { include in
              if include { excludedShopping.remove(name) } else { excludedShopping.insert(name) }
            }
          )
        ) {
          Text(name).font(AppTypography.body).foregroundColor(AppColor.textPrimary)
        }
        .disabled(shoppingAdded)
        if name != items.shopping.last { Divider() }
      }
    }
    if shoppingAdded {
      Label(String(localized: "Lisätty ostoslistalle"), systemImage: "checkmark.circle.fill")
        .font(AppTypography.headline)
        .foregroundColor(AppColor.success)
    } else {
      PrimaryButton(title: String(localized: "Lisää ostoslistalle (\(chosen.count))"), systemImage: "cart.badge.plus") {
        guard let listID = model.shoppingListID() else { return }
        model.addItems(chosen.joined(separator: "\n"), to: listID)
        shoppingAdded = true
      }
      .disabled(chosen.isEmpty)
    }
  }

  // MARK: Memory

  @ViewBuilder
  private var facts: some View {
    let chosen = items.facts.filter { !excludedFacts.contains($0.id) }
    SectionHeader(title: String(localized: "Perheen muistiin"), subtitle: String(localized: "Tasan! muistaa nämä jatkossa"), count: items.facts.count)
    Card {
      ForEach(items.facts) { fact in
        Toggle(
          isOn: Binding(
            get: { !excludedFacts.contains(fact.id) },
            set: { include in
              if include { excludedFacts.remove(fact.id) } else { excludedFacts.insert(fact.id) }
            }
          )
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Label(fact.text, systemImage: fact.kind.symbolName)
              .font(AppTypography.body)
              .foregroundColor(AppColor.textPrimary)
            if let member = model.state.member(matchingName: fact.person) {
              Text(member.name).font(AppTypography.caption).foregroundColor(AppColor.textSecondary)
            }
          }
        }
        .disabled(factsSaved)
        if fact.id != items.facts.last?.id { Divider() }
      }
    }
    if factsSaved {
      Label(String(localized: "Tallennettu perheen muistiin"), systemImage: "checkmark.circle.fill")
        .font(AppTypography.headline)
        .foregroundColor(AppColor.success)
    } else {
      PrimaryButton(title: String(localized: "Muista nämä (\(chosen.count))"), systemImage: "brain.head.profile") {
        model.rememberSpoken(chosen)
        factsSaved = true
      }
      .disabled(chosen.isEmpty)
    }
  }

  // MARK: Rows

  private func row<Content: View>(isAdded: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
    Button(action: action) {
      Card {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
          VStack(alignment: .leading, spacing: AppSpacing.xxs) {
            content()
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          if isAdded {
            Pill(text: String(localized: "Lisätty"), systemImage: "checkmark", color: AppColor.success)
          } else {
            Image(systemName: "chevron.right").foregroundColor(AppColor.textSecondary)
          }
        }
      }
    }
    .buttonStyle(.plain)
    .disabled(isAdded)
  }

  @ViewBuilder
  private func personLabel(_ person: String?) -> some View {
    if person == "@me" {
      Label(String(localized: "Sinulle"), systemImage: "person.fill").font(AppTypography.caption).foregroundColor(AppColor.textSecondary)
    } else if let member = model.state.member(matchingName: person) {
      Label(member.name, systemImage: "person.fill").font(AppTypography.caption).foregroundColor(AppColor.textSecondary)
    }
  }
}
