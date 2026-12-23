import Foundation

/*
 * What the share extension hands to the app: a picture or a piece
 * of text shared from the school-home app (or anywhere else), kept
 * in the App Group container until the app reads homework from it.
 * The extension only stores and announces; reading happens in the
 * app, where the user picks the child and checks the result.
 */
enum HomeworkInbox {
  static let appGroup = "group.fi.tasan.app"
  /// userInfo key of the notification the extension posts.
  static let notificationKey = "homeworkInbox"

  enum Item: Equatable {
    case image(URL)
    case text(String)
  }

  private static var directory: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
      .appendingPathComponent("HomeworkInbox", isDirectory: true)
  }

  static func add(imageData: Data) throws {
    try write(imageData, extension: "jpg")
  }

  static func add(text: String) throws {
    try write(Data(text.utf8), extension: "txt")
  }

  private static func write(_ data: Data, extension fileExtension: String) throws {
    guard let directory else { throw CocoaError(.fileNoSuchFile) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let name = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString).\(fileExtension)"
    try data.write(to: directory.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  /// Everything waiting, oldest first.
  static func items() -> [Item] {
    guard let directory,
      let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    else { return [] }
    return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
      switch url.pathExtension {
      case "jpg": return .image(url)
      case "txt": return (try? String(contentsOf: url, encoding: .utf8)).map(Item.text)
      default: return nil
      }
    }
  }

  static var isEmpty: Bool { items().isEmpty }

  /// Empties the inbox once the app has taken the items in.
  static func clear() {
    guard let directory else { return }
    try? FileManager.default.removeItem(at: directory)
  }
}
