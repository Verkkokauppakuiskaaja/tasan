import PhotosUI
import SwiftUI
import TasanCore

/*
 * "Lukujärjestys": a child's weekly timetable, read from a photo or
 * a screenshot ("Lukujärjestys kuvasta") or typed in. Changes are
 * a draft until saved, so a misread photo can be fixed or dropped.
 * With a timetable, homework without a due day goes to the next
 * lesson of its subject.
 */
struct TimetableView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  let childID: UUID

  @State private var lessons: [Lesson] = []
  @State private var didLoad = false
  @State private var photoItem: PhotosPickerItem?
  @State private var isShowingCamera = false
  @State private var isShowingConsent = false
  @State private var isProcessing = false
  @State private var errorText: String?
  @State private var infoText: String?
  @State private var editing: Lesson?
  @State private var isConfirmingDelete = false
  /// A picture picked before consenting; read once the user agrees.
  @State private var pendingImage: UIImage?

  private let service = EventExtractionService()

  private var saved: [Lesson] { model.state.timetable(for: childID)?.lessons ?? [] }
  private var hasChanges: Bool { didLoad && lessons != saved }

  var body: some View {
    let child = model.state.member(childID)
    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
          TitleSection(
            title: String(localized: "Lukujärjestys"),
            subtitle: String(localized: "\(child?.name ?? "") · Kuvaa lukujärjestys tai ota kuvakaappaus koulun sovelluksesta. Läksyt osuvat silloin seuraavalle saman aineen tunnille.")
          )

          if isProcessing {
            ProcessingOverlay(message: String(localized: "Luetaan lukujärjestystä…"))
              .frame(height: 160)
          }

          sources

          if let errorText {
            Text(errorText).font(AppTypography.body).foregroundColor(AppColor.error)
          }
          if let infoText {
            Text(infoText).font(AppTypography.body).foregroundColor(AppColor.textSecondary)
          }

          week

          if hasChanges {
            PrimaryButton(title: String(localized: "Tallenna lukujärjestys"), systemImage: "checkmark") {
              model.saveTimetable(childID: childID, lessons: lessons)
              infoText = nil
              dismiss()
            }
          }
          if !saved.isEmpty {
            Button(role: .destructive) { isConfirmingDelete = true } label: {
              Label("Poista lukujärjestys", systemImage: "trash")
            }
            .font(AppTypography.body)
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          if hasChanges {
            Button("Peru") { dismiss() }
          } else {
            Button("Sulje") { dismiss() }
          }
        }
        ToolbarItem(placement: .primaryAction) {
          Button {
            editing = Lesson(weekday: 1, subject: "")
          } label: {
            Label("Lisää tunti", systemImage: "plus")
          }
        }
      }
      .confirmationDialog("Poistetaanko lukujärjestys?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
        Button("Poista", role: .destructive) {
          model.saveTimetable(childID: childID, lessons: [])
          dismiss()
        }
      }
      .fullScreenCover(isPresented: $isShowingCamera) {
        ImagePicker(sourceType: .camera, onImagePicked: { read($0) })
          .ignoresSafeArea()
      }
      .onChange(of: photoItem) { _, item in
        guard let item else { return }
        Task {
          if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
            read(image)
          }
        }
      }
      .sheet(item: $editing) { lesson in
        LessonEditorView(
          lesson: lesson,
          onSave: { edited in
            if let index = lessons.firstIndex(where: { $0.id == edited.id }) {
              lessons[index] = edited
            } else {
              lessons.append(edited)
            }
          },
          onDelete: lessons.contains(where: { $0.id == lesson.id }) ? { lessons.removeAll { $0.id == lesson.id } } : nil
        )
      }
      .sheet(isPresented: $isShowingConsent) {
        AIConsentSheet(
          onAccept: {
            DeviceSettings.aiConsentAccepted = true
            isShowingConsent = false
            if let image = pendingImage { read(image) }
          },
          onDecline: {
            isShowingConsent = false
            pendingImage = nil
          }
        )
        .interactiveDismissDisabled()
      }
      .onAppear {
        guard !didLoad else { return }
        lessons = saved
        didLoad = true
      }
    }
  }

  // MARK: Sources

  @ViewBuilder
  private var sources: some View {
    if UIImagePickerController.isSourceTypeAvailable(.camera) {
      ActionCard(title: String(localized: "Kuvaa lukujärjestys"), subtitle: String(localized: "Paperinen lukujärjestys tai näyttö"), icon: "camera.fill", color: AppColor.primary) {
        isShowingCamera = true
      }
      .disabled(isProcessing)
    }
    PhotosPicker(selection: $photoItem, matching: .images) {
      HStack(spacing: AppSpacing.md) {
        Image(systemName: "photo.on.rectangle.angled")
          .font(.system(size: 22, weight: .semibold))
          .foregroundColor(AppColor.detail)
          .frame(width: 54, height: 54)
          .background(RoundedRectangle(cornerRadius: AppRadius.button, style: .continuous).fill(AppColor.detail.opacity(0.12)))
        VStack(alignment: .leading, spacing: AppSpacing.xxs) {
          Text("Valitse kuvakaappaus").font(AppTypography.headline).foregroundColor(AppColor.textPrimary)
          Text("Viikkonäkymä koulun sovelluksesta").font(AppTypography.body).foregroundColor(AppColor.textSecondary)
        }
        Spacer()
        Image(systemName: "chevron.right").foregroundColor(AppColor.textSecondary)
      }
      .padding(AppSpacing.md)
      .background(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).fill(AppColor.card).appShadow(AppShadow.small))
    }
    .buttonStyle(.plain)
    .disabled(isProcessing)
  }

  // MARK: Week

  @ViewBuilder
  private var week: some View {
    let table = Timetable(childID: childID, lessons: lessons)
    let weekdays = Array(Set([1, 2, 3, 4, 5] + table.schoolWeekdays)).sorted()
    if lessons.isEmpty {
      EmptyState(
        systemImage: "tablecells",
        title: String(localized: "Ei lukujärjestystä"),
        message: String(localized: "Kuvaa lukujärjestys tai lisää tunnit käsin plus-napista.")
      )
    } else {
      if hasChanges {
        Pill(text: String(localized: "Tarkista ja tallenna"), systemImage: "exclamationmark.circle", color: AppColor.detail)
      }
      ForEach(weekdays, id: \.self) { weekday in
        let dayLessons = table.lessons(onWeekday: weekday)
        if !dayLessons.isEmpty || weekday <= 5 {
          SectionHeader(title: DateText.weekdayName(weekday).firstUppercased, count: dayLessons.count)
          Card {
            if dayLessons.isEmpty {
              Text("Ei tunteja").font(AppTypography.body).foregroundColor(AppColor.textSecondary)
            }
            ForEach(dayLessons) { lesson in
              Button { editing = lesson } label: {
                LessonRow(lesson: lesson)
              }
              .buttonStyle(.plain)
              if lesson.id != dayLessons.last?.id { Divider() }
            }
          }
        }
      }
    }
  }

  // MARK: Reading

  private func read(_ image: UIImage) {
    // The picture's text goes to the Tasan! service, so the same consent as for other photos comes first.
    guard DeviceSettings.aiConsentAccepted else {
      pendingImage = image
      // After the camera has closed, so the sheet can show.
      Task {
        try? await Task.sleep(for: .milliseconds(600))
        isShowingConsent = true
      }
      return
    }
    pendingImage = nil
    errorText = nil
    infoText = nil
    isProcessing = true
    Task {
      do {
        let found = try await service.timetable(in: image)
        if found.isEmpty {
          infoText = String(localized: "Kuvasta ei löytynyt lukujärjestystä. Kokeile kuvaa, jossa koko viikko näkyy suoraan edestä.")
        } else {
          lessons = found
          infoText = String(localized: "Löytyi \(found.count) tuntia. Tarkista ja korjaa napauttamalla, ja tallenna sitten.")
        }
      } catch {
        errorText = error.localizedDescription
      }
      isProcessing = false
    }
  }
}

