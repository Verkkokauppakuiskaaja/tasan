import SwiftUI
import TasanCore

/*
 * Delegation in steps and its follow-up (TasanCore/Delegation.swift):
 * writing the steps when handing a task over, ticking them off,
 * and the delegator's view of how handed-over tasks are doing.
 */

extension InstructionStyle {
  var title: String {
    switch self {
    case .brief: return String(localized: "Lyhyesti")
    case .detailed: return String(localized: "Tarkasti")
    case .relaxed: return String(localized: "Rennosti")
    }
  }

  var explanation: String {
    switch self {
    case .brief: return String(localized: "Muutama lyhyt askel, ei selityksiä.")
    case .detailed: return String(localized: "Jokaisesta askeleesta mitä, missä ja miten, kuin ensimmäistä kertaa.")
    case .relaxed: return String(localized: "Lämpimästi ja kevyesti, perustelujen kanssa.")
    }
  }
}

extension FamilyTask {
  /// "2/5 askelta", for rows and notifications.
  var stepProgressText: String? {
    stepProgress.map { String(localized: "\($0.done)/\($0.total) askelta") }
  }
}

// MARK: - Writing steps

/// Editable steps, with "Pilko askeliin" writing them for the receiver in the way they like instructions.
struct StepsEditor: View {
  @Environment(AppModel.self) private var model
  @Binding var steps: [TaskStep]
  /// The task the steps are for, with the title and notes as currently typed.
  let task: FamilyTask
  let title: String
  let notes: String?
  let recipient: Member?
  /// Receives the short message written with the steps.
  var onMessage: ((String) -> Void)? = nil

  @State private var isLoading = false
  @State private var isAskingConsent = false
  @State private var service = TaskStepService()

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.sm) {
      if let recipient {
        Text("\(recipient.name) haluaa ohjeet: \(recipient.preferredInstructionStyle.title.lowercased())")
          .font(AppTypography.caption)
          .foregroundColor(AppColor.textSecondary)
      }

      ForEach($steps) { $step in
        HStack(alignment: .top, spacing: AppSpacing.sm) {
          Text(verbatim: "\((steps.firstIndex(where: { $0.id == step.id }) ?? 0) + 1).")
            .font(AppTypography.bodyMedium)
            .foregroundColor(AppColor.textSecondary)
            .frame(minWidth: 22, alignment: .trailing)
          VStack(alignment: .leading, spacing: 2) {
            TextField("Askel", text: $step.title, axis: .vertical)
              .font(AppTypography.bodyMedium)
            TextField("Lisätieto (vapaaehtoinen)", text: Binding(get: { step.detail ?? "" }, set: { step.detail = $0.isEmpty ? nil : $0 }), axis: .vertical)
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
          }
          Button {
            steps.removeAll { $0.id == step.id }
          } label: {
            Image(systemName: "minus.circle")
              .foregroundColor(AppColor.textSecondary)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text("Poista askel"))
        }
      }

      HStack {
        Button("Lisää askel", systemImage: "plus") {
          steps.append(TaskStep(title: ""))
        }
        Spacer()
        if TaskStepService.isAvailable {
          Button {
            if DeviceSettings.stepsConsentAccepted { suggest() } else { isAskingConsent = true }
          } label: {
            if isLoading {
              ProgressView()
            } else {
              Label(steps.isEmpty ? String(localized: "Pilko askeliin") : String(localized: "Kirjoita uudelleen"), systemImage: "sparkles")
            }
          }
          .disabled(isLoading || title.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
      .font(AppTypography.caption.weight(.semibold))
      .buttonStyle(.borderless)
    }
    .alert("Pilko askeliin tekoälyllä", isPresented: $isAskingConsent) {
      Button("Hyväksyn") {
        DeviceSettings.stepsConsentAccepted = true
        suggest()
      }
      Button("Ei nyt", role: .cancel) {}
    } message: {
      Text("Tehtävän nimi, lisätiedot, päivät sekä vastaanottajan nimi ja ohjetyyli lähetetään Tasan!-palveluun, jossa Anthropicin Claude-tekoäly kirjoittaa askeleet. Tietoja ei käytetä mainontaan eikä seurantaan.")
    }
  }

  private func suggest() {
    isLoading = true
    Task {
      defer { isLoading = false }
      do {
        let suggestion = try await service.suggestSteps(
          for: task, title: title, notes: notes, recipient: recipient, from: model.me, state: model.state
        )
        steps = suggestion.steps
        if let message = suggestion.message { onMessage?(message) }
      } catch {
        model.errorMessage = error.localizedDescription
      }
    }
  }
}

/// "Muokkaa askeleita" from the task view.
struct StepsSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let task: FamilyTask
  @State private var steps: [TaskStep] = []

  var body: some View {
    let state = model.state
    NavigationStack {
      Form {
        Section {
          StepsEditor(
            steps: $steps, task: task, title: state.displayTitle(of: task), notes: state.displayNotes(of: task),
            recipient: state.member(task.responsibleID)
          )
        } footer: {
          Text("Askeleet näkyvät molemmille. Kuka tahansa voi ruksia ne tehdyiksi.")
        }
      }
      .navigationTitle("Askeleet")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Tallenna") {
            model.setSteps(steps, on: task.id)
            dismiss()
          }
        }
      }
      .onAppear { steps = task.steps ?? [] }
    }
  }
}

// MARK: - Doing the steps

