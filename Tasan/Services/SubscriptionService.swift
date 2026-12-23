import Foundation
import TasanCore
import os

/*
 * Fetches the family's subscribed calendars (iCalendar feeds from a
 * sports club, the school, a published work calendar). Each phone
 * fetches for itself and keeps the last good copy on disk, so the
 * family calendar works offline and a feed that is down for a day
 * changes nothing. Feeds are read, never written.
 */
@MainActor
final class SubscriptionService {
  enum FetchError: LocalizedError {
    case invalidAddress
    case http(Int)
    case notACalendar

    var errorDescription: String? {
      switch self {
      case .invalidAddress: return String(localized: "Osoite ei ole kalenterilinkki. Kopioi linkki, joka alkaa webcal:// tai https://.")
      case let .http(code): return String(localized: "Kalenterin haku epäonnistui (virhe \(code)). Tarkista linkki.")
      case .notACalendar: return String(localized: "Linkin takaa ei löytynyt kalenteria. Tarvitaan iCal- tai .ics-linkki.")
      }
    }
  }

  private struct Cached: Codable {
    var url: String
    var fetchedAt: Date
    var etag: String?
    var body: String
  }

  private let logger = Logger(subsystem: "fi.tasan.app", category: "subscriptions")
  private let directory: URL
  private var cache: [UUID: Cached] = [:]
  private var parsed: [UUID: [ICalendar.Event]] = [:]
  /// Last error per subscription, shown in settings.
  private(set) var errors: [UUID: String] = [:]

  init() {
    directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("subscriptions", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  func lastFetched(_ id: UUID) -> Date? { cached(id)?.fetchedAt }

  /// Downloads a feed and checks it is a calendar. Used when adding one, to show what it holds before saving.
  static func preview(_ address: String) async throws -> [CalendarOccurrence] {
    guard let url = CalendarSubscription.fetchURL(for: address) else { throw FetchError.invalidAddress }
    let (body, _) = try await download(url, etag: nil)
    guard let body else { throw FetchError.notACalendar }
    let start = Calendar.finnish.startOfDay(for: Date())
    return ICalendar.occurrences(of: ICalendar.parse(body), from: start, to: start.addingTimeInterval(120 * 86_400))
  }

  /// Fetches feeds older than `maxAge` (all of them with 0).
  func refresh(_ subscriptions: [CalendarSubscription], maxAge: TimeInterval = 3600) async {
    for subscription in subscriptions where subscription.enabled {
      let current = cached(subscription.id)
      if let current, current.url == subscription.url, Date().timeIntervalSince(current.fetchedAt) < maxAge { continue }
      guard let url = subscription.fetchURL else {
        errors[subscription.id] = FetchError.invalidAddress.localizedDescription
        continue
      }
      do {
        let sameFeed = current?.url == subscription.url
        let (body, etag) = try await Self.download(url, etag: sameFeed ? current?.etag : nil)
        // nil body = 304 Not Modified: keep the copy we have.
        let entry = Cached(url: subscription.url, fetchedAt: Date(), etag: etag, body: body ?? current?.body ?? "")
        store(entry, for: subscription.id)
        errors[subscription.id] = nil
      } catch {
        errors[subscription.id] = error.localizedDescription
        logger.error("Feed \(subscription.id) failed: \(error.localizedDescription)")
      }
    }
  }

  /// Occurrences of every enabled subscription in a range.
  func occurrences(for subscriptions: [CalendarSubscription], from start: Date, to end: Date) -> [UUID: [CalendarOccurrence]] {
    var result: [UUID: [CalendarOccurrence]] = [:]
    for subscription in subscriptions where subscription.enabled {
      guard let events = events(subscription.id) else { continue }
      result[subscription.id] = ICalendar.occurrences(of: events, from: start, to: end)
    }
    return result
  }

  func forget(_ id: UUID) {
    cache[id] = nil
    parsed[id] = nil
    errors[id] = nil
    try? FileManager.default.removeItem(at: fileURL(id))
  }

  // MARK: Private

  private static func download(_ url: URL, etag: String?) async throws -> (String?, String?) {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
    request.setValue("text/calendar, */*", forHTTPHeaderField: "Accept")
    if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
    let (data, response) = try await URLSession.shared.data(for: request)
    let http = response as? HTTPURLResponse
    let status = http?.statusCode ?? 0
    if status == 304 { return (nil, etag) }
    guard (200...299).contains(status) else { throw FetchError.http(status) }
    let body = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    guard body.contains("BEGIN:VCALENDAR") || body.contains("BEGIN:VEVENT") else { throw FetchError.notACalendar }
    return (body, http?.value(forHTTPHeaderField: "ETag"))
  }

  private func fileURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

  private func cached(_ id: UUID) -> Cached? {
    if let entry = cache[id] { return entry }
    guard let data = try? Data(contentsOf: fileURL(id)), let entry = try? JSONDecoder().decode(Cached.self, from: data) else { return nil }
    cache[id] = entry
    return entry
  }

  private func events(_ id: UUID) -> [ICalendar.Event]? {
    if let events = parsed[id] { return events }
    guard let entry = cached(id) else { return nil }
    let events = ICalendar.parse(entry.body)
    parsed[id] = events
    return events
  }

  private func store(_ entry: Cached, for id: UUID) {
    cache[id] = entry
    parsed[id] = nil
    if let data = try? JSONEncoder().encode(entry) {
      try? data.write(to: fileURL(id), options: .atomic)
    }
  }
}