struct LessonRow: View {
  let lesson: Lesson

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: AppSpacing.sm) {
      Text(timeText)
        .font(AppTypography.caption.monospacedDigit())
        .foregroundColor(AppColor.textSecondary)
        .frame(width: 92, alignment: .leading)
      Text(lesson.subject)
        .font(AppTypography.body)
        .foregroundColor(AppColor.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
      if let room = lesson.room, !room.isEmpty {
        Text(room).font(AppTypography.caption).foregroundColor(AppColor.textSecondary)
      }
    }
    .contentShape(Rectangle())
  }

  private var timeText: String {
    guard let start = lesson.startMinutes else { return "–" }
    guard let end = lesson.endMinutes, end > start else { return DateText.time(minutes: start) }
    return "\(DateText.time(minutes: start))–\(DateText.time(minutes: end))"
  }
}

/// One lesson: weekday, times, subject and room.
struct LessonEditorView: View {
  @Environment(\.dismiss) private var dismiss

  let onSave: (Lesson) -> Void
  let onDelete: (() -> Void)?

  @State private var lesson: Lesson
  @State private var hasTime: Bool
  @State private var start: Date
  @State private var end: Date

  init(lesson: Lesson, onSave: @escaping (Lesson) -> Void, onDelete: (() -> Void)?) {
    self.onSave = onSave
    self.onDelete = onDelete
    _lesson = State(initialValue: lesson)
    _hasTime = State(initialValue: lesson.startMinutes != nil)
    let today = Day.today()
    let startMinutes = lesson.startMinutes ?? 8 * 60 + 15
    _start = State(initialValue: today.date(minutes: startMinutes))
    _end = State(initialValue: today.date(minutes: lesson.endMinutes ?? startMinutes + 45))
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Oppiaine, esim. Matematiikka", text: $lesson.subject)
            .font(AppTypography.headline)
          Picker("Päivä", selection: $lesson.weekday) {
            ForEach(1...7, id: \.self) { weekday in
              Text(DateText.weekdayName(weekday).firstUppercased).tag(weekday)
            }
          }
          TextField("Luokka tai sali", text: Binding(get: { lesson.room ?? "" }, set: { lesson.room = $0.isEmpty ? nil : $0 }))
        }
        Section {
          Toggle("Kellonaika", isOn: $hasTime)
          if hasTime {
            DatePicker("Alkaa", selection: $start, displayedComponents: .hourAndMinute)
            DatePicker("Päättyy", selection: $end, displayedComponents: .hourAndMinute)
          }
        }
        if let onDelete {
          Section {
            Button("Poista tunti", role: .destructive) {
              onDelete()
              dismiss()
            }
          }
        }
      }
      .scrollContentBackground(.hidden)
      .background(AppColor.background)
      .navigationTitle(Text("Tunti"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Valmis") { save() }
            .disabled(lesson.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
  }

  private func save() {
    var edited = lesson
    edited.subject = lesson.subject.trimmingCharacters(in: .whitespacesAndNewlines)
    if hasTime {
      let startMinutes = Self.minutes(start)
      let endMinutes = Self.minutes(end)
      edited.startMinutes = startMinutes
      edited.endMinutes = endMinutes > startMinutes ? endMinutes : nil
    } else {
      edited.startMinutes = nil
      edited.endMinutes = nil
    }
    onSave(edited)
    dismiss()
  }

  private static func minutes(_ date: Date) -> Int {
    let parts = Calendar.finnish.dateComponents([.hour, .minute], from: date)
    return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
  }
}
