import SwiftUI
import TasanCore

/*
 * The shopping list in store order. Items are grouped by store
 * section; sections follow the order in which this family ticks
 * things in the store. "Kauppareissu tehty" teaches that order
 * and clears the basket.
 */
struct ShoppingListView: View {
  @Environment(AppModel.self) private var model
  let listID: UUID
  @State private var text = ""
  @State private var editingItem: ListItem?
  @State private var isShowingSettings = false
  @FocusState private var isTyping: Bool

  var body: some View {
    let state = model.state
    let knowledge = model.shoppingKnowledge
    let items = state.items(in: listID)
    let open = items.filter { !$0.isChecked }
    let basket = items.filter(\.isChecked).sorted { ($0.checkedAt ?? .distantPast) > ($1.checkedAt ?? .distantPast) }
    let titles = open.map(\.title)

    Screen {
      VStack(alignment: .leading, spacing: AppSpacing.md) {
        QuickAddField(
          text: $text,
          prompt: String(localized: "Lisää ostos, esim. maito, leipä"),
          isFocused: $isTyping,
          submit: add
        )

        let completions = knowledge.completions(for: text, excluding: titles)
        if !completions.isEmpty {
          ChipRow(titles: completions, systemImage: "plus") { title in
            model.addItems(title, to: listID)
            text = ""
          }
        }

        let due = knowledge.dueSuggestions(today: .today(), excluding: titles)
        if !due.isEmpty && text.isEmpty {
          VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Taas aika ostaa?")
              .font(AppTypography.caption.weight(.semibold))
              .foregroundColor(AppColor.textSecondary)
            ChipRow(titles: due.map(\.title), systemImage: "arrow.clockwise") { title in
              model.addItems(title, to: listID)
            }
          }
        }

        if open.isEmpty && basket.isEmpty {
          EmptyState(
            systemImage: "cart",
            title: String(localized: "Ostoslista on tyhjä"),
            message: String(localized: "Lisää ostoksia, niin ne järjestyvät kaupan osastojen mukaan. Tasan! oppii, missä järjestyksessä keräät ne.")
          )
        }

        ForEach(knowledge.grouped(open, listID: listID), id: \.section) { group in
          HStack(spacing: AppSpacing.xs) {
            Image(systemName: group.section.symbolName)
              .foregroundColor(AppColor.success)
            Text(group.section.title)
              .font(AppTypography.headline)
              .foregroundColor(AppColor.textPrimary)
          }
          .padding(.top, AppSpacing.xs)
          Card {
            ForEach(group.items) { item in
              itemRow(item, section: group.section)
              if item.id != group.items.last?.id { Divider() }
            }
          }
        }

        if !basket.isEmpty {
          SectionHeader(title: String(localized: "Korissa"), count: basket.count)
          Card {
            ForEach(basket) { item in
              itemRow(item, section: knowledge.section(for: item))
              if item.id != basket.last?.id { Divider() }
            }
          }
          PrimaryButton(title: String(localized: "Kauppareissu tehty"), systemImage: "checkmark.circle.fill") {
            model.finishShoppingTrip(listID)
          }
          Text("Korissa olevat poistuvat listalta. Tasan! oppii järjestyksen, jossa keräsit ostokset, ja järjestää osastot ensi kerralla sen mukaan.")
            .font(AppTypography.caption)
            .foregroundColor(AppColor.textSecondary)
        }
      }
    }
    .navigationTitle(state.list(listID)?.displayTitle ?? "")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      Button { isShowingSettings = true } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel(String(localized: "Listan asetukset"))
    }
    .sheet(item: $editingItem) { ItemEditSheet(item: $0) }
    .sheet(isPresented: $isShowingSettings) { ListSettingsSheet(listID: listID) }
  }

  private func add() {
    model.addItems(text, to: listID)
    text = ""
    isTyping = true
  }

  private func itemRow(_ item: ListItem, section: StoreSection) -> some View {
    ItemRow(item: item) { model.toggle(item) }
      .contextMenu {
        Menu {
          ForEach(StoreSection.allCases, id: \.self) { target in
            Button(target.title, systemImage: target == section ? "checkmark" : target.symbolName) {
              model.move(item, to: target)
            }
          }
        } label: {
          Label("Siirrä osastoon", systemImage: "arrow.up.arrow.down")
        }
        Button("Muokkaa", systemImage: "pencil") { editingItem = item }
        Button("Poista", systemImage: "trash", role: .destructive) { model.deleteItem(item.id) }
      }
  }
}

// MARK: - Shared list pieces

