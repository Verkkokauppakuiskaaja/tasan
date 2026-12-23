import AVFoundation
import Foundation
import Observation
import Speech

/*
 * "Sano se": live speech to text with Apple's speech recognition.
 * On the phone when the language supports it; otherwise Apple's
 * service does it (the consent says so). The text stays editable,
 * and recording again adds to it.
 */
@MainActor
@Observable
final class SpeechTranscriber {
  struct Language: Identifiable {
    let id: String
    /// In the language itself, so it is never translated.
    let name: String
  }

  /// The languages one can speak to Tasan!, in the order shown.
  static let languages = [
    Language(id: "fi-FI", name: "Suomi"),
    Language(id: "sv-FI", name: "Svenska"),
    Language(id: "en-US", name: "English"),
  ]

  var transcript = ""
  private(set) var isRecording = false
  private(set) var errorText: String?
  private(set) var language: String

  @ObservationIgnored private var engine = AVAudioEngine()
  @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
  @ObservationIgnored private var task: SFSpeechRecognitionTask?
  /// What was there before this recording, so speaking again adds to it.
  @ObservationIgnored private var earlierText = ""

  init() {
    language = DeviceSettings.speechLanguage ?? Self.defaultLanguage
  }

  /// Finnish or Swedish when the phone has either among its languages, so an English phone still hears Finnish speech.
  static var defaultLanguage: String {
    for preferred in Locale.preferredLanguages {
      if preferred.hasPrefix("fi") { return "fi-FI" }
      if preferred.hasPrefix("sv") { return "sv-FI" }
    }
    return Locale.preferredLanguages.first?.hasPrefix("en") == true ? "en-US" : "fi-FI"
  }

  func setLanguage(_ id: String) {
    language = id
    DeviceSettings.speechLanguage = id
  }

  func toggle() async {
    if isRecording {
      stop()
    } else {
      await start()
    }
  }

  func start() async {
    errorText = nil
    guard await Self.authorize() else {
      errorText = String(localized: "Salli mikrofoni ja puheentunnistus Asetuksista, niin voit sanella.")
      return
    }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.isAvailable else {
      errorText = String(localized: "Puheentunnistus ei ole nyt käytettävissä tällä kielellä. Voit kirjoittaa tekstin.")
      return
    }

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.addsPunctuation = true
    if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
    self.request = request

    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.record, mode: .measurement, options: .duckOthers)
      try session.setActive(true, options: .notifyOthersOnDeactivation)

      let input = engine.inputNode
      let format = input.outputFormat(forBus: 0)
      input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
        request.append(buffer)
      }
      engine.prepare()
      try engine.start()
    } catch {
      cleanUp()
      errorText = String(localized: "Mikrofonia ei saatu käyttöön.")
      return
    }

    earlierText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    isRecording = true
    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      let text = result?.bestTranscription.formattedString
      let isFinal = result?.isFinal ?? false
      Task { @MainActor in
        guard let self else { return }
        if let text { self.transcript = self.earlierText.isEmpty ? text : self.earlierText + " " + text }
        if isFinal || error != nil { self.cleanUp() }
      }
    }
  }

  /// Stops listening; the last words still arrive as the final result.
  func stop() {
    guard isRecording else { return }
    engine.stop()
    engine.inputNode.removeTap(onBus: 0)
    request?.endAudio()
    isRecording = false
  }

  func cancel() {
    task?.cancel()
    cleanUp()
  }

  private func cleanUp() {
    if engine.isRunning {
      engine.stop()
    }
    engine.inputNode.removeTap(onBus: 0)
    request?.endAudio()
    request = nil
    task = nil
    isRecording = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }

  private static func authorize() async -> Bool {
    let speech = await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
    }
    guard speech == .authorized else { return false }
    return await AVAudioApplication.requestRecordPermission()
  }
}
