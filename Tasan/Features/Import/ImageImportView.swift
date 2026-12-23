import PhotosUI
import SwiftUI
import TasanCore

/*
 * "Kuvasta tapahtuma tai tehtävä": photograph a school bulletin, a
 * party invitation or a note and get its events (with a
 * preparation day), to-dos and shopping items. On-device OCR, then
 * Tasan!'s own Claude service.
 */
struct ImageImportView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  @State private var image: UIImage?
  @State private var photoItem: PhotosPickerItem?
  @State private var isShowingCamera = false
  @State private var isShowingConsent = !DeviceSettings.aiConsentAccepted
  @State private var isProcessing = false
  @State private var found: CapturedItems?
  @State private var errorText: String?
  @State private var selected: ImportedEvent?

  private let service = EventExtractionService()

  var body: some View {
    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
          TitleSection(
            title: String(localized: "Kuvasta tapahtuma tai tehtävä"),
            subtitle: String(localized: "Koulun tiedote, synttärikutsu, lappu tai kuvakaappaus. Tasan! poimii tapahtumat, tehtävät ja ostokset.")
          )

          if let image {
            Image(uiImage: image)
              .resizable()
              .scaledToFit()
              .frame(maxHeight: 280)
              .frame(maxWidth: .infinity)
              .clipShape(RoundedRectangle(cornerRadius: AppRadius.image, style: .continuous))
              .overlay {
                if isProcessing { ProcessingOverlay(message: String(localized: "Luetaan kuvaa ja etsitään tapahtumia ja tehtäviä…")) }
              }
          }

          if UIImagePickerController.isSourceTypeAvailable(.camera) {
            ActionCard(title: String(localized: "Ota kuva"), subtitle: String(localized: "Kuvaa tiedote, kutsu tai lappu"), icon: "camera.fill", color: AppColor.primary) {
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
                Text("Valitse kuva").font(AppTypography.headline).foregroundColor(AppColor.textPrimary)
                Text("Kuvakaappaus koulun viestistä tai kutsusta").font(AppTypography.body).foregroundColor(AppColor.textSecondary)
              }
              Spacer()
              Image(systemName: "chevron.right").foregroundColor(AppColor.textSecondary)
            }
            .padding(AppSpacing.md)
            .background(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).fill(AppColor.card).appShadow(AppShadow.small))
          }
          .buttonStyle(.plain)
          .disabled(isProcessing)

          if let errorText {
            Text(errorText)
              .font(AppTypography.body)
              .foregroundColor(AppColor.error)
          }

          if let found {
            CapturedItemsList(items: found)
              .id(found.events.map(\.id) + found.tasks.map(\.id))
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Sulje") { dismiss() } }
      }
      .fullScreenCover(isPresented: $isShowingCamera) {
        ImagePicker(sourceType: .camera, onImagePicked: { process($0) })
          .ignoresSafeArea()
      }
      .onChange(of: photoItem) { _, item in
        guard let item else { return }
        Task {
          if let data = try? await item.loadTransferable(type: Data.self), let picked = UIImage(data: data) {
            process(picked)
          }
        }
      }
      .sheet(item: $selected) { event in
        let area = Self.guessArea(for: event, in: model.state)
        TaskEditorView(imported: event, areaID: area?.id, prepLeadDays: area?.kind.defaultLeadDays ?? 2)
      }
      .sheet(isPresented: $isShowingConsent) {
        AIConsentSheet(
          onAccept: {
            DeviceSettings.aiConsentAccepted = true
            isShowingConsent = false
          },
          onDecline: {
            isShowingConsent = false
            dismiss()
          }
        )
        .interactiveDismissDisabled()
      }
    }
  }

  private func process(_ picked: UIImage) {
    image = picked
    found = nil
    errorText = nil
    isProcessing = true
    Task {
      do {
        let items = try await service.capture(in: picked)
        // A single event and nothing else opens straight in the editor, as before.
        if items.events.count == 1 && items.tasks.isEmpty && items.shopping.isEmpty {
          selected = items.events.first
        }
        found = items
      } catch {
        errorText = error.localizedDescription
      }
      isProcessing = false
    }
  }

  /// A first guess of the area: Claude's suggestion, else words in the event. The user can change it in the editor.
  static func guessArea(for event: ImportedEvent, in state: FamilyState) -> Area? {
    guessArea(kind: event.areaKind, text: [event.title, event.notes ?? "", event.location ?? ""], in: state)
  }

  static func guessArea(kind: AreaKind?, text parts: [String], in state: FamilyState) -> Area? {
    if let kind,
       let area = state.areas.first(where: { $0.kind == kind && $0.enabled && $0.subjectMemberID == nil }) {
      return area
    }
    let text = parts.joined(separator: " ").lowercased()
    let rules: [(AreaKind, [String])] = [
      // Finnish, Swedish and English words, since a notice can be in any of them.
      (.parties, ["synttär", "syntymäpäiv", "juhla", "kutsu", "party", "birthday", "födelsedag", "kalas", "fest", "inbjudan", "invitation"]),
      (.hobbies, [
        "treeni", "harjoitu", "turnaus", "ottelu", "kisa", "leiri", "seura", "kerho", "tanssi", "uinti", "jalkapallo", "salibandy", "jääkiekko",
        "träning", "turnering", "match", "läger", "klubb", "dans", "simning", "fotboll", "innebandy", "ishockey",
        "practice", "training", "tournament", "camp", "club", "swimming", "football", "soccer", "hockey",
      ]),
      (.school, [
        "koulu", "päiväkoti", "luokka", "retki", "vanhempainilta", "opettaja", "valokuvaus", "eskari",
        "skola", "daghem", "förskola", "klass", "utflykt", "föräldramöte", "lärare", "fotografering",
        "school", "daycare", "class", "field trip", "parent", "teacher", "photo day",
      ]),
      (.holidays, [
        "joulu", "pääsiäi", "vappu", "halloween", "juhannus", "äitienpäivä", "isänpäivä",
        "julfest", "lucia", "påsk", "valborg", "midsommar", "morsdag", "farsdag", "christmas", "easter", "midsummer", "mother's day", "father's day",
      ]),
      (.clothing, ["vaate", "haalari", "kengät", "kirpputori", "kläder", "overall", "skor", "loppis", "clothes", "shoes", "flea market"]),
    ]
    guard let kind = rules.first(where: { _, words in words.contains { text.contains($0) } })?.0 else { return nil }
    return state.areas.first { $0.kind == kind && $0.enabled && $0.subjectMemberID == nil }
  }
}