/// The text field at the top of a list: type, press return, keep typing.
struct QuickAddField: View {
  @Binding var text: String
  let prompt: String
  var isFocused: FocusState<Bool>.Binding
  let submit: () -> Void

  var body: some View {
    HStack(spacing: AppSpacing.xs) {
      Image(systemName: "plus.circle.fill")
        .font(.system(size: 22))
        .foregroundColor(AppColor.primary)
      TextField(prompt, text: $text)
        .focused(isFocused)
        .submitLabel(.done)
        .onSubmit(submit)
        .textInputAutocapitalization(.sentences)
      if !text.isEmpty {
        Button("Lisää", action: submit)
          .font(AppTypography.headline)
      }
    }
    .padding(AppSpacing.sm)
    .background(
      RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
        .fill(AppColor.card)
    )
  }
}

/// Tappable suggestions in a horizontal row.
struct ChipRow: View {
  let titles: [String]
  let systemImage: String
  let action: (String) -> Void

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: AppSpacing.xs) {
        ForEach(titles, id: \.self) { title in
          Button { action(title) } label: {
            Label(title, systemImage: systemImage)
              .font(.subheadline.weight(.medium))
              .foregroundColor(AppColor.textPrimary)
              .padding(.horizontal, AppSpacing.sm)
              .padding(.vertical, AppSpacing.xs)
              .background(Capsule().strokeBorder(AppColor.border))
          }
          .buttonStyle(.plain)
        }
      }
    }
  }
}

/// One tickable line on any list.
struct ItemRow: View {
  @Environment(AppModel.self) private var model
  let item: ListItem
  var showsOwner = false
  let toggle: () -> Void

  var body: some View {
    Button(action: toggle) {
      HStack(spacing: AppSpacing.sm) {
        Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
          .font(.system(size: 22))
          .foregroundColor(item.isChecked ? AppColor.success : AppColor.textSecondary)
        VStack(alignment: .leading, spacing: 2) {
          Text(item.displayTitle)
            .font(AppTypography.body)
            .foregroundColor(item.isChecked ? AppColor.textSecondary : AppColor.textPrimary)
            .strikethrough(item.isChecked)
          if let detail {
            Text(detail)
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
          }
        }
        Spacer()
        if showsOwner, let owner = model.state.member(item.forMemberID) {
          MemberAvatar(member: owner, size: 22)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(item.isChecked ? .isSelected : [])
  }

  private var detail: String? {
    let parts = [item.quantity, item.note].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }
}

/// Edit one item: name, amount, note, and the store section or whose it is.
struct ItemEditSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var draft: ListItem
  @State private var title: String
  @State private var section: StoreSection
  private let original: ListItem

  init(item: ListItem) {
    original = item
    _draft = State(initialValue: item)
    _title = State(initialValue: item.displayTitle)
    _section = State(initialValue: .other)
  }

  var body: some View {
    let kind = model.state.list(original.listID)?.kind
    NavigationStack {
      Form {
        Section {
          TextField("Nimi", text: $title)
          TextField("Määrä", text: Binding(get: { draft.quantity ?? "" }, set: { draft.quantity = $0.isEmpty ? nil : $0 }))
          TextField("Lisätieto", text: Binding(get: { draft.note ?? "" }, set: { draft.note = $0.isEmpty ? nil : $0 }), axis: .vertical)
        }
        if kind == .shopping {
          Section {
            Picker("Osasto", selection: $section) {
              ForEach(StoreSection.allCases, id: \.self) { Label($0.title, systemImage: $0.symbolName).tag($0) }
            }
          } footer: {
            Text("Tasan! muistaa valinnan, kun lisäät saman tuotteen seuraavan kerran.")
          }
        }
        if kind == .gear {
          Section {
            Picker("Kenen", selection: $draft.forMemberID) {
              Text("Yhteinen").tag(UUID?.none)
              ForEach(model.state.members) { Text($0.name).tag(Optional($0.id)) }
            }
          }
        }
      }
      .navigationTitle(Text("Muokkaa"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Tallenna") { save(kind: kind) }
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
      .onAppear { section = model.shoppingKnowledge.section(for: original) }
    }
  }

  private func save(kind: ListKind?) {
    let name = title.trimmingCharacters(in: .whitespaces)
    if name != original.displayTitle {
      draft.title = name
      draft.isBuiltInText = false
    }
    model.save(draft)
    if kind == .shopping, section != model.shoppingKnowledge.section(for: original),
      let saved = model.state.listItems.first(where: { $0.id == draft.id })
    {
      model.move(saved, to: section)
    }
    dismiss()
  }
}
