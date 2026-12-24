import SwiftUI
import TasanCore

/*
 * "Tasan! ehdottaa" on Today: preparation ideas for coming events,
 * tasks to move along with an event that moved, a row for what
 * Tasan! has learned about the family, and once, the question
 * whether to turn on suggestions from the AI service.
 */
struct SuggestionsSection: View {
  @Environment(AppModel.self) private var model
  @State private var isShowingMemory = false
  @State private var consentAsked = DeviceSettings.proactiveConsent != nil

  var body: some View {
    let suggestions = model.mySuggestions
    let learned = model.suggestedMemory.count

    VStack(alignment: .leading, spacing: AppSpacing.md) {
      if !consentAsked && ProactiveService.isAvailable && hasComingEvents {
        intro
      }

      if !suggestions.isEmpty {
        SectionHeader(title: String(localized: "Tasan! ehdottaa"), count: suggestions.count)
        ForEach(suggestions) { suggestion in
          SuggestionCard(suggestion: suggestion)
        }
      }

      if learned > 0 {
        Button { isShowingMemory = true } label: {
          Card {
            HStack(spacing: AppSpacing.sm) {
              Image(systemName: "brain.head.profile")
                .foregroundColor(AppColor.primaryForeground)
              Text("Tasan! oppi \(learned) uutta asiaa perheestä")
                .font(AppTypography.headline)
                .foregroundColor(AppColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
              Image(systemName: "chevron.right").foregroundColor(AppColor.textSecondary)
            }
          }
        }
        .buttonStyle(.plain)
      }
    }
    .sheet(isPresented: $isShowingMemory) {
      NavigationStack {
        FamilyMemoryView()
          .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Valmis") { isShowingMemory = false } }
          }
      }
    }
  }

  private var hasComingEvents: Bool {
    let today = Day.today()
    return model.state.tasks.contains { task in
      task.status == .open && task.responsibleID == model.meID && (task.eventDay.map { $0 > today.adding(days: 1) } ?? false)
    }
  }

  private var intro: some View {
    Card {
      Label("Ennakoiva Tasan!", systemImage: "sparkles")
        .font(AppTypography.headline)
        .foregroundColor(AppColor.textPrimary)
      Text("Tasan! voi katsoa tulevia menojasi ja ehdottaa, mitä kannattaa hoitaa etukäteen, kuten uimapuvun ostoa ennen rantalomaa. Menojen nimet, päivät, lasten iät ja koot sekä perheen muisti lähetetään Tasan!-palveluun (Claude-tekoäly). Lasten nimiä ei lähetetä.")
        .font(AppTypography.body)
        .foregroundColor(AppColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: AppSpacing.sm) {
        PrimaryButton(title: String(localized: "Ota käyttöön"), systemImage: "sparkles") {
          model.setProactive(true)
          consentAsked = true
        }
        SecondaryButton(title: String(localized: "Ei nyt")) {
          model.setProactive(false)
          consentAsked = true
        }
      }
    }
  }
}

struct SuggestionCard: View {
  @Environment(AppModel.self) private var model
  let suggestion: Suggestion

  var body: some View {
    let state = model.state
    let event = state.task(suggestion.taskID)
    Card {
      switch suggestion.kind {
      case .prepare:
        Label(String(localized: "Ennen: \(event.map(state.displayTitle(of:)) ?? "")"), systemImage: "sparkles")
          .font(AppTypography.caption.weight(.semibold))
          .foregroundColor(AppColor.primaryForeground)
        Text(suggestion.title ?? "")
          .font(AppTypography.headline)
          .foregroundColor(AppColor.textPrimary)
        if let detail = suggestion.detail {
          Text(detail).font(AppTypography.body).foregroundColor(AppColor.textSecondary)
        }
        if let day = prepareDay(event) {
          Pill(text: day.relativeText().firstUppercased, systemImage: "calendar", color: AppColor.detail)
        }
        if let reason = suggestion.reason {
          Text(reason).font(AppTypography.caption).foregroundColor(AppColor.textSecondary)
        }
        HStack(spacing: AppSpacing.sm) {
          PrimaryButton(title: String(localized: "Lisää tehtäväksi"), systemImage: "plus") { model.accept(suggestion) }
          SecondaryButton(title: String(localized: "Ei tarvita")) { model.dismiss(suggestion) }
        }

      case .followMove:
        let related = state.task(suggestion.relatedTaskID)
        Label(String(localized: "\(event.map(state.displayTitle(of:)) ?? "") siirtyi"), systemImage: "arrow.right.circle.fill")
          .font(AppTypography.caption.weight(.semibold))
          .foregroundColor(AppColor.detail)
        Text(verbatim: "\(slot(suggestion.fromDay, suggestion.fromMinutes)) → \(slot(suggestion.toDay, suggestion.toMinutes))")
          .font(AppTypography.body)
          .foregroundColor(AppColor.textSecondary)
        if suggestion.movesPreparation {
          Text("Siirretäänkö myös valmistelu?")
            .font(AppTypography.headline)
            .foregroundColor(AppColor.textPrimary)
        } else {
          Text("Siirretäänkö myös ”\(related.map(state.displayTitle(of:)) ?? "")”?")
            .font(AppTypography.headline)
            .foregroundColor(AppColor.textPrimary)
        }
        if let target = suggestion.relatedTarget {
          Text(verbatim: "\(slot(suggestion.relatedDay, suggestion.relatedMinutes)) → \(slot(target.day, target.minutes))")
            .font(AppTypography.body)
            .foregroundColor(AppColor.textSecondary)
        }
        if let related, related.responsibleID != model.meID, let adult = state.member(related.responsibleID) {
          Text("Vastuussa: \(adult.name). Muutos näkyy hänelle.")
            .font(AppTypography.caption)
            .foregroundColor(AppColor.textSecondary)
        }
        HStack(spacing: AppSpacing.sm) {
          PrimaryButton(title: String(localized: "Siirrä myös"), systemImage: "arrow.right") { model.accept(suggestion) }
          SecondaryButton(title: String(localized: "Ei")) { model.dismiss(suggestion) }
        }
      }
    }
  }

  private func prepareDay(_ event: FamilyTask?) -> Day? {
    guard let day = event?.eventDay else { return nil }
    return max(Day.today(), day.adding(days: -(suggestion.daysBefore ?? 0)))
  }

  private func slot(_ day: Day?, _ minutes: Int?) -> String {
    guard let day else { return "" }
    var text = day.relativeText()
    if let minutes { text += " " + String(localized: "klo \(DateText.time(minutes: minutes))") }
    return text
  }
}
