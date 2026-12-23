import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/*
 * "Jaa Tasaniin": takes a screenshot or text shared from the
 * school-home app, leaves it in the homework inbox and posts a
 * notification that opens Tasan! on the import. Nothing leaves the
 * phone here; reading happens in the app after the user picks the
 * child.
 */
final class ShareViewController: UIViewController {
  private let status = ShareStatus()

  override func viewDidLoad() {
    super.viewDidLoad()
    let host = UIHostingController(rootView: ShareView(status: status, done: { [weak self] in self?.finish() }))
    addChild(host)
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(host.view)
    host.didMove(toParent: self)

    Task { await receive() }
  }

  private func receive() async {
    let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    var saved = 0
    for provider in providers {
      if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier), let data = await Self.imageData(from: provider) {
        if (try? HomeworkInbox.add(imageData: data)) != nil { saved += 1 }
      } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier), let text = await Self.text(from: provider) {
        if (try? HomeworkInbox.add(text: text)) != nil { saved += 1 }
      }
    }
    if saved > 0 { await announce() }
    status.state = saved > 0 ? .saved : .nothing
  }

  /// The picture as JPEG, whatever form the sharing app gives it in.
  private static func imageData(from provider: NSItemProvider) async -> Data? {
    guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) else { return nil }
    let image: UIImage?
    switch item {
    case let url as URL: image = (try? Data(contentsOf: url)).flatMap(UIImage.init(data:))
    case let data as Data: image = UIImage(data: data)
    case let picture as UIImage: image = picture
    default: image = nil
    }
    return image?.jpegData(compressionQuality: 0.9)
  }

  private static func text(from provider: NSItemProvider) async -> String? {
    guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) else { return nil }
    let text: String?
    switch item {
    case let value as String: text = value
    case let value as NSAttributedString: text = value.string
    case let data as Data: text = String(data: data, encoding: .utf8)
    case let url as URL: text = try? String(contentsOf: url, encoding: .utf8)
    default: text = nil
    }
    let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
  }

  /// An extension cannot open its app, so a notification takes the user there with one tap.
  private func announce() async {
    let content = UNMutableNotificationContent()
    content.title = String(localized: "Läksyt odottavat Tasanissa")
    content.body = String(localized: "Avaa, valitse lapsi ja tarkista läksyt ennen tallennusta.")
    content.sound = .default
    content.userInfo = [HomeworkInbox.notificationKey: true]
    let request = UNNotificationRequest(
      identifier: "homework.inbox",
      content: content,
      trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
    )
    try? await UNUserNotificationCenter.current().add(request)
  }

  private func finish() {
    extensionContext?.completeRequest(returningItems: nil)
  }
}

@MainActor
final class ShareStatus: ObservableObject {
  enum State { case working, saved, nothing }
  @Published var state: State = .working
}

struct ShareView: View {
  @ObservedObject var status: ShareStatus
  let done: () -> Void

  var body: some View {
    VStack(spacing: 16) {
      Spacer()
      switch status.state {
      case .working:
        ProgressView()
      case .saved:
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 48))
          .foregroundStyle(.green)
        Text("Tallennettu Tasaniin")
          .font(.title2.bold())
        Text("Avaa Tasan! ilmoituksesta tai sovelluksesta. Valitset siellä lapsen ja tarkistat läksyt ennen tallennusta.")
          .multilineTextAlignment(.center)
          .foregroundStyle(.secondary)
      case .nothing:
        Image(systemName: "questionmark.circle")
          .font(.system(size: 48))
          .foregroundStyle(.secondary)
        Text("Tästä ei löytynyt kuvaa eikä tekstiä.")
          .multilineTextAlignment(.center)
      }
      Spacer()
      Button(action: done) {
        Text("Valmis").frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
      .disabled(status.state == .working)
    }
    .padding(24)
  }
}
