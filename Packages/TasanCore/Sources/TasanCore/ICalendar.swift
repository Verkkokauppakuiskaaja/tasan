import Foundation

/*
 * A small iCalendar (RFC 5545) reader for subscribed calendars:
 * a sports club's game schedule, a school's term calendar or a
 * published work calendar. It reads VEVENTs, unfolds lines,
 * resolves time zones (including Outlook's Windows zone names)
 * and expands the recurrence rules such feeds actually use:
 * DAILY, WEEKLY with BYDAY, MONTHLY by day or by "2nd Saturday",
 * YEARLY, with INTERVAL, COUNT, UNTIL, EXDATE and moved or
 * cancelled single instances (RECURRENCE-ID).
 */
public enum ICalendar {
  /// One VEVENT as written in the feed.
  public struct Event: Equatable, Sendable {
    public var uid: String
    public var summary: String
    public var location: String?
    public var notes: String?
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var isCancelled: Bool
    public var rule: RecurrenceRule?
    public var exceptionDates: [Date]
    /// Set on an instance that overrides one occurrence of a recurring event.
    public var recurrenceID: Date?
    /// Time zone the event's wall-clock times are in, for recurrence math.
    public var timeZone: TimeZone
  }

  public struct RecurrenceRule: Equatable, Sendable {
    public enum Frequency: String, Sendable { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }

    public var frequency: Frequency
    public var interval: Int = 1
    public var count: Int?
    public var until: Date?
    /// (ordinal, ISO weekday 1 = Monday). Ordinal 0 = every such weekday.
    public var byDay: [(Int, Int)] = []
    public var byMonthDay: [Int] = []

