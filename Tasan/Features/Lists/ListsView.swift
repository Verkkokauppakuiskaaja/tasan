import SwiftUI
import TasanCore

/// Navigation value for a list, so list screens don't collide with task screens.
struct ListRoute: Hashable, Identifiable {
  let id: UUID
}

/// Which kind of list the "new list" sheet makes.
struct NewListRequest: Identifiable {
  let kind: ListKind
  var id: String { kind.rawValue }
}

extension ListKind {
  /// Section heading on the Lists tab.
  var pluralTitle: String {
    switch self {
    case .checklist: return String(localized: "Listat")
    case .shopping: return String(localized: "Ostoslista")
    case .gear: return String(localized: "Varustelistat")
    case .note: return String(localized: "Muistiinpanot")
    case .infoCard: return String(localized: "Tietokortit")
    }
  }

  var newTitle: String {
    switch self {
    case .checklist: return String(localized: "Uusi lista")
    case .shopping: return String(localized: "Uusi ostoslista")
    case .gear: return String(localized: "Uusi varustelista")
    case .note: return String(localized: "Uusi muistiinpano")
    case .infoCard: return String(localized: "Uusi tietokortti")
    }
  }

  var color: Color {
    switch self {
    case .checklist: return AppColor.primary
    case .shopping: return AppColor.success
    case .gear: return AppColor.detail
    case .note: return Color(hexString: "C99A1C")
    case .infoCard: return Color(hexString: "9B51E0")
    }
  }
}

struct ListsView: View {
  @Environment(AppModel.self) private var model
  @State private var path: [ListRoute] = []
  @State private var newList: NewListRequest?

  private let sectionKinds: [ListKind] = [.checklist, .gear, .note, .infoCard]

  var body: some View {
    NavigationStack(path: $path) {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
          header
          shoppingCard
          if !model.state.children.isEmpty {
            ChoresCard()
          }

          ForEach(sectionKinds, id: \.self) { kind in
            let lists = model.state.lists(of: kind)
            if !lists.isEmpty {
              SectionHeader(title: kind.pluralTitle, count: nil)
              Card {
                ForEach(lists) { list in
                  NavigationLink(value: ListRoute(id: list.id)) { ListRow(list: list) }
                    .buttonStyle(.plain)
                  if list.id != lists.last?.id { Divider() }
                }
              }
            }
          }

          if sectionKinds.allSatisfy({ model.state.lists(of: $0).isEmpty }) {
            ideas
          }
        }
      }
      .navigationDestination(for: ListRoute.self) { ListDetailView(listID: $0.id) }
      .sheet(item: $newList) { request in
        NewListSheet(kind: request.kind) { id in path = [ListRoute(id: id)] }
      }
      .onAppear(perform: openRequestedList)
      .onChange(of: model.openedListID) { _, _ in openRequestedList() }
      .refreshable { await model.sync.syncNow() }
    }
  }

  private func openRequestedList() {
    guard let id = model.openedListID else { return }
    path = [ListRoute(id: id)]
    model.openedListID = nil
  }

  private var header: some View {
    HStack(spacing: AppSpacing.sm) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Listat")
          .font(AppTypography.largeTitle)
          .foregroundColor(AppColor.textPrimary)
        Text("Yhteiset listat, varusteet ja tärkeät tiedot")
          .font(AppTypography.caption)
          .foregroundColor(AppColor.textSecondary)
      }
      Spacer()
      Menu {
        ForEach(sectionKinds, id: \.self) { kind in
          Button(kind.newTitle, systemImage: kind.symbolName) { newList = NewListRequest(kind: kind) }
        }
      } label: {
        Image(systemName: "plus")
          .font(.system(size: 18, weight: .semibold))
          .foregroundColor(AppColor.textPrimary)
          .frame(width: 44, height: 44)
          .background(Circle().fill(AppColor.card))
          .appShadow(AppShadow.small)
      }
      .accessibilityLabel(String(localized: "Uusi lista"))
    }
  }

  /// The shopping list is always there, first.
  private var shoppingCard: some View {
    let list = model.state.lists(of: .shopping).first
    let open = list.map { model.state.items(in: $0.id).filter { !$0.isChecked } } ?? []
    let due = model.shoppingKnowledge.dueSuggestions(today: .today(), excluding: open.map(\.title))

    return Button {
      if let id = model.shoppingListID() { path = [ListRoute(id: id)] }
    } label: {
      HStack(alignment: .top, spacing: AppSpacing.sm) {
        Image(systemName: "cart.fill")
          .font(.system(size: 20, weight: .semibold))
          .foregroundColor(.white)
          .frame(width: 44, height: 44)
          .background(Circle().fill(AppColor.success))
        VStack(alignment: .leading, spacing: AppSpacing.xxs) {
          HStack {
            Text(list?.displayTitle ?? ListKind.shopping.title)
              .font(AppTypography.headline)
              .foregroundColor(AppColor.textPrimary)
            Badge(value: open.count)
          }
          Text(open.isEmpty ? String(localized: "Tyhjä. Lisää ostoksia, niin ne järjestyvät kaupan hyllyjen mukaan.") : open.prefix(6).map(\.displayTitle).joined(separator: ", "))
            .font(AppTypography.caption)
            .foregroundColor(AppColor.textSecondary)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
          if !due.isEmpty {
            Label(String(localized: "Taas aika ostaa? \(due.prefix(3).map(\.title).joined(separator: ", "))"), systemImage: "arrow.clockwise")
              .font(.caption.weight(.semibold))
              .foregroundColor(AppColor.success)
              .lineLimit(1)
          }
        }
        Spacer()
        Image(systemName: "chevron.right")
          .font(.footnote.weight(.semibold))
          .foregroundColor(AppColor.textSecondary)
          .padding(.top, AppSpacing.xs)
      }
      .padding(AppSpacing.md)
      .background(
        RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
          .fill(AppColor.card)
          .appShadow(AppShadow.small)
      )
    }
    .buttonStyle(.plain)
  }

  private var ideas: some View {
    VStack(alignment: .leading, spacing: AppSpacing.sm) {
      SectionHeader(title: String(localized: "Aloita valmiista"), count: nil)
      Card {
        ForEach([ListKind.gear, .infoCard, .checklist, .note], id: \.self) { kind in
          Button { newList = NewListRequest(kind: kind) } label: {
            HStack(spacing: AppSpacing.sm) {
              ListIcon(symbolName: kind.symbolName, color: kind.color)
              VStack(alignment: .leading, spacing: 2) {
                Text(kind.newTitle)
                  .font(AppTypography.bodyMedium)
                  .foregroundColor(AppColor.textPrimary)
                Text(idea(for: kind))
                  .font(AppTypography.caption)
                  .foregroundColor(AppColor.textSecondary)
                  .multilineTextAlignment(.leading)
              }
              Spacer()
            }
          }
          .buttonStyle(.plain)
          if kind != .note { Divider() }
        }
      }
    }
  }

  private func idea(for kind: ListKind) -> String {
    switch kind {
    case .gear: return String(localized: "Futistreenit, uimahalli, mökkiviikonloppu, rantaloma")
    case .infoCard: return String(localized: "Neuvola, koulu, valmentaja, allergiat, hoitajan ohjeet")
    case .checklist: return String(localized: "Lahjaideat, kesän tekemiset, korjattavaa kotona")
    case .note: return String(localized: "Mitä tahansa, mikä molempien pitää muistaa")
    case .shopping: return ""
    }
  }
}