/// Consent before any text leaves the phone.
struct AIConsentSheet: View {
  let onAccept: () -> Void
  let onDecline: () -> Void
  /// "Sano se": speech is turned into text by Apple before anything reaches Tasan!.
  var forVoice = false

  var body: some View {
    Screen {
      VStack(alignment: .leading, spacing: AppSpacing.lg) {
        Image(systemName: "sparkles")
          .font(.system(size: 26, weight: .semibold))
          .foregroundColor(AppColor.onSecondary)
          .frame(width: 60, height: 60)
          .background(Circle().fill(AppColor.secondary))
        Text("Ennen kuin aloitat")
          .font(.system(size: 30, weight: .bold))
          .foregroundColor(AppColor.textPrimary)
        Group {
          if forVoice {
            Text("Applen puheentunnistus muuttaa puheesi tekstiksi, puhelimella tai Applen palvelussa. Lajittelua varten teksti ja muutama laiteasetus (kieli, aikavyöhyke, kellonajan muoto) lähetetään Tasan!-palveluun, jossa sen käsittelee Anthropicin Claude-tekoäly.")
          } else {
            Text("Tasan! lukee kuvan tekstin puhelimellasi. Tapahtumien löytämiseksi teksti ja muutama laiteasetus (kieli, aikavyöhyke, kellonajan muoto) lähetetään Tasan!-palveluun, jossa sen käsittelee Anthropicin Claude-tekoäly.")
          }
        }
        .font(.body)
        .foregroundColor(AppColor.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
        Group {
          if forVoice {
            Text("Ääntä ei lähetetä Tasan!-palveluun. Tekstiä ei käytetä mainontaan eikä seurantaan.")
          } else {
            Text("Kuvaa ei lähetetä. Tekstiä ei käytetä mainontaan eikä seurantaan.")
          }
        }
        .font(.body)
        .foregroundColor(AppColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        PrimaryButton(title: String(localized: "Hyväksyn"), systemImage: "checkmark", action: onAccept)
        SecondaryButton(title: String(localized: "Ei nyt"), action: onDecline)
      }
      .padding(.top, AppSpacing.xl)
    }
  }
}
