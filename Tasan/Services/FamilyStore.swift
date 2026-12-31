import Foundation
import TasanCore

/*
 * Local storage: the whole family state as one JSON file in
 * Application Support. A family has at most a few thousand small
 * records, so writing the file on each change is cheap, and the
 * same Codable values go to CloudKit as record payloads.
 */
struct FamilyStore {
  private let url: URL

  init(fileName: String = "family.json") {
    let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    url = directory.appendingPathComponent(fileName)
  }

  func load() -> FamilyState {
    guard let data = try? Data(contentsOf: url) else { return FamilyState() }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    return (try? decoder.decode(FamilyState.self, from: data)) ?? FamilyState()
  }

  func save(_ state: FamilyState) {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .millisecondsSince1970
    guard let data = try? encoder.encode(state) else { return }
    try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  func reset() {
    try? FileManager.default.removeItem(at: url)
  }
}

/// Small per-device settings that never sync.
enum DeviceSettings {
  private static let defaults = UserDefaults.standard

  /// Which family member uses this phone.
  static var currentMemberID: UUID? {
    get { defaults.string(forKey: "tasan.currentMemberID").flatMap(UUID.init(uuidString:)) }
    set { defaults.set(newValue?.uuidString, forKey: "tasan.currentMemberID") }
  }

  /// The user hid the "invite the other adult" card from the Today view (per phone); inviting stays in Settings.
  static let hideInviteCardKey = "tasan.hideInviteCard"

  static var shareBusyTitles: Bool {
    get { defaults.object(forKey: "tasan.shareBusyTitles") as? Bool ?? true }
    set { defaults.set(newValue, forKey: "tasan.shareBusyTitles") }
  }

  static var aiConsentAccepted: Bool {
    get { defaults.bool(forKey: "tasan.aiConsentAccepted") }
    set { defaults.set(newValue, forKey: "tasan.aiConsentAccepted") }
  }

  /// "Sano se" has its own consent, since speech recognition is a step the photo consent does not cover.
  static var voiceConsentAccepted: Bool {
    get { defaults.bool(forKey: "tasan.voiceConsentAccepted") }
    set { defaults.set(newValue, forKey: "tasan.voiceConsentAccepted") }
  }

  /// The language "Sano se" listens in: "fi-FI", "sv-FI" or "en-US"; nil = from the phone's languages.
  static var speechLanguage: String? {
    get { defaults.string(forKey: "tasan.speechLanguage") }
    set { defaults.set(newValue, forKey: "tasan.speechLanguage") }
  }

  static var lastMaintenanceDay: String? {
    get { defaults.string(forKey: "tasan.lastMaintenanceDay") }
    set { defaults.set(newValue, forKey: "tasan.lastMaintenanceDay") }
  }

  /// Transfer request ids already announced with a notification on this phone.
  static var notifiedTransferIDs: Set<String> {
    get { Set(defaults.stringArray(forKey: "tasan.notifiedTransfers") ?? []) }
    set { defaults.set(Array(newValue.suffix(500)), forKey: "tasan.notifiedTransfers") }
  }

  /// Follow-up events (a "Muistuta nyt", a handed-over task done) already announced on this phone.
  static var notifiedFollowUps: Set<String> {
    get { Set(defaults.stringArray(forKey: "tasan.notifiedFollowUps") ?? []) }
    set { defaults.set(Array(newValue.suffix(500)), forKey: "tasan.notifiedFollowUps") }
  }

  /// Accepted sending task text to Tasan!'s AI service for "Pilko askeliin".
  static var stepsConsentAccepted: Bool {
    get { defaults.bool(forKey: "tasan.stepsConsentAccepted") }
    set { defaults.set(newValue, forKey: "tasan.stepsConsentAccepted") }
  }

  /// "Ennakoiva Tasan!": nil = not asked yet, then the adult's answer. Sends coming events to the AI service.
  static var proactiveConsent: Bool? {
    get { defaults.object(forKey: "tasan.proactiveConsent") as? Bool }
    set { defaults.set(newValue, forKey: "tasan.proactiveConsent") }
  }

  static var lastPrepCheck: Date? {
    get { defaults.object(forKey: "tasan.lastPrepCheck") as? Date }
    set { defaults.set(newValue, forKey: "tasan.lastPrepCheck") }
  }

  /// "<task id>|<event day>" of events already sent for preparation ideas from this phone.
  static var askedPrepKeys: Set<String> {
    get { Set(defaults.stringArray(forKey: "tasan.askedPrepKeys") ?? []) }
    set { defaults.set(Array(newValue.sorted().suffix(500)), forKey: "tasan.askedPrepKeys") }
  }

  static var lastLearningDay: String? {
    get { defaults.string(forKey: "tasan.lastLearningDay") }
    set { defaults.set(newValue, forKey: "tasan.lastLearningDay") }
  }

  /// Which reminders this phone shows and when.
  static var reminders: ReminderSettings {
    get { defaults.data(forKey: "tasan.reminders").flatMap { try? JSONDecoder().decode(ReminderSettings.self, from: $0) } ?? ReminderSettings() }
    set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "tasan.reminders") }
  }
}