struct ListIcon: View {
  let symbolName: String
  let color: Color
  var size: CGFloat = 36

  var body: some View {
    Image(systemName: symbolName)
      .font(.system(size: size * 0.45, weight: .semibold))
      .foregroundColor(color)
      .frame(width: size, height: size)
      .background(Circle().fill(color.opacity(0.14)))
  }
}

struct ListRow: View {
  @Environment(AppModel.self) private var model
  let list: FamilyList

  var body: some View {
    HStack(spacing: AppSpacing.sm) {
      ListIcon(symbolName: list.symbolName, color: list.kind.color)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: AppSpacing.xxs) {
          if list.pinned {
            Image(systemName: "pin.fill")
              .font(.caption2)
              .foregroundColor(AppColor.textSecondary)
          }
          Text(list.displayTitle)
            .font(AppTypography.bodyMedium)
            .foregroundColor(AppColor.textPrimary)
            .lineLimit(1)
        }
        if let subtitle {
          Text(subtitle)
            .font(AppTypography.caption)
            .foregroundColor(AppColor.textSecondary)
            .lineLimit(1)
        }
      }
      Spacer()
      if let subject = model.state.member(list.subjectMemberID) {
        MemberAvatar(member: subject, size: 24)
      }
      Image(systemName: "chevron.right")
        .font(.footnote.weight(.semibold))
        .foregroundColor(AppColor.textSecondary)
    }
    .contentShape(Rectangle())
  }

  private var subtitle: String? {
    switch list.kind {
    case .checklist, .shopping:
      let progress = model.state.listProgress(list.id)
      let open = progress.total - progress.checked
      return progress.total == 0 ? String(localized: "Tyhjä") : String(localized: "\(open) jäljellä")
    case .gear:
      let progress = model.state.listProgress(list.id)
      return progress.checked == 0
        ? String(localized: "\(progress.total) tavaraa")
        : String(localized: "\(progress.checked)/\(progress.total) pakattu")
    case .note:
      let text = list.body.trimmingCharacters(in: .whitespacesAndNewlines)
      return text.isEmpty ? nil : text.replacingOccurrences(of: "\n", with: " ")
    case .infoCard:
      let filled = list.fields.filter { !$0.value.isEmpty }
      return filled.isEmpty ? nil : filled.prefix(2).map(\.value).joined(separator: " · ")
    }
  }
}

/// Opens the right screen for a list's kind.
struct ListDetailView: View {
  @Environment(AppModel.self) private var model
  let listID: UUID

  var body: some View {
    if let list = model.state.list(listID) {
      switch list.kind {
      case .shopping: ShoppingListView(listID: listID)
      case .checklist, .gear: ChecklistView(listID: listID)
      case .note: NoteView(listID: listID)
      case .infoCard: InfoCardView(listID: listID)
      }
    } else {
      EmptyState(
        systemImage: "questionmark",
        title: String(localized: "Listaa ei löydy"),
        message: String(localized: "Se on ehkä poistettu toisella puhelimella.")
      )
    }
  }
}
