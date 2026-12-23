import SwiftUI
import TasanCore
import UIKit

/// A shared note. Saves a moment after typing stops, and when leaving.
struct NoteView: View {
  @Environment(AppModel.self) private var model
  let listID: UUID
  @State private var title = ""
  @State private var text = ""
  @State private var loaded = false
  @State private var pendingSave: Task<Void, Never>?
  @State private var isShowingSettings = false
  @FocusState private var focused: Bool

  var body: some View {
    ZStack {
      AppColor.background.ignoresSafeArea()
      VStack(alignment: .leading, spacing: AppSpacing.sm) {
        TextField("Otsikko", text: $title)
          .font(AppTypography.title)
          .onChange(of: title) { _, _ in scheduleSave() }
        if let subject = model.state.member(model.state.list(listID)?.subjectMemberID) {
          Pill(text: subject.name, systemImage: "person.fill", color: Color(hexString: subject.colorHex))
        }
        TextEditor(text: $text)
          .font(AppTypography.body)
          .scrollContentBackground(.hidden)
          .padding(AppSpacing.xs)
          .background(
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
              .fill(AppColor.card)
          )
          .focused($focused)
          .onChange(of: text) { _, _ in scheduleSave() }
      }
      .padding(.horizontal, AppSpacing.lg)
      .padding(.vertical, AppSpacing.md)
    }
    .navigationTitle(Text(verbatim: ""))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if focused {
        Button("Valmis") {
          focused = false
          save()
        }
      } else {
        Button { isShowingSettings = true } label: { Image(systemName: "ellipsis.circle") }
          .accessibilityLabel(String(localized: "Listan asetukset"))
      }
    }
    .sheet(isPresented: $isShowingSettings, onDismiss: reload) { ListSettingsSheet(listID: listID) }
    .onAppear(perform: reload)
    .onDisappear(perform: save)
    .onChange(of: model.state.list(listID)?.modifiedAt) { _, _ in
      // Someone else edited it: show their version unless this phone is typing.
      if !focused && pendingSave == nil { reload() }
    }
  }

  private func reload() {
    guard let list = model.state.list(listID) else { return }
    title = list.displayTitle
    text = list.body
    loaded = true
  }

  private func scheduleSave() {
    guard loaded else { return }
    pendingSave?.cancel()
    pendingSave = Task {
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled else { return }
      save()
    }
  }

  private func save() {
    pendingSave?.cancel()
    pendingSave = nil
    guard loaded, var list = model.state.list(listID) else { return }
    let name = title.trimmingCharacters(in: .whitespaces)
    if !name.isEmpty, name != list.displayTitle { list.title = name }
    list.body = text
    model.save(list)
  }
}

/// Labelled facts: tap a value to copy it, tap a phone number to call.
struct InfoCardView: View {
  @Environment(AppModel.self) private var model
  let listID: UUID
  @State private var isEditing = false
  @State private var fields: [InfoField] = []
  @State private var copiedID: UUID?
  @State private var isShowingSettings = false

  var body: some View {
    let list = model.state.list(listID)

    Screen {
      VStack(alignment: .leading, spacing: AppSpacing.md) {
        if let list {
          HStack(spacing: AppSpacing.sm) {
            ListIcon(symbolName: list.symbolName, color: list.kind.color, size: 44)
            VStack(alignment: .leading, spacing: 2) {
              Text(list.displayTitle)
                .font(AppTypography.title)
                .foregroundColor(AppColor.textPrimary)
              if let subject = model.state.member(list.subjectMemberID) {
                Text(subject.name)
                  .font(AppTypography.caption)
                  .foregroundColor(AppColor.textSecondary)
              }
            }
          }
        }

        if isEditing {
          editor
        } else if let list {
          display(list)
        }
      }
    }
    .navigationTitle(Text(verbatim: ""))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if isEditing {
        Button("Valmis", action: save)
      } else {
        Button("Muokkaa") {
          fields = list?.fields ?? []
          isEditing = true
        }
        Button { isShowingSettings = true } label: { Image(systemName: "ellipsis.circle") }
          .accessibilityLabel(String(localized: "Listan asetukset"))
      }
    }
    .sheet(isPresented: $isShowingSettings) { ListSettingsSheet(listID: listID) }
  }

  private func display(_ list: FamilyList) -> some View {
    let filled = list.fields.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
    return Group {
      if filled.isEmpty {
        EmptyState(
          systemImage: "square.and.pencil",
          title: String(localized: "Kortti on tyhjä"),
          message: String(localized: "Napauta Muokkaa ja täytä tiedot. Ne näkyvät koko perheelle.")
        )
      } else {
        Card {
          ForEach(filled) { field in
            fieldRow(field)
            if field.id != filled.last?.id { Divider() }
          }
        }
        Text("Napauta tietoa kopioidaksesi sen.")
          .font(AppTypography.caption)
          .foregroundColor(AppColor.textSecondary)
      }
    }
  }

  private func fieldRow(_ field: InfoField) -> some View {
    HStack(alignment: .center, spacing: AppSpacing.sm) {
      Button {
        UIPasteboard.general.string = field.value
        copiedID = field.id
        Task {
          try? await Task.sleep(for: .seconds(1.5))
          if copiedID == field.id { copiedID = nil }
        }
      } label: {
        VStack(alignment: .leading, spacing: 2) {
          Text(field.displayLabel)
            .font(AppTypography.caption)
            .foregroundColor(AppColor.textSecondary)
          Text(copiedID == field.id ? String(localized: "Kopioitu") : field.value)
            .font(AppTypography.body)
            .foregroundColor(copiedID == field.id ? AppColor.success : AppColor.textPrimary)
            .multilineTextAlignment(.leading)
            .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if let number = field.phoneNumber, let url = URL(string: "tel:\(number)") {
        Link(destination: url) {
          Image(systemName: "phone.fill")
            .foregroundColor(.white)
            .frame(width: 36, height: 36)
            .background(Circle().fill(AppColor.success))
        }
        .accessibilityLabel(String(localized: "Soita"))
      }
    }
  }

  private var editor: some View {
    VStack(alignment: .leading, spacing: AppSpacing.sm) {
      ForEach($fields) { $field in
        Card {
          HStack {
            TextField("Otsikko", text: Binding(get: { field.displayLabel }, set: { field.label = $0 }))
              .font(AppTypography.caption.weight(.semibold))
              .foregroundColor(AppColor.textSecondary)
            Button {
              fields.removeAll { $0.id == field.id }
            } label: {
              Image(systemName: "minus.circle.fill").foregroundColor(AppColor.error)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Poista"))
          }
          TextField("Tieto", text: $field.value, axis: .vertical)
            .font(AppTypography.body)
        }
      }
      Button {
        fields.append(InfoField(label: ""))
      } label: {
        Label("Lisää rivi", systemImage: "plus.circle.fill")
          .font(AppTypography.bodyMedium)
      }
    }
  }

  private func save() {
    guard var list = model.state.list(listID) else { return }
    list.fields = fields.filter { !$0.label.trimmingCharacters(in: .whitespaces).isEmpty || !$0.value.isEmpty }
    model.save(list)
    isEditing = false
  }
}
