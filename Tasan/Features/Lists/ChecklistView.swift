import SwiftUI
import TasanCore

/*
 * A shared checklist or a gear list. Gear lists keep their items:
 * "Pakkaa uudelleen" unticks everything for the next practice or
 * trip. Trip lists group items by whose they are.
 */
struct ChecklistView: View {
  @Environment(AppModel.self) private var model
  let listID: UUID
  @State private var text = ""
  @State private var addFor: UUID?
  @State private var editingItem: ListItem?
  @State private var isShowingSettings = false
  @FocusState private var isTyping: Bool

  var body: some View {
    let state = model.state
    let list = state.list(listID)
    let isGear = list?.kind == .gear
    let items = state.items(in: listID)
    let progress = state.listProgress(listID)

    Screen {
      VStack(alignment: .leading, spacing: AppSpacing.md) {
        if let list {
          header(list, progress: progress)
          let sharedWith = (list.sharedWithIDs ?? []).compactMap { state.member($0)?.name }
          if !sharedWith.isEmpty {
            Pill(text: String(localized: "Näkyy lapselle: \(sharedWith.joined(separator: ", "))"), systemImage: "eye.fill", color: AppColor.detail)
          }
        }

        HStack(spacing: AppSpacing.xs) {
          QuickAddField(
            text: $text,
            prompt: isGear ? String(localized: "Lisää tavara") : String(localized: "Lisää kohta"),
            isFocused: $isTyping,
            submit: add
          )
          if isGear && hasOwners(items) {
            Menu {
              Picker("Kenen", selection: $addFor) {
                Text("Yhteinen").tag(UUID?.none)
                ForEach(state.members) { Text($0.name).tag(Optional($0.id)) }
              }
            } label: {
              MemberAvatar(member: state.member(addFor), size: 36)
            }
            .accessibilityLabel(String(localized: "Kenen"))
          }
        }

        if items.isEmpty {
          EmptyState(
            systemImage: isGear ? "bag" : "checklist",
            title: isGear ? String(localized: "Ei vielä tavaroita") : String(localized: "Lista on tyhjä"),
            message: String(localized: "Kirjoita yllä. Voit lisätä monta kerralla pilkulla erotettuna.")
          )
        }

        if isGear && hasOwners(items) {
          ForEach(ownerGroups(items), id: \.id) { group in
            HStack(spacing: AppSpacing.xs) {
              MemberAvatar(member: state.member(group.ownerID), size: 22)
              Text(state.member(group.ownerID)?.name ?? String(localized: "Yhteiset"))
                .font(AppTypography.headline)
            }
            .padding(.top, AppSpacing.xs)
            itemsCard(group.items)
          }
        } else if !items.isEmpty {
          itemsCard(isGear ? items : items.filter { !$0.isChecked } + items.filter(\.isChecked))
        }

        if progress.checked > 0 {
          if isGear {
            SecondaryButton(title: String(localized: "Pakkaa uudelleen"), systemImage: "arrow.counterclockwise") {
              model.resetChecks(in: listID)
            }
          } else {
            SecondaryButton(title: String(localized: "Poista tehdyt"), systemImage: "trash") {
              model.removeChecked(in: listID)
            }
          }
        }
      }
    }
    .navigationTitle(list?.displayTitle ?? "")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      Button { isShowingSettings = true } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel(String(localized: "Listan asetukset"))
    }
    .sheet(item: $editingItem) { ItemEditSheet(item: $0) }
    .sheet(isPresented: $isShowingSettings) { ListSettingsSheet(listID: listID) }
  }

  @ViewBuilder
  private func header(_ list: FamilyList, progress: (checked: Int, total: Int)) -> some View {
    if list.kind == .gear, progress.total > 0 {
      VStack(alignment: .leading, spacing: AppSpacing.xs) {
        HStack {
          Text(progress.checked == progress.total ? String(localized: "Kaikki pakattu!") : String(localized: "\(progress.checked)/\(progress.total) pakattu"))
            .font(AppTypography.headline)
            .foregroundColor(progress.checked == progress.total ? AppColor.success : AppColor.textPrimary)
          Spacer()
          if let subject = model.state.member(list.subjectMemberID) {
            Pill(text: subject.name, systemImage: "person.fill", color: Color(hexString: subject.colorHex))
          }
        }
        ProgressView(value: Double(progress.checked), total: Double(max(progress.total, 1)))
          .tint(AppColor.success)
      }
    } else if let subject = model.state.member(list.subjectMemberID) {
      Pill(text: subject.name, systemImage: "person.fill", color: Color(hexString: subject.colorHex))
    }
  }

  private func itemsCard(_ items: [ListItem]) -> some View {
    Card {
      ForEach(items) { item in
        ItemRow(item: item) { model.toggle(item) }
          .contextMenu {
            Button("Muokkaa", systemImage: "pencil") { editingItem = item }
            Button("Poista", systemImage: "trash", role: .destructive) { model.deleteItem(item.id) }
          }
        if item.id != items.last?.id { Divider() }
      }
    }
  }

  private func add() {
    model.addItems(text, to: listID, forMemberID: addFor)
    text = ""
    isTyping = true
  }

  private func hasOwners(_ items: [ListItem]) -> Bool {
    items.contains { $0.forMemberID != nil }
  }

  private struct OwnerGroup {
    var id: String
    var ownerID: UUID?
    var items: [ListItem]
  }

  /// Each person's items in family order, shared items last.
  private func ownerGroups(_ items: [ListItem]) -> [OwnerGroup] {
    let order = model.state.members.map(\.id)
    let owners = Set(items.compactMap(\.forMemberID))
    var groups = order.filter(owners.contains).map { owner in
      OwnerGroup(id: owner.uuidString, ownerID: owner, items: items.filter { $0.forMemberID == owner })
    }
    // Items of someone no longer in the family count as shared.
    let shared = items.filter { $0.forMemberID == nil || !order.contains($0.forMemberID!) }
    if !shared.isEmpty { groups.append(OwnerGroup(id: "shared", ownerID: nil, items: shared)) }
    return groups
  }
}

