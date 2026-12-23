import SwiftUI
import TasanCore

/*
 * "Läksyapu": help for the parent with one homework item or exam.
 * What it asks, how to help without doing it for the child, and
 * for an exam a revision plan up to the exam day and a few
 * practice questions. Tasan!'s service gets the subject, the task,
 * the grade and the days left, never the child's name.
 */
struct HomeworkHelpView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let item: Homework

  @State private var help: HomeworkHelp?
  @State private var errorText: String?
  @State private var isLoading = false
  @State private var isShowingConsent = !DeviceSettings.aiConsentAccepted

  private let service = EventExtractionService()

  var body: some View {
    let today = Day.today()
    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
          VStack(alignment: .leading, spacing: AppSpacing.xxs) {
            HStack(spacing: AppSpacing.xs) {
              if item.kind == .exam {
                Pill(text: String(localized: "Koe"), systemImage: "graduationcap.fill", color: AppColor.detail)
              }
              Text(item.dueDay.relativeText(today: today).firstUppercased)
                .font(AppTypography.caption.weight(.semibold))
                .foregroundColor(AppColor.textSecondary)
            }
            Text(item.displayText)
              .font(AppTypography.title)
              .foregroundColor(AppColor.textPrimary)
              .fixedSize(horizontal: false, vertical: true)
          }

          if isLoading {
            ProcessingOverlay(message: String(localized: "Mietitään, miten voit auttaa…"))
              .frame(height: 160)
          }

          if let errorText {
            Text(errorText).font(AppTypography.body).foregroundColor(AppColor.error)
            SecondaryButton(title: String(localized: "Yritä uudelleen"), systemImage: "arrow.clockwise") { load() }
          }

          if let help {
            Card {
              Text(help.summary)
                .font(AppTypography.body)
                .foregroundColor(AppColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if !help.parentTips.isEmpty {
              SectionHeader(title: String(localized: "Näin voit auttaa"))
              Card { bulletList(help.parentTips, symbol: "lightbulb") }
            }

            if !help.studyPlan.isEmpty {
              SectionHeader(title: String(localized: "Kertaussuunnitelma"))
              Card {
                ForEach(help.studyPlan, id: \.self) { step in
                  VStack(alignment: .leading, spacing: 2) {
                    Text(today.adding(days: step.dayOffset).relativeText(today: today).firstUppercased)
                      .font(AppTypography.caption.weight(.semibold))
                      .foregroundColor(AppColor.textSecondary)
                    Text(step.task)
                      .font(AppTypography.body)
                      .foregroundColor(AppColor.textPrimary)
                      .fixedSize(horizontal: false, vertical: true)
                  }
                  if step != help.studyPlan.last { Divider() }
                }
              }
            }

            if !help.practiceQuestions.isEmpty {
              SectionHeader(title: String(localized: "Harjoituskysymyksiä"))
              Card { bulletList(help.practiceQuestions, symbol: "questionmark.bubble") }
            }

            Text("Läksyapu on tekoälyn ehdotus. Se ei näe oppikirjaa eikä opettajan ohjeita, joten tarkista yksityiskohdat kirjasta.")
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Sulje") { dismiss() } }
      }
      .sheet(isPresented: $isShowingConsent) {
        AIConsentSheet(
          onAccept: {
            DeviceSettings.aiConsentAccepted = true
            isShowingConsent = false
            load()
          },
          onDecline: {
            isShowingConsent = false
            dismiss()
          }
        )
        .interactiveDismissDisabled()
      }
      .onAppear {
        if DeviceSettings.aiConsentAccepted && help == nil { load() }
      }
    }
  }

  private func bulletList(_ lines: [String], symbol: String) -> some View {
    VStack(alignment: .leading, spacing: AppSpacing.xs) {
      ForEach(lines, id: \.self) { line in
        Label {
          Text(line)
            .font(AppTypography.body)
            .foregroundColor(AppColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
          Image(systemName: symbol).foregroundColor(AppColor.primary)
        }
      }
    }
  }

  private func load() {
    errorText = nil
    isLoading = true
    let grade = model.state.member(item.childID)?.schoolGrade
    Task {
      do {
        help = try await service.help(for: item, grade: grade)
      } catch {
        errorText = error.localizedDescription
      }
      isLoading = false
    }
  }
}
