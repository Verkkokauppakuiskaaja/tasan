import Foundation

// MARK: - School timetable

/// One lesson in a child's weekly timetable.
public struct Lesson: Codable, Equatable, Hashable, Identifiable, Sendable {
  public var id: UUID
  /// 1 = Monday … 7 = Sunday.
  public var weekday: Int
  /// Minutes after midnight; nil when the timetable shows no times.
  public var startMinutes: Int?
  public var endMinutes: Int?
  /// The subject as the timetable writes it, e.g. "Matematiikka" or "MA".
  public var subject: String
  public var room: String?

  public init(
    id: UUID = UUID(),
    weekday: Int,
    startMinutes: Int? = nil,
    endMinutes: Int? = nil,
    subject: String,
    room: String? = nil
  ) {
    self.id = id
    self.weekday = weekday
    self.startMinutes = startMinutes
    self.endMinutes = endMinutes
    self.subject = subject
    self.room = room
  }

  /// "8.15–9.00", or nil without a start time.
  public var timeText: String? {
    guard let startMinutes else { return nil }
    guard let endMinutes, endMinutes > startMinutes else { return Self.clock(startMinutes) }
    return "\(Self.clock(startMinutes))–\(Self.clock(endMinutes))"
  }

  /// Finnish clock style, "8.15".
  public static func clock(_ minutes: Int) -> String {
    String(format: "%d.%02d", minutes / 60, minutes % 60)
  }
}

/*
 * A child's weekly school timetable, usually read from a photo
 * ("Lukujärjestys kuvasta"). One per child: its id is the child's
 * id, so both adults' phones edit the same record instead of
 * making two. A new photo replaces the lessons.
 */
public struct Timetable: FamilyRecord {
  public static let recordType = "Timetable"

  public var id: UUID
  public var childID: UUID
  public var lessons: [Lesson]
  public var modifiedAt: Date

  public init(childID: UUID, lessons: [Lesson] = [], modifiedAt: Date = Date()) {
    self.id = childID
    self.childID = childID
    self.lessons = lessons
    self.modifiedAt = modifiedAt
  }

  /// The lessons of one weekday (1 = Monday), in time order. Lessons without a time keep their order, after timed ones.
  public func lessons(onWeekday weekday: Int) -> [Lesson] {
    lessons.enumerated()
      .filter { $0.element.weekday == weekday }
      .sorted { lhs, rhs in
        switch (lhs.element.startMinutes, rhs.element.startMinutes) {
        case let (left?, right?) where left != right: return left < right
        case (.some, nil): return true
        case (nil, .some): return false
        default: return lhs.offset < rhs.offset
        }
      }
      .map(\.element)
  }

  public func lessons(on day: Day) -> [Lesson] {
    lessons(onWeekday: day.isoWeekday())
  }

  /// The weekdays that have lessons, Monday first.
  public var schoolWeekdays: [Int] {
    Array(Set(lessons.map(\.weekday))).sorted()
  }

  /// When school starts and ends that day, from the lesson times. nil without lessons or times.
  public func schoolHours(on day: Day) -> (start: Int, end: Int)? {
    let lessons = lessons(on: day)
    let starts = lessons.compactMap(\.startMinutes)
    guard let start = starts.min() else { return nil }
    let end = lessons.compactMap { $0.endMinutes ?? $0.startMinutes }.max() ?? start
    return (start, end)
  }

  /// The distinct subjects of the day, in lesson order: "MA, ÄI, LI".
  public func subjects(on day: Day) -> [String] {
    var seen = Set<String>()
    return lessons(on: day).compactMap { lesson in
      let key = SchoolSubject.key(lesson.subject)
      guard !key.isEmpty, seen.insert(key).inserted else { return nil }
      return lesson.subject
    }
  }

  public func hasSubject(_ subject: String, onWeekday weekday: Int) -> Bool {
    lessons(onWeekday: weekday).contains { SchoolSubject.matches($0.subject, subject) }
  }

  /// The next day after `day` with a lesson in this subject, looking two weeks ahead.
  public func nextLesson(of subject: String, after day: Day) -> Day? {
    guard !SchoolSubject.key(subject).isEmpty else { return nil }
    for offset in 1...14 {
      let candidate = day.adding(days: offset)
      if hasSubject(subject, onWeekday: candidate.isoWeekday()) { return candidate }
    }
    return nil
  }

  /// A school day by the timetable: a weekday with lessons. An empty timetable falls back to Monday to Friday.
  public func isSchoolDay(_ day: Day) -> Bool {
    lessons.isEmpty ? HomeworkRules.isSchoolDay(day) : lessons.contains { $0.weekday == day.isoWeekday() }
  }
}

// MARK: - Subject names

/*
 * Timetables and homework write subjects differently: "MA" on the
 * timetable, "Matematiikka" in the homework view. These are the
 * Finnish basic-education abbreviations and their Swedish
 * counterparts, so the two can be matched.
 */