/// Name, whose list it is, pinning, gear keywords and deleting.
struct ListSettingsSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let listID: UUID
  @State private var draft: FamilyList?
  @State private var title = ""
  @State private var keywords = ""
  @State private var isConfirmingDelete = false

  var body: some View {
    NavigationStack {
      Form {
        if let original = model.state.list(listID) {
          Section {
            TextField("Nimi", text: $title)
            Picker("Kenen", selection: Binding(get: { draft?.subjectMemberID }, set: { draft?.subjectMemberID = $0 })) {
              Text("Koko perhe").tag(UUID?.none)
              ForEach(model.state.members) { Text($0.name).tag(Optional($0.id)) }
            }
            Toggle("Kiinnitä ylös", isOn: Binding(get: { draft?.pinned ?? false }, set: { draft?.pinned = $0 }))
          }
          if original.kind.hasItems, original.kind != .shopping, !model.state.children.isEmpty {
            Section {
              ChildShareToggles(selection: Binding(get: { draft?.sharedWithIDs ?? [] }, set: { draft?.sharedWithIDs = $0.isEmpty ? nil : $0 }))
            } header: {
              Text("Näytä lasten omassa näkymässä")
            } footer: {
              Text("Lapsi näkee listan omalla puhelimellaan ja voi merkitä tavarat pakatuiksi. Sisaruksen omat tavarat eivät näy hänelle.")
            }
          }
          if original.kind == .gear {
            Section {
              TextField("esim. futis, jalkapallo", text: $keywords)
                .textInputAutocapitalization(.never)
            } header: {
              Text("Näytä tehtävissä, joiden nimessä on")
            } footer: {
              Text("Lista näkyy tehtävän kohdalla, kun tehtävän nimessä on jokin näistä sanoista. Erota sanat pilkulla.")
            }
          }
          if original.kind != .shopping || model.state.lists(of: .shopping).count > 1 {
            Section {
              Button("Poista lista", role: .destructive) { isConfirmingDelete = true }
            }
          }
        }
      }
      .navigationTitle(Text("Listan asetukset"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Tallenna", action: save)
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
      .confirmationDialog("Haluatko varmasti?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
        Button("Poista", role: .destructive) {
          model.deleteList(listID)
          dismiss()
        }
      } message: {
        Text("Lista poistuu kaikilta perheen puhelimilta.")
      }
      .onAppear {
        guard draft == nil, let list = model.state.list(listID) else { return }
        draft = list
        title = list.displayTitle
        keywords = list.keywords.joined(separator: ", ")
      }
    }
  }

  private func save() {
    guard var list = draft, let original = model.state.list(listID) else { return }
    let name = title.trimmingCharacters(in: .whitespaces)
    if name != original.displayTitle { list.title = name }
    list.keywords = keywords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    // Keep fields and text that changed on another phone meanwhile.
    list.body = original.body
    list.fields = original.fields
    model.save(list)
    dismiss()
  }
}