/// The task's steps as a checklist.
struct StepsCard: View {
  @Environment(AppModel.self) private var model
  let task: FamilyTask
  @State private var isEditing = false

  var body: some View {
    let steps = task.steps ?? []
    Card {
      HStack {
        Text("Askeleet")
          .font(AppTypography.headline)
        Spacer()
        if let progress = task.stepProgressText {
          Text(progress)
            .font(AppTypography.caption.weight(.semibold))
            .foregroundColor(AppColor.textSecondary)
        }
      }
      if steps.isEmpty {
        Text("Pilko tehtävä askeliin, niin sen voi antaa toiselle ilman selittelyä.")
          .font(AppTypography.body)
          .foregroundColor(AppColor.textSecondary)
      }
      ForEach(steps) { step in
        Button {
          model.setStep(step.id, done: !step.isDone, on: task.id)
        } label: {
          HStack(alignment: .top, spacing: AppSpacing.sm) {
            Image(systemName: step.isDone ? "checkmark.circle.fill" : "circle")
              .font(.title3)
              .foregroundColor(step.isDone ? AppColor.success : AppColor.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
              Text(step.title)
                .font(AppTypography.bodyMedium)
                .foregroundColor(step.isDone ? AppColor.textSecondary : AppColor.textPrimary)
                .strikethrough(step.isDone)
              if let detail = step.detail {
                Text(detail)
                  .font(AppTypography.caption)
                  .foregroundColor(AppColor.textSecondary)
              }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(task.status != .open)
      }
      if task.status == .open {
        Button(steps.isEmpty ? String(localized: "Lisää askeleet") : String(localized: "Muokkaa askeleita"), systemImage: steps.isEmpty ? "list.number" : "pencil") {
          isEditing = true
        }
        .font(AppTypography.caption.weight(.semibold))
        .foregroundColor(AppColor.primaryForeground)
      }
    }
    .sheet(isPresented: $isEditing) { StepsSheet(task: task) }
  }
}

// MARK: - Follow-up

extension FollowUp.Status {
  var text: String {
    switch self {
    case .awaitingAnswer: return String(localized: "Odottaa vastausta")
    case .untaken: return String(localized: "Kukaan ei ole vielä ottanut")
    case .upcoming: return String(localized: "Tulossa")
    case .dueToday: return String(localized: "Tänään")
    case let .late(days): return String(localized: "Myöhässä \(days) pv")
    case .done: return String(localized: "Hoidettu")
    }
  }

  var color: Color {
    switch self {
    case .late: return AppColor.error
    case .awaitingAnswer, .untaken, .dueToday: return AppColor.detail
    case .upcoming: return AppColor.textSecondary
    case .done: return AppColor.success
    }
  }
}

/// On the delegator's task view: Tasan! follows this up, with "Muistuta nyt" for when it cannot wait.
struct FollowUpCard: View {
  @Environment(AppModel.self) private var model
  let task: FamilyTask

  var body: some View {
    let state = model.state
    let assignee = state.member(task.responsibleID)?.name ?? ""
    let canNudge = model.meID.map { state.canNudge(task, actorID: $0) } ?? false
    Card {
      Label("Seuranta", systemImage: "bell.badge")
        .font(AppTypography.caption.weight(.semibold))
        .foregroundColor(AppColor.primaryForeground)
      Text("Tasan! muistuttaa puolestasi: \(assignee) saa muistutuksen edellisenä iltana ja muutamana iltana, jos tehtävä jää kesken. Saat tiedon, kun se on hoidettu.")
        .font(AppTypography.body)
        .foregroundColor(AppColor.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
      if let nudged = task.nudgedAt {
        Text("Muistutettu viimeksi \(nudged.formatted(.dateTime.weekday().hour().minute()))")
          .font(AppTypography.caption)
          .foregroundColor(AppColor.textSecondary)
      }
      SecondaryButton(title: String(localized: "Muistuta nyt"), systemImage: "bell") {
        model.nudge(task.id)
      }
      .disabled(!canNudge)
    }
  }
}

/// "Seuranta" on the Today view: what this user handed over and how each is doing.
struct FollowUpSection: View {
  @Environment(AppModel.self) private var model
  let items: [FollowUp]

  var body: some View {
    let state = model.state
    SectionHeader(title: String(localized: "Seuranta"), subtitle: String(localized: "Tasan! muistuttaa puolestasi"))
    Card {
      ForEach(items) { item in
        NavigationLink(value: item.task.id) {
          HStack(alignment: .top, spacing: AppSpacing.sm) {
            MemberAvatar(member: state.member(item.assigneeID), size: 34)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
              Text(state.displayTitle(of: item.task))
                .font(AppTypography.bodyMedium)
                .foregroundColor(AppColor.textPrimary)
                .strikethrough(item.status == .done)
                .multilineTextAlignment(.leading)
              HStack(spacing: AppSpacing.xs) {
                Text(item.status.text)
                  .foregroundColor(item.status.color)
                if let progress = item.task.stepProgressText {
                  Text(verbatim: "·")
                  Text(progress)
                }
                if let day = item.task.actionDay, item.status != .done {
                  Text(verbatim: "·")
                  Text(day.relativeText())
                }
              }
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
            }
            Spacer(minLength: 0)
          }
          .padding(.vertical, AppSpacing.xxs)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if item.id != items.last?.id { Divider() }
      }
    }
  }
}
