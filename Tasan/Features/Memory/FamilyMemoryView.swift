import SwiftUI
import TasanCore

/*
 * "Perheen muisti": diets and allergies, routines, preferences and
 * other lasting things, by kind. What Tasan! has learned waits at
 * the top until an adult keeps it or turns it down. Opened from
 * Settings and from the "Tasan! oppi" row on Today.
 */
struct FamilyMemoryView: View {
  @Environment(AppModel.self) private var model
  @State private var editing: MemoryFact?
  @State private var proactive = DeviceSettings.proactiveConsent == true

  var body: some View {
    let suggested = model.suggestedMemory
    let kept = model.keptMemory

    Form {
      if !suggested.isEmpty {
        Section {
          ForEach(suggested) { fact in
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
              MemoryFactRow(fact: fact)
              HStack {
                Button("Muista", systemImage: "checkmark") { model.keepMemory(fact) }
                  .buttonStyle(.borderedProminent)
                  .tint(AppColor.success)
                Button("Ei pidä paikkaansa") { model.dismissMemory(fact) }
                  .buttonStyle(.bordered)
              }
              .font(AppTypography.caption.weight(.semibold))
            }
            .padding(.vertical, AppSpacing.xxs)
          }
        } header: {
          Text("Tasan! huomasi")
        } footer: {
          Text("Tasan! ehdottaa rutiinia, kun sama meno toistuu samana viikonpäivänä ainakin kolmena viikkona, ja ruokavaliota, kun sama sana toistuu ostoksissa.")
        }
      }

      ForEach(MemoryKind.allCases, id: \.self) { kind in
        let facts = kept.filter { $0.kind == kind }
        Section {
          ForEach(facts) { fact in
            Button { editing = fact } label: { MemoryFactRow(fact: fact) }
              .buttonStyle(.plain)
              .swipeActions {
                Button("Poista", role: .destructive) { model.deleteMemory(fact) }
              }
          }
          Button("Lisää", systemImage: "plus") {
            editing = MemoryFact(kind: kind, text: "", createdByID: model.meID)
          }
        } header: {
          Label(kind.title, systemImage: kind.symbolName)
        } footer: {
          if kind == .diet && facts.isEmpty {
            Text("Esimerkiksi ”Pähkinäallergia” tai ”Kasvisruoka arkisin”. Tasan! ottaa nämä huomioon ehdotuksissa ja ohjeissa.")
          }
        }
      }

      Section {
        Toggle("Ennakoivat ehdotukset", isOn: $proactive)
          .onChange(of: proactive) { _, on in model.setProactive(on) }
      } footer: {
        Text("Tasan! katsoo tulevia menojasi ja ehdottaa, mitä kannattaa hoitaa etukäteen. Ehdotuksia varten menojen nimet, päivät, lasten iät ja koot sekä perheen muistin tiedot lähetetään Tasan!-palveluun, joka käyttää Claude-tekoälyä. Lasten nimiä ei lähetetä. Kun meno siirtyy, siihen liittyvien tehtävien siirtoa ehdotetaan aina, ilman tekoälyä. Perheen muisti näkyy molemmille aikuisille.")
      }
    }
    .navigationTitle("Perheen muisti")
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $editing) { MemoryEditorView(fact: $0) }
  }
}

struct MemoryFactRow: View {
  @Environment(AppModel.self) private var model
  let fact: MemoryFact

  var body: some View {
    let state = model.state
    VStack(alignment: .leading, spacing: 2) {
      Text(fact.displayText(in: state, time: DateText.time(minutes:)))
        .font(AppTypography.body)
        .foregroundColor(AppColor.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
      let details = [fact.aboutText(in: state), usual(state)].compactMap { $0 }
      if !details.isEmpty {
        Text(details.joined(separator: " · "))
          .font(AppTypography.caption)
          .foregroundColor(AppColor.textSecondary)
      }
    }
    .contentShape(Rectangle())
  }

  private func usual(_ state: FamilyState) -> String? {
    guard let id = fact.routine?.usualResponsibleID, let adult = state.member(id) else { return nil }
    return String(localized: "Yleensä hoitaa \(adult.name)")
  }
}

struct MemoryEditorView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var fact: MemoryFact
  private let isNew: Bool

  init(fact: MemoryFact) {
    _fact = State(initialValue: fact)
    isNew = fact.text.isEmpty
  }

  var body: some View {
    let state = model.state
    NavigationStack {
      Form {
        Section {
          TextField("Esimerkiksi: Eetulla pähkinäallergia", text: $fact.text, axis: .vertical)
            .lineLimit(2...5)
          Picker("Laji", selection: $fact.kind) {
            ForEach(MemoryKind.allCases, id: \.self) { Label($0.title, systemImage: $0.symbolName).tag($0) }
          }
        }
        Section("Koskee") {
          ForEach(state.members) { member in
            Toggle(isOn: Binding(
              get: { fact.memberIDs.contains(member.id) },
              set: { on in
                if on { fact.memberIDs.append(member.id) } else { fact.memberIDs.removeAll { $0 == member.id } }
              }
            )) {
              HStack {
                MemberAvatar(member: member, size: 26)
                Text(member.name)
              }
            }
          }
        }
        if !isNew {
          Section {
            Button("Poista muistista", role: .destructive) {
              model.deleteMemory(fact)
              dismiss()
            }
          }
        }
      }
      .navigationTitle(isNew ? String(localized: "Uusi muistettava") : String(localized: "Muokkaa"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Tallenna") {
            var saved = fact
            if saved.origin == .learned && saved.status == .suggested { saved.status = .confirmed }
            model.saveMemory(saved)
            dismiss()
          }
          .disabled(fact.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
  }
}