    public static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.frequency == rhs.frequency && lhs.interval == rhs.interval && lhs.count == rhs.count && lhs.until == rhs.until
        && lhs.byDay.map { "\($0.0)/\($0.1)" } == rhs.byDay.map { "\($0.0)/\($0.1)" } && lhs.byMonthDay == rhs.byMonthDay
    }
  }

  // MARK: Parsing

  public static func parse(_ text: String) -> [Event] {
    var events: [Event] = []
    var current: [(name: String, params: [String: String], value: String)]?
    var depth = 0  // nested components inside a VEVENT (VALARM)

    for line in unfold(text) {
      let property = parseLine(line)
      switch (property.name, property.value.uppercased()) {
      case ("BEGIN", "VEVENT"):
        current = []
        depth = 0
      case ("BEGIN", _) where current != nil:
        depth += 1
      case ("END", "VEVENT"):
        if let properties = current, let event = makeEvent(properties) { events.append(event) }
        current = nil
      case ("END", _) where current != nil:
        depth -= 1
      default:
        if depth == 0 { current?.append(property) }
      }
    }
    return events
  }

  private static func makeEvent(_ properties: [(name: String, params: [String: String], value: String)]) -> Event? {
    func first(_ name: String) -> (params: [String: String], value: String)? {
      properties.first { $0.name == name }.map { ($0.params, $0.value) }
    }
    guard let startProperty = first("DTSTART"), let (start, isAllDay, zone) = parseDate(startProperty.value, params: startProperty.params) else {
      return nil
    }
    var end: Date
    if let endProperty = first("DTEND"), let parsed = parseDate(endProperty.value, params: endProperty.params) {
      end = parsed.0
    } else if let duration = first("DURATION").flatMap({ parseDuration($0.value) }) {
      end = start.addingTimeInterval(duration)
    } else {
      end = isAllDay ? start.addingTimeInterval(86_400) : start
    }
    if end < start { end = start }

    var exceptions: [Date] = []
    for property in properties where property.name == "EXDATE" {
      for part in property.value.split(separator: ",") {
        if let date = parseDate(String(part), params: property.params)?.0 { exceptions.append(date) }
      }
    }

    return Event(
      uid: first("UID")?.value ?? "\(start.timeIntervalSince1970)|\(first("SUMMARY")?.value ?? "")",
      summary: unescape(first("SUMMARY")?.value ?? ""),
      location: first("LOCATION").map { unescape($0.value) }.flatMap { $0.isEmpty ? nil : $0 },
      notes: first("DESCRIPTION").map { unescape($0.value) }.flatMap { $0.isEmpty ? nil : $0 },
      start: start,
      end: end,
      isAllDay: isAllDay,
      isCancelled: first("STATUS")?.value.uppercased() == "CANCELLED",
      rule: first("RRULE").flatMap { parseRule($0.value, zone: zone) },
      exceptionDates: exceptions,
      recurrenceID: first("RECURRENCE-ID").flatMap { parseDate($0.value, params: $0.params)?.0 },
      timeZone: zone
    )
  }

  static func unfold(_ text: String) -> [String] {
    var lines: [String] = []
    for raw in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
      if let first = raw.first, first == " " || first == "\t", !lines.isEmpty {
        lines[lines.count - 1] += raw.dropFirst()
      } else if !raw.isEmpty {
        lines.append(String(raw))
      }
    }
    return lines
  }

  static func parseLine(_ line: String) -> (name: String, params: [String: String], value: String) {
    // The value starts at the first colon that is not inside a quoted parameter value.
    var inQuotes = false
    var colon: String.Index?
    for index in line.indices {
      let character = line[index]
      if character == "\"" { inQuotes.toggle() }
      if character == ":" && !inQuotes {
        colon = index
        break
      }
    }
    guard let colon else { return (line.uppercased(), [:], "") }
    let head = line[..<colon].split(separator: ";").map(String.init)
    var params: [String: String] = [:]
    for part in head.dropFirst() {
      let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
      if pair.count == 2 { params[pair[0].uppercased()] = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
    }
    return ((head.first ?? "").uppercased(), params, String(line[line.index(after: colon)...]))
  }

  static func unescape(_ text: String) -> String {
    var result = ""
    var escaping = false
    for character in text {
      if escaping {
        switch character {
        case "n", "N": result.append("\n")
        default: result.append(character)
        }
        escaping = false
      } else if character == "\\" {
        escaping = true
      } else {
        result.append(character)
      }
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Returns the moment, whether it is a whole day, and the zone its wall-clock time is in.
  static func parseDate(_ value: String, params: [String: String]) -> (Date, Bool, TimeZone)? {
    let value = value.trimmingCharacters(in: .whitespaces)
    let digits = value.filter(\.isNumber)
    let zone = params["TZID"].flatMap(timeZone(named:)) ?? helsinki
    if params["VALUE"]?.uppercased() == "DATE" || (value.count == 8 && digits.count == 8) {
      guard digits.count >= 8, let year = Int(digits.prefix(4)), let month = Int(digits.dropFirst(4).prefix(2)), let day = Int(digits.dropFirst(6).prefix(2)) else { return nil }
      // Whole days are family days: midnight in Helsinki, like `Day`.
      return (Day(year, month, day).date(), true, helsinki)
    }
    guard digits.count >= 14,
      let year = Int(digits.prefix(4)), let month = Int(digits.dropFirst(4).prefix(2)), let day = Int(digits.dropFirst(6).prefix(2)),
      let hour = Int(digits.dropFirst(8).prefix(2)), let minute = Int(digits.dropFirst(10).prefix(2)), let second = Int(digits.dropFirst(12).prefix(2))
    else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = value.hasSuffix("Z") ? TimeZone(identifier: "UTC")! : zone
    guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)) else { return nil }
    return (date, false, value.hasSuffix("Z") ? helsinki : zone)
  }

  static let helsinki = TimeZone(identifier: "Europe/Helsinki") ?? .current

  /// IANA names, with or without a leading slash, and the Windows names Outlook writes.
  static func timeZone(named name: String) -> TimeZone? {
    let trimmed = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"/ "))
    if let zone = TimeZone(identifier: trimmed) { return zone }
    let windows: [String: String] = [
      "FLE Standard Time": "Europe/Helsinki",
      "E. Europe Standard Time": "Europe/Bucharest",
      "GTB Standard Time": "Europe/Athens",
      "W. Europe Standard Time": "Europe/Berlin",
      "Central Europe Standard Time": "Europe/Budapest",
      "Central European Standard Time": "Europe/Warsaw",
      "Romance Standard Time": "Europe/Paris",
      "GMT Standard Time": "Europe/London",
      "Greenwich Standard Time": "Atlantic/Reykjavik",
      "Russian Standard Time": "Europe/Moscow",
      "Eastern Standard Time": "America/New_York",
      "Pacific Standard Time": "America/Los_Angeles",
      "UTC": "UTC",
      "Coordinated Universal Time": "UTC",
    ]
    if let mapped = windows[trimmed] { return TimeZone(identifier: mapped) }
    // e.g. "(UTC+02:00) Helsinki, Kyiv, Riga, Sofia, Tallinn, Vilnius"
    if trimmed.contains("Helsinki") { return helsinki }
    return nil
  }

  static func parseDuration(_ value: String) -> TimeInterval? {
    var seconds: TimeInterval = 0
    var number = ""
    var negative = false
    var found = false
    for character in value.uppercased() {
      switch character {
      case "-": negative = true
      case "P", "T", "+": continue
      case "0"..."9": number.append(character)
      case "W", "D", "H", "M", "S":
        let amount = Double(number) ?? 0
        let unit: Double = ["W": 604_800, "D": 86_400, "H": 3600, "M": 60, "S": 1][character]!
        seconds += amount * unit
        number = ""
        found = true
      default: return nil
      }
    }
    return found ? (negative ? -seconds : seconds) : nil
  }

  static func parseRule(_ value: String, zone: TimeZone) -> RecurrenceRule? {
    var parts: [String: String] = [:]
    for pair in value.split(separator: ";") {
      let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
      if kv.count == 2 { parts[kv[0].uppercased()] = kv[1].uppercased() }
    }
    guard let frequency = parts["FREQ"].flatMap(RecurrenceRule.Frequency.init(rawValue:)) else { return nil }
    var rule = RecurrenceRule(frequency: frequency)
    rule.interval = max(1, parts["INTERVAL"].flatMap(Int.init) ?? 1)
    rule.count = parts["COUNT"].flatMap(Int.init)
    rule.until = parts["UNTIL"].flatMap { parseDate($0, params: ["TZID": zone.identifier]) }.map { $0.1 ? $0.0.addingTimeInterval(86_399) : $0.0 }
    let weekdays = ["MO": 1, "TU": 2, "WE": 3, "TH": 4, "FR": 5, "SA": 6, "SU": 7]
    for item in (parts["BYDAY"] ?? "").split(separator: ",") {
      let code = String(item.suffix(2))
      guard let weekday = weekdays[code] else { continue }
      rule.byDay.append((Int(item.dropLast(2)) ?? 0, weekday))
    }
    rule.byMonthDay = (parts["BYMONTHDAY"] ?? "").split(separator: ",").compactMap { Int($0) }
    return rule
  }

  // MARK: Occurrences

  /// Every occurrence that overlaps `start..<end`, moved and cancelled instances applied, sorted by start.
  public static func occurrences(of events: [Event], from start: Date, to end: Date) -> [CalendarOccurrence] {
    var overrides: [String: [Date: Event]] = [:]
    for event in events {
      if let recurrenceID = event.recurrenceID { overrides[event.uid, default: [:]][recurrenceID] = event }
    }

    var result: [CalendarOccurrence] = []
    for event in events where event.recurrenceID == nil {
      guard let rule = event.rule else {
        if !event.isCancelled, event.start < end, max(event.end, event.start.addingTimeInterval(1)) > start {
          result.append(CalendarOccurrence(key: event.uid, event: event, start: event.start, end: event.end))
        }
        continue
      }
      let duration = event.end.timeIntervalSince(event.start)
      let exceptions = Set(event.exceptionDates)
      let ownOverrides = overrides[event.uid] ?? [:]
      for instance in expand(rule, from: event.start, zone: event.timeZone, until: end) {
        let key = "\(event.uid)|\(Int(instance.timeIntervalSince1970))"
        if exceptions.contains(instance) { continue }
        if let moved = ownOverrides[instance] {
          if !moved.isCancelled, moved.start < end, moved.end > start {
            result.append(CalendarOccurrence(key: key, event: moved, start: moved.start, end: moved.end))
          }
          continue
        }
        let instanceEnd = instance.addingTimeInterval(duration)
        if !event.isCancelled, instance < end, max(instanceEnd, instance.addingTimeInterval(1)) > start {
          result.append(CalendarOccurrence(key: key, event: event, start: instance, end: instanceEnd))
        }
      }
    }
    return result.sorted { ($0.start, $0.key) < ($1.start, $1.key) }
  }

  /// Instance start times of a rule, in order, keeping the wall-clock time across daylight saving changes.
  static func expand(_ rule: RecurrenceRule, from first: Date, zone: TimeZone, until windowEnd: Date) -> [Date] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    calendar.firstWeekday = 2
    let time = calendar.dateComponents([.hour, .minute, .second], from: first)
    let startParts = calendar.dateComponents([.year, .month, .day], from: first)
    let limit = min(windowEnd, rule.until ?? .distantFuture)

    func at(_ year: Int, _ month: Int, _ day: Int) -> Date? {
      guard day >= 1, day <= Day.daysInMonth(month, year: year) else { return nil }
      return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: time.hour, minute: time.minute, second: time.second))
    }
    func isoWeekday(_ date: Date) -> Int {
      let weekday = calendar.component(.weekday, from: date)
      return weekday == 1 ? 7 : weekday - 1
    }

    var result: [Date] = []
    var produced = 0
    var period = 0
    while period < 5000 {
      var candidates: [Date] = []
      switch rule.frequency {
      case .daily:
        if let date = calendar.date(byAdding: .day, value: period * rule.interval, to: first) { candidates = [date] }
      case .weekly:
        let weekdays = rule.byDay.isEmpty ? [isoWeekday(first)] : rule.byDay.map(\.1).sorted()
        let firstMonday = calendar.date(byAdding: .day, value: 1 - isoWeekday(first), to: first)!
        if let monday = calendar.date(byAdding: .day, value: period * rule.interval * 7, to: firstMonday) {
          let parts = calendar.dateComponents([.year, .month, .day], from: monday)
          candidates = weekdays.compactMap { weekday in
            calendar.date(byAdding: .day, value: weekday - 1, to: at(parts.year!, parts.month!, parts.day!)!)
          }
        }
      case .monthly:
        let total = (startParts.year! * 12 + startParts.month! - 1) + period * rule.interval
        let year = total / 12, month = total % 12 + 1
        if !rule.byDay.isEmpty {
          for (ordinal, weekday) in rule.byDay {
            let days = (1...Day.daysInMonth(month, year: year)).filter { day in at(year, month, day).map(isoWeekday) == weekday }
            if ordinal == 0 {
              candidates += days.compactMap { at(year, month, $0) }
            } else {
              let index = ordinal > 0 ? ordinal - 1 : days.count + ordinal
              if days.indices.contains(index) { candidates += [at(year, month, days[index])].compactMap { $0 } }
            }
          }
        } else {
          let days = rule.byMonthDay.isEmpty ? [startParts.day!] : rule.byMonthDay
          candidates = days.compactMap { day in at(year, month, day < 0 ? Day.daysInMonth(month, year: year) + day + 1 : day) }
        }
      case .yearly:
        candidates = [at(startParts.year! + period * rule.interval, startParts.month!, startParts.day!)].compactMap { $0 }
      }

      for candidate in candidates.sorted() where candidate >= first {
        if candidate > limit { return result }
        if let count = rule.count, produced >= count { return result }
        produced += 1
        result.append(candidate)
      }
      if let count = rule.count, produced >= count { return result }
      period += 1
    }
    return result
  }
}

