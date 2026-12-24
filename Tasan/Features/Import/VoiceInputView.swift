import SwiftUI
import TasanCore

/*
 * "Sano se": say what has to be remembered, in one go: "Eetun
 * synttärit lauantaina kahdelta, pitää ostaa lahja, ja kaupasta
 * maitoa ja leipää." Apple's speech recognition writes it down,
 * the text can be corrected, and Tasan!'s service sorts it into
 * events, to-dos and shopping items for checking before saving.
 */
struct VoiceInputView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  @State private var transcriber = SpeechTranscriber()
  @State private var isShowingConsent = !DeviceSettings.voiceConsentAccepted
  @State private var isProcessing = false
  @State private var found: CapturedItems?
  @State private var errorText: String?
  @FocusState private var isEditing: Bool

  private let service = EventExtractionService()

  var body: some View {
    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
          TitleSection(
            title: String(localized: "Sano se"),
            subtitle: String(localized: "Kerro, mitä pitää muistaa: menot, tehtävät, ostokset ja pysyvät asiat kuten allergiat. Tasan! lajittelee ne puolestasi.")
          )

          if found == nil {
            recorder
          }

          if let errorText = errorText ?? transcriber.errorText {
            Text(errorText).font(AppTypography.body).foregroundColor(AppColor.error)
          }

          if isProcessing {
            ProcessingOverlay(message: String(localized: "Lajitellaan…"))
              .frame(height: 140)
          }

          if let found {
            Card {
              Text(transcriber.transcript)
                .font(AppTypography.body)
                .foregroundColor(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            CapturedItemsList(items: found)
              .id(found.events.map(\.id) + found.tasks.map(\.id))
            SecondaryButton(title: String(localized: "Sano lisää"), systemImage: "mic") {
              self.found = nil
              transcriber.transcript = ""
            }
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Sulje") { dismiss() } }
        ToolbarItem(placement: .primaryAction) {
          Menu {
            Picker("Puhekieli", selection: Binding(get: { transcriber.language }, set: { transcriber.setLanguage($0) })) {
              ForEach(SpeechTranscriber.languages) { language in
                Text(verbatim: language.name).tag(language.id)
              }
            }
          } label: {
            Label("Puhekieli", systemImage: "globe")
          }
          .disabled(transcriber.isRecording)
        }
      }
      .sheet(isPresented: $isShowingConsent) {
        AIConsentSheet(
          onAccept: {
            DeviceSettings.voiceConsentAccepted = true
            isShowingConsent = false
          },
          onDecline: {
            isShowingConsent = false
            dismiss()
          },
          forVoice: true
        )
        .interactiveDismissDisabled()
      }
      .onDisappear { transcriber.cancel() }
    }
  }

  // MARK: Recording

  @ViewBuilder
  private var recorder: some View {
    @Bindable var transcriber = transcriber
    VStack(spacing: AppSpacing.sm) {
      Button {
        isEditing = false
        Task { await transcriber.toggle() }
      } label: {
        Image(systemName: transcriber.isRecording ? "stop.fill" : "mic.fill")
          .font(.system(size: 34, weight: .semibold))
          .foregroundColor(.white)
          .frame(width: 96, height: 96)
          .background(Circle().fill(transcriber.isRecording ? AppColor.error : AppColor.primary))
          .appShadow(AppShadow.small)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(transcriber.isRecording ? Text("Lopeta sanelu") : Text("Aloita sanelu"))
      .disabled(isProcessing)

      Group {
        if transcriber.isRecording {
          Text("Kuuntelen… Napauta, kun olet valmis.")
        } else {
          Text("Napauta ja puhu")
        }
      }
      .font(AppTypography.caption)
      .foregroundColor(AppColor.textSecondary)
    }
    .frame(maxWidth: .infinity)

    Card {
      TextField("Esim. Eetun synttärit lauantaina kahdelta, osta lahja. Kaupasta maitoa ja leipää.", text: $transcriber.transcript, axis: .vertical)
        .font(AppTypography.body)
        .lineLimit(4...12)
        .focused($isEditing)
    }

    PrimaryButton(title: String(localized: "Lajittele"), systemImage: "sparkles") {
      sort()
    }
    .disabled(isProcessing || transcriber.isRecording || transcriber.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }

  private func sort() {
    isEditing = false
    errorText = nil
    isProcessing = true
    let text = transcriber.transcript
    Task {
      do {
        let items = try await service.items(inText: text, source: .voice)
        if items.isEmpty {
          errorText = ExtractionError.nothingFound.localizedDescription
        } else {
          found = items
        }
      } catch {
        errorText = error.localizedDescription
      }
      isProcessing = false
    }
  }
}