public enum SchoolSubject {
  static let abbreviations: [String: [String]] = [
    "matematiikka": ["ma", "mat", "matikka", "matematik", "math", "maths", "mathematics"],
    "äidinkieli": ["äi", "ai", "äidinkieli ja kirjallisuus", "suomi", "modersmål", "modersmål och litteratur", "mo"],
    "englanti": ["en", "eng", "a1-englanti", "a-englanti", "engelska", "english"],
    "ruotsi": ["ru", "rub", "b1-ruotsi", "svenska", "swedish", "sv"],
    "suomi toisena kielenä": ["s2"],
    "saksa": ["sa", "tyska", "german"],
    "ranska": ["ra", "franska", "french"],
    "espanja": ["es", "spanska", "spanish"],
    "ympäristöoppi": ["ym", "ymp", "omgivningslära", "ol"],
    "biologia": ["bi", "biologi", "biology"],
    "maantieto": ["ge", "maantiede", "geografi", "geography"],
    "fysiikka": ["fy", "fysik", "physics"],
    "kemia": ["ke", "kemi", "chemistry"],
    "terveystieto": ["te", "hälsokunskap"],
    "historia": ["hi", "historia", "history"],
    "yhteiskuntaoppi": ["yh", "samhällslära"],
    "uskonto": ["ue", "uo", "ev", "ort", "religion"],
    "elämänkatsomustieto": ["et", "livsåskådningskunskap"],
    "musiikki": ["mu", "musik", "music"],
    "kuvataide": ["ku", "bildkonst", "art"],
    "käsityö": ["ks", "kä", "tekninen työ", "tekstiilityö", "tt", "tn", "slöjd", "crafts"],
    "liikunta": ["li", "gymnastiikka", "gymnastik", "idrott", "pe", "physical education"],
    "kotitalous": ["kt", "ko", "huslig ekonomi", "he"],
    "oppilaanohjaus": ["op", "oo", "elevhandledning"],
  ]

  private static let lookup: [String: String] = {
    var map: [String: String] = [:]
    for (name, others) in abbreviations {
      map[name] = name
      for other in others where map[other] == nil { map[other] = name }
    }
    return map
  }()

  /// A key two spellings of the same subject share: "MA", "Matematiikka" and "matikka" all give "matematiikka".
  public static func key(_ subject: String) -> String {
    let cleaned = subject.lowercased()
      .replacingOccurrences(of: ".", with: " ")
      .split(whereSeparator: { $0.isWhitespace || $0 == ":" || $0 == "," })
      .joined(separator: " ")
    if let known = lookup[cleaned] { return known }
    // "MA7" or "EN 3b": a group or class code after the subject.
    let letters = String(cleaned.prefix { $0.isLetter || $0 == " " }).trimmingCharacters(in: .whitespaces)
    if let known = lookup[letters] { return known }
    if let first = cleaned.split(separator: " ").first, let known = lookup[String(first)] { return known }
    return cleaned
  }

  public static func matches(_ lhs: String, _ rhs: String) -> Bool {
    let left = key(lhs)
    let right = key(rhs)
    guard !left.isEmpty, !right.isEmpty else { return false }
    if left == right { return true }
    // "Englannin kielioppi" and "englanti": share a stem of at least five letters.
    let stem = { (value: String) in String(value.prefix(5)) }
    return left.count >= 5 && right.count >= 5 && stem(left) == stem(right)
  }
}

// MARK: - Homework with a timetable

extension HomeworkRules {
  /*
   * With the child's timetable, homework without a due day is due
   * at the next lesson of its subject, which is what teachers
   * usually mean. Without a timetable, or when the subject is not
   * on it, the plain next-school-day rule applies.
   */
  public static func dueDay(due: Day?, assigned: Day?, today: Day, subject: String?, timetable: Timetable?) -> Day {
    if let due { return due }
    guard let timetable, let subject,
      let fromLesson = timetable.nextLesson(of: subject, after: assigned ?? today)
    else { return dueDay(due: nil, assigned: assigned, today: today) }
    if fromLesson >= today { return fromLesson }
    return timetable.nextLesson(of: subject, after: today) ?? dueDay(due: nil, assigned: assigned, today: today)
  }
}

extension FamilyState {
  public func timetable(for childID: UUID?) -> Timetable? {
    guard let childID else { return nil }
    return timetables.first { $0.childID == childID }
  }
}

// MARK: - Names in spoken or photographed text

extension FamilyState {
  /*
   * The family member a name in a spoken or photographed note means.
   * The service returns names in their base form ("Eetu"), but an
   * inflected one ("Eetulle") still finds the member by its start.
   */
  public func member(matchingName hint: String?) -> Member? {
    let wanted = (hint ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard wanted.count >= 2 else { return nil }
    if let exact = members.first(where: { $0.name.lowercased() == wanted }) { return exact }
    return members
      .filter { member in
        let name = member.name.lowercased()
        return name.count >= 3 && wanted.hasPrefix(name) && wanted.count - name.count <= 4
      }
      .max { $0.name.count < $1.name.count }
  }
}
