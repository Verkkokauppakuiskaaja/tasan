import SwiftUI
import TasanCore

/// The invited adult or child opened the link: pick your own profile, or add yourself as an adult.
struct JoinFamilyView: View {
  @Environment(AppModel.self) private var model
  @State private var newName = ""
  @State private var color = Member.palette[1]

  private var unclaimedAdults: [Member] {
    model.state.adults.filter { $0.cloudUserID == nil }
  }

  private var unclaimedChildren: [Member] {
    model.state.children.filter { $0.cloudUserID == nil }
  }

  var body: some View {
    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
          Wordmark(fontSize: 40)
            .frame(maxWidth: .infinity)
            .padding(.top, AppSpacing.xl)

          if model.state.family == nil {
            VStack(spacing: AppSpacing.md) {
              ProgressView()
              Text("Haetaan perheen tietoja iCloudista…")
                .font(AppTypography.body)
                .foregroundColor(AppColor.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, AppSpacing.xxl)
          } else {
            TitleSection(
              title: String(localized: "Tervetuloa perheeseen \(model.state.family?.name ?? "")"),
              subtitle: String(localized: "Kuka sinä olet? Valitse oma profiilisi tai lisää itsesi.")
            )

            ForEach(unclaimedAdults) { adult in
              profileButton(adult, detail: nil)
            }

            if !unclaimedChildren.isEmpty {
              SectionHeader(title: String(localized: "Lapset"), count: nil)
              ForEach(unclaimedChildren) { child in
                profileButton(child, detail: String(localized: "Lasten oma näkymä: kotityöt, läksyt ja pakkauslistat"))
              }
            }

            Card {
              LabeledField("Uusi aikuinen", text: $newName, prompt: "Sinun nimesi")
              ColorPickerRow(selection: $color)
              PrimaryButton(title: String(localized: "Lisää minut"), systemImage: "person.badge.plus") {
                model.claim(nil, newName: newName.trimmingCharacters(in: .whitespaces), color: color)
              }
              .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
          }
        }
      }
    }
  }

  private func profileButton(_ member: Member, detail: String?) -> some View {
    Button {
      model.claim(member.id)
    } label: {
      HStack(spacing: AppSpacing.md) {
        MemberAvatar(member: member, size: 44)
        VStack(alignment: .leading, spacing: 2) {
          Text("Olen \(member.name)")
            .font(AppTypography.headline)
            .foregroundColor(AppColor.textPrimary)
          if let detail {
            Text(detail)
              .font(AppTypography.caption)
              .foregroundColor(AppColor.textSecondary)
              .multilineTextAlignment(.leading)
          }
        }
        Spacer()
        Image(systemName: "chevron.right").foregroundColor(AppColor.textSecondary)
      }
      .padding(AppSpacing.md)
      .background(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).fill(AppColor.card))
    }
    .buttonStyle(.plain)
  }
}
