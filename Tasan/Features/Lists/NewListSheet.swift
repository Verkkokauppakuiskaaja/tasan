import SwiftUI
import TasanCore

/// Starts a list, gear list, note or info card, from a ready-made template or empty.
struct NewListSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let kind: ListKind
  let onCreated: (UUID) -> Void

  @State private var template: ListTemplate?
  @State private var title = ""
  @State private var subjectID: UUID?
  @State private var travellers: Set<UUID> = []
  @State private var sharedWith: [UUID] = []

  private var templates: [ListTemplate] { ListTemplates.templates(for: kind) }
  private var hasPerPersonItems: Bool { template?.items.contains(where: \.perPerson) == true }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Nimi", text: $title)
          Picker("Kenen", selection: $subjectID) {
            Text("Koko perhe").tag(UUID?.none)
            ForEach(model.state.members) { Text($0.name).tag(Optional($0.id)) }
          }
        } footer: {
          if kind == .gear {
            Text("Varustelista näkyy myös tehtävissä, joiden nimessä on listan laji, esimerkiksi futis tai uinti.")
          }
        }

        if hasPerPersonItems {
          Section {
            ForEach(model.state.members) { member in
              Toggle(isOn: Binding(
                get: { travellers.contains(member.id) },
                set: { if $0 { travellers.insert(member.id) } else { travellers.remove(member.id) } }
              )) {
                HStack(spacing: AppSpacing.xs) {
                  MemberAvatar(member: member, size: 24)
                  Text(member.name)
                }
              }
            }
          } header: {
            Text("Ketkä lähtevät?")
          } footer: {
            Text("Jokaiselle tulee omat vaatteet ja tavarat listalle.")
          }
        }

        if kind.hasItems, kind != .shopping, !model.state.children.isEmpty {
          Section {
            ChildShareToggles(selection: $sharedWith)
          } header: {
            Text("Näytä lasten omassa näkymässä")
          } footer: {
            Text("Esimerkiksi retken tai pelireissun pakkauslista: lapsi näkee sen omalla puhelimellaan ja merkitsee itse, mitä on pakannut.")
          }
        }

        if !templates.isEmpty {
          Section {
            Button {
              select(nil)
            } label: {
              templateRow(title: String(localized: "Tyhjä"), symbolName: kind.symbolName, detail: nil, selected: template == nil)
            }
            ForEach(templates) { option in
              Button {
                select(option)
              } label: {
                templateRow(title: option.displayTitle, symbolName: option.symbolName, detail: detail(option), selected: template?.key == option.key)
              }
            }
          } header: {
            Text("Aloita valmiista")
          }
        }
      }
      .navigationTitle(Text(kind.newTitle))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Luo", action: create)
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
    }
  }

  private func templateRow(title: String, symbolName: String, detail: String?, selected: Bool) -> some View {
    HStack(spacing: AppSpacing.sm) {
      ListIcon(symbolName: symbolName, color: kind.color, size: 32)
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .foregroundColor(AppColor.textPrimary)
        if let detail {
          Text(detail)
            .font(AppTypography.caption)
            .foregroundColor(AppColor.textSecondary)
            .lineLimit(2)
        }
      }
      Spacer()
      if selected {
        Image(systemName: "checkmark")
          .foregroundColor(AppColor.primaryForeground)
      }
    }
  }

  private func detail(_ template: ListTemplate) -> String? {
    let texts = template.items.isEmpty ? template.fields : template.items.map(\.title)
    guard !texts.isEmpty else { return nil }
    return texts.prefix(5).map(CoreText.text).joined(separator: ", ")
  }

  private func select(_ option: ListTemplate?) {
    let previousTitle = template?.displayTitle ?? ""
    template = option
    // Replace the name only if it still is the previous template's name.
    if title.isEmpty || title == previousTitle {
      title = option?.displayTitle ?? ""
    }
    if option?.items.contains(where: \.perPerson) == true, travellers.isEmpty {
      travellers = Set(model.state.members.map(\.id))
    }
  }

  private func create() {
    let name = title.trimmingCharacters(in: .whitespaces)
    // An unedited template name is stored in Finnish, so each phone shows it in its own language.
    let storedTitle = template.map { name == $0.displayTitle ? $0.title : name } ?? name
    let people = model.state.members.filter { travellers.contains($0.id) }
    guard let id = model.createList(
      kind: kind,
      title: storedTitle,
      subjectMemberID: subjectID,
      template: template,
      members: hasPerPersonItems ? people : []
    ) else { return }
    if !sharedWith.isEmpty { model.setListSharing(id, with: sharedWith) }
    dismiss()
    onCreated(id)
  }
}
