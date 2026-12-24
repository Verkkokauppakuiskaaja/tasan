import PhotosUI
import SwiftUI
import TasanCore

/*
 * "Tuo läksyt": a screenshot of the school-home app's homework or
 * exam view, a photo, or copied text becomes homework on this
 * adult's list. The user picks the child first, so no names leave
 * the phone; the phone reads the picture's text (Apple Vision) and
 * Tasan!'s own Claude service picks out what to do and by when.
 * Everything is shown for checking before it is saved.
 */
struct HomeworkImportView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  struct Draft: Identifiable {
    var item: Homework
    var include: Bool
    var isDuplicate: Bool
    /// The due day the source gave; without one it follows the chosen child's timetable.
    var sourceDueDay: Day?
    var id: UUID { item.id }
  }

  @State private var childID: UUID?
  @State private var photoItem: PhotosPickerItem?
  @State private var isShowingCamera = false
  @State private var isShowingConsent = !DeviceSettings.aiConsentAccepted
  @State private var isProcessing = false
  @State private var drafts: [Draft] = []
  @State private var errorText: String?
  @State private var infoText: String?
  @State private var editing: Draft?
  @State private var didReadInbox = false

  private let service = EventExtractionService()

  var body: some View {
    let children = model.state.children
    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
          TitleSection(
            title: String(localized: "Tuo läksyt"),
            subtitle: String(localized: "Kuvakaappaus läksyistä tai kokeista koulun ja kodin välisestä sovelluksesta, tai sieltä kopioitu teksti.")
          )

          if children.count > 1 {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
              Text("Kenen läksyt?").font(AppTypography.headline).foregroundColor(AppColor.textPrimary)
              Picker("Lapsi", selection: $childID) {
                ForEach(children) { Text($0.name).tag(UUID?.some($0.id)) }
              }
              .pickerStyle(.segmented)
            }
          }

          if isProcessing {
            ProcessingOverlay(message: String(localized: "Luetaan läksyjä…"))
              .frame(height: 160)
          }

          if drafts.isEmpty {
            sources
          }

          if let errorText {
            Text(errorText).font(AppTypography.body).foregroundColor(AppColor.error)
          }
          if let infoText {
            Text(infoText).font(AppTypography.body).foregroundColor(AppColor.textSecondary)
          }

          if !drafts.isEmpty {
            results
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Sulje") { dismiss() } }
      }
      .fullScreenCover(isPresented: $isShowingCamera) {
        ImagePicker(sourceType: .camera, onImagePicked: { image in read { try await service.homework(in: image) } })
          .ignoresSafeArea()
      }
      .onChange(of: photoItem) { _, item in
        guard let item else { return }
        Task {
          if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
            read { try await service.homework(in: image) }
          }
        }
      }
      .onChange(of: childID) { _, id in
        DeviceSettings.lastHomeworkChildID = id
        let timetable = model.state.timetable(for: id)
        let today = Day.today()
        for index in drafts.indices {
          drafts[index].item.childID = id
          let item = drafts[index].item
          if drafts[index].sourceDueDay == nil {
            drafts[index].item.dueDay = HomeworkRules.dueDay(due: nil, assigned: item.assignedDay, today: today, subject: item.subject, timetable: timetable)
          }
        }
        markDuplicates()
      }
      .sheet(item: $editing) { draft in
        HomeworkEditorView(
          item: draft.item,
          onSave: { edited in
            if let index = drafts.firstIndex(where: { $0.id == edited.id }) {
              drafts[index].item = edited
              drafts[index].include = true
              drafts[index].sourceDueDay = edited.dueDay
              markDuplicates()
            }
          },
          onDelete: { drafts.removeAll { $0.id == draft.id } }
        )
      }
      .sheet(isPresented: $isShowingConsent) {
        AIConsentSheet(
          onAccept: {
            DeviceSettings.aiConsentAccepted = true
            isShowingConsent = false
            readInbox()
          },
          onDecline: {
            isShowingConsent = false
            dismiss()
          }
        )
        .interactiveDismissDisabled()
      }
      .onAppear {
        let remembered = DeviceSettings.lastHomeworkChildID
        childID = children.first { $0.id == remembered }?.id ?? children.first?.id
        if DeviceSettings.aiConsentAccepted { readInbox() }
      }
    }
  }

  // MARK: Sources

  @ViewBuilder
  private var sources: some View {
    if UIImagePickerController.isSourceTypeAvailable(.camera) {
      ActionCard(title: String(localized: "Ota kuva"), subtitle: String(localized: "Kuvaa läksyvihko tai tiedote"), icon: "camera.fill", color: AppColor.primary) {
        isShowingCamera = true
      }
      .disabled(isProcessing)
    }
    PhotosPicker(selection: $photoItem, matching: .images) {
      sourceRow(icon: "photo.on.rectangle.angled", title: String(localized: "Valitse kuvakaappaus"), subtitle: String(localized: "Läksy- tai koenäkymä koulun sovelluksesta"))
    }
    .buttonStyle(.plain)
    .disabled(isProcessing)

    PasteButton(payloadType: String.self) { strings in
      let text = strings.joined(separator: "\n")
      read { try await service.homework(inText: text) }
    }
    .disabled(isProcessing)

    Text("Vinkki: koulun sovelluksessa voit myös jakaa kuvakaappauksen tai viestin suoraan Tasaniin jakovalikosta.")
      .font(AppTypography.caption)
      .foregroundColor(AppColor.textSecondary)
      .fixedSize(horizontal: false, vertical: true)
  }

  private func sourceRow(icon: String, title: String, subtitle: String) -> some View {
    HStack(spacing: AppSpacing.md) {
      Image(systemName: icon)
        .font(.system(size: 22, weight: .semibold))
        .foregroundColor(AppColor.detail)
        .frame(width: 54, height: 54)
        .background(RoundedRectangle(cornerRadius: AppRadius.button, style: .continuous).fill(AppColor.detail.opacity(0.12)))
      VStack(alignment: .leading, spacing: AppSpacing.xxs) {
        Text(title).font(AppTypography.headline).foregroundColor(AppColor.textPrimary)
        Text(subtitle).font(AppTypography.body).foregroundColor(AppColor.textSecondary)
      }
      Spacer()
      Image(systemName: "chevron.right").foregroundColor(AppColor.textSecondary)
    }
    .padding(AppSpacing.md)
    .background(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).fill(AppColor.card).appShadow(AppShadow.small))
  }

  // MARK: Results

  @ViewBuilder
  private var results: some View {
    let chosen = drafts.filter(\.include).count
    SectionHeader(title: String(localized: "Löytyi \(drafts.count)"), subtitle: String(localized: "Tarkista ja korjaa tarvittaessa. Napauta riviä muokataksesi."))
    Card {
      ForEach($drafts) { $draft in
        HStack(alignment: .top, spacing: AppSpacing.sm) {
          Toggle(isOn: $draft.include) { Text("Lisää listalle") }.labelsHidden()
          Button { editing = draft } label: {
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
              HStack(spacing: AppSpacing.xs) {
                Text(draft.item.dueDay.relativeText().firstUppercased)
                  .font(AppTypography.caption.weight(.semibold))
                  .foregroundColor(AppColor.textSecondary)
                if draft.item.kind == .exam {
                  Pill(text: String(localized: "Koe"), systemImage: "graduationcap.fill", color: AppColor.detail)
                }
                if draft.isDuplicate {
                  Pill(text: String(localized: "On jo listalla"), systemImage: "checkmark.circle", color: AppColor.textSecondary)
                }
              }
              Text(draft.item.displayText)
                .font(AppTypography.body)
                .foregroundColor(AppColor.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
        if draft.id != drafts.last?.id { Divider() }
      }
    }
    PrimaryButton(title: String(localized: "Lisää muistilistalle (\(chosen))"), systemImage: "checkmark") {
      model.saveHomework(drafts.filter(\.include).map(\.item))
      dismiss()
    }
    .disabled(chosen == 0)
    SecondaryButton(title: String(localized: "Tuo toisesta kuvasta"), systemImage: "arrow.counterclockwise") {
      drafts = []
      infoText = nil
    }
  }

  // MARK: Reading

  /// Reads everything shared into the inbox from the school-home app, once.
  private func readInbox() {
    guard !didReadInbox else { return }
    didReadInbox = true
    let items = HomeworkInbox.items()
    guard !items.isEmpty else { return }
    let images = items.compactMap { item -> UIImage? in
      if case let .image(url) = item { return (try? Data(contentsOf: url)).flatMap(UIImage.init(data:)) }
      return nil
    }
    let texts = items.compactMap { item -> String? in
      if case let .text(text) = item { return text }
      return nil
    }
    HomeworkInbox.clear()
    read {
      var found: [ImportedHomework] = []
      for image in images { found += try await service.homework(in: image) }
      if !texts.isEmpty { found += try await service.homework(inText: texts.joined(separator: "\n\n")) }
      return found
    }
  }

  private func read(_ work: @escaping () async throws -> [ImportedHomework]) {
    errorText = nil
    infoText = nil
    isProcessing = true
    Task {
      do {
        let found = try await work()
        let today = Day.today()
        let owner = model.meID
        let timetable = model.state.timetable(for: childID)
        drafts += found.map { imported in
          Draft(
            item: Homework(
              kind: imported.kind,
              childID: childID,
              ownerID: owner,
              subject: imported.subject,
              text: imported.text,
              dueDay: HomeworkRules.dueDay(
                due: imported.dueDay,
                assigned: imported.assignedDay,
                today: today,
                subject: imported.subject,
                timetable: timetable
              ),
              assignedDay: imported.assignedDay
            ),
            include: true,
            isDuplicate: false,
            sourceDueDay: imported.dueDay
          )
        }
        markDuplicates()
        if found.isEmpty {
          infoText = String(localized: "Tekstistä ei löytynyt läksyjä eikä kokeita. Kokeile kuvakaappausta läksy- tai koenäkymästä.")
        }
      } catch {
        errorText = error.localizedDescription
      }
      isProcessing = false
    }
  }

  /// Things already on the list are shown but left out, so importing the same view twice adds nothing.
  private func markDuplicates() {
    let existing = model.state.homework
    for index in drafts.indices {
      let duplicate = existing.contains { $0.isSameAssignment(as: drafts[index].item) }
      if duplicate != drafts[index].isDuplicate {
        drafts[index].isDuplicate = duplicate
        drafts[index].include = !duplicate
      }
    }
  }
}
