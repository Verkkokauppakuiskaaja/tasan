import Foundation
import TasanCore

/*
 * "Pilko askeliin": the task's title, notes, dates and the
 * receiver's instruction style go to Tasan!'s own Worker
 * (/split-task), which asks Claude for concrete steps and a short
 * message written the way the receiver likes. Uses the same host
 * and key as photo import (Config/Tasan.xcconfig).
 */
struct SuggestedSteps: Equatable {
  var steps: [TaskStep]
  var message: String?
}

final class TaskStepService {
  private static let endpoint: URL? = {
    guard let host = infoValue("TASAN_AI_HOST") else { return nil }
    return URL(string: "https://\(host)/split-task")
  }()

  private static let appKey = infoValue("TASAN_AI_KEY")

  private static func infoValue(_ key: String) -> String? {
    let value = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return value.isEmpty || value.hasPrefix("$(") ? nil : value
  }

  static var isAvailable: Bool { endpoint != nil && appKey != nil }

  private let session: URLSession = {
    let configuration = URLSessionConfiguration.default
    configuration.timeoutIntervalForRequest = 45
    configuration.timeoutIntervalForResource = 60
    return URLSession(configuration: configuration)
  }()

  func suggestSteps(for task: FamilyTask, title: String, notes: String?, recipient: Member?, from: Member?, state: FamilyState) async throws -> SuggestedSteps {
    guard let endpoint = Self.endpoint, let appKey = Self.appKey else { throw ExtractionError.notConfigured }

    let body = Request(
      task: .init(
        title: title,
        notes: notes,
        area: state.area(task.areaID)?.displayName,
        child: state.member(task.subjectMemberID)?.name,
        eventDate: task.eventDay.map { Self.dateText($0, minutes: task.eventMinutes) },
        prepDate: task.prepDay.flatMap { $0 == task.eventDay ? nil : $0.description },
        location: task.location
      ),
      recipient: .init(
        name: recipient?.name,
        style: (recipient?.preferredInstructionStyle ?? .brief).rawValue,
        notes: recipient?.instructionNotes
      ),
      from: from?.name,
      memory: MemoryContext(state: state).lines(about: task.subjectMemberID.map { [$0] }),
      language: AppLanguage.current,
      today: Day.today().description
    )

    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(appKey, forHTTPHeaderField: "X-Tasan-Key")
    request.httpBody = try JSONEncoder().encode(body)

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch let error as URLError where error.code == .timedOut {
      throw ExtractionError.timedOut
    } catch is URLError {
      throw ExtractionError.network
    }
    guard let http = response as? HTTPURLResponse else { throw ExtractionError.invalidResponse }
    switch http.statusCode {
    case 200...299: break
    case 429: throw ExtractionError.busy
    default: throw ExtractionError.serviceUnavailable
    }

    let decoded = try JSONDecoder().decode(Response.self, from: data)
    let steps = decoded.steps.map { TaskStep(title: $0.title, detail: $0.detail) }
    guard !steps.isEmpty else { throw ExtractionError.invalidResponse }
    return SuggestedSteps(steps: steps, message: decoded.message?.nonEmpty)
  }

  private static func dateText(_ day: Day, minutes: Int?) -> String {
    guard let minutes else { return day.description }
    return day.description + " " + String(format: "%02d:%02d", minutes / 60, minutes % 60)
  }

  private struct Request: Encodable {
    struct TaskInfo: Encodable {
      let title: String
      let notes: String?
      let area: String?
      let child: String?
      let eventDate: String?
      let prepDate: String?
      let location: String?
    }

    struct Recipient: Encodable {
      let name: String?
      let style: String
      let notes: String?
    }

    let task: TaskInfo
    let recipient: Recipient
    let from: String?
    let memory: [String]
    let language: String
    let today: String
  }

  private struct Response: Decodable {
    struct Step: Decodable {
      let title: String
      let detail: String?
    }

    let steps: [Step]
    let message: String?
  }
}