/// One concrete occurrence of a subscribed calendar's event.
public struct CalendarOccurrence: Codable, Equatable, Hashable, Sendable, Identifiable {
  /// The UID for a single event, "<UID>|<original start>" for an instance of a recurring one.
  /// Stays the same when the club moves the game, so a task made from it can follow.
  public var key: String
  public var title: String
  public var location: String?
  public var notes: String?
  public var start: Date
  public var end: Date
  public var isAllDay: Bool

  public var id: String { key }

  public init(key: String, title: String, location: String? = nil, notes: String? = nil, start: Date, end: Date, isAllDay: Bool) {
    self.key = key
    self.title = title
    self.location = location
    self.notes = notes
    self.start = start
    self.end = end
    self.isAllDay = isAllDay
  }

  init(key: String, event: ICalendar.Event, start: Date, end: Date) {
    self.init(key: key, title: event.summary, location: event.location, notes: event.notes, start: start, end: end, isAllDay: event.isAllDay)
  }

  /// The family day the occurrence starts on.
  public var day: Day { Day(date: start) }

  /// Minutes after midnight in Helsinki, nil for a whole-day event.
  public var minutes: Int? {
    guard !isAllDay else { return nil }
    let parts = Calendar.finnish.dateComponents([.hour, .minute], from: start)
    return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
  }

  public var durationMinutes: Int? {
    guard !isAllDay else { return nil }
    return max(0, Int(end.timeIntervalSince(start) / 60))
  }
}
