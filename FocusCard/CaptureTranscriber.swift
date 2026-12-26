import Foundation
import Speech
import AVFoundation
import Observation

@MainActor @Observable
final class CaptureTranscriber {
    static let shared = CaptureTranscriber()
    private(set) var activeID: UUID?
    private(set) var progressMessage = ""
    private(set) var supportedLanguages: [String] = []
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var token: UUID?

    func loadLanguages() async {
        guard #available(iOS 26.0, *) else { return }
        supportedLanguages = await SpeechTranscriber.supportedLocales.map(\.identifier).sorted {
            (Locale.current.localizedString(forIdentifier: $0) ?? $0)
                .localizedStandardCompare(Locale.current.localizedString(forIdentifier: $1) ?? $1) == .orderedAscending
        }
    }

    func prepare(startPending: Bool = true) async {
        await loadLanguages()
        if startPending { processPending() }
    }

    func processPending() {
        guard activeID == nil,
              UserDefaults.standard.object(forKey: "capture.autoTranscribe") as? Bool ?? true else { return }
        if let item = InboxStore.shared.items.first(where: { $0.voice != nil && $0.transcriptionState == "pending" }) {
            transcribe(item)
        }
    }

    func retry(_ item: InboxItem) async {
        guard activeID == nil,
              let current = InboxStore.shared.items.first(where: { $0.id == item.id }),
              current.voice != nil else { return }
        transcribe(current)
    }

    func cancel(_ id: UUID) {
        guard activeID == id else { return }
        token = nil
        operation?.cancel()
        operation = nil
        activeID = nil
        InboxStore.shared.setTranscription(id, state: "failed", error: "Transcription cancelled. Your recording is kept.")
    }

    func recoverInterrupted() {
        for item in InboxStore.shared.items where item.transcriptionState == "processing" && item.id != activeID {
            InboxStore.shared.setTranscription(item.id, state: "failed", error: "Transcription was interrupted. Tap Retry.")
        }
        processPending()
    }

    private func transcribe(_ item: InboxItem) {
        guard activeID == nil else { return }
        let language = item.transcriptionLanguage ?? UserDefaults.standard.string(forKey: "capture.language") ?? Locale.current.identifier
        InboxStore.shared.setTranscriptionLanguage(item.id, language: language)
        let requestToken = UUID()
        token = requestToken
        activeID = item.id
        progressMessage = "Preparing speech model…"
        InboxStore.shared.setTranscription(item.id, state: "processing")
        operation = Task {
            do {
                guard #available(iOS 26.0, *), SpeechTranscriber.isAvailable else {
                    throw CaptureSpeechError.unavailable
                }
                guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
                    throw CaptureSpeechError.unsupportedLanguage
                }
                try Task.checkCancellation()
                let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
                if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                    try Task.checkCancellation()
                    progressMessage = "Downloading Apple speech model…"
                    try await installation.downloadAndInstall()
                }
                try Task.checkCancellation()
                guard token == requestToken else { return }
                progressMessage = "Transcribing on iPhone…"
                let text = try await Self.analyze(url: CaptureFiles.audioURL(item.id), transcriber: transcriber)
                try Task.checkCancellation()
                finish(item, token: requestToken, text: text, error: nil)
            } catch {
                finish(item, token: requestToken, text: nil, error: error.localizedDescription)
            }
        }
    }

    @available(iOS 26.0, *)
    private static func analyze(url: URL, transcriber: SpeechTranscriber) async throws -> String {
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        return try await withTaskCancellationHandler {
            do {
                // Collect concurrently: result delivery can begin before start() returns.
                let results = Task {
                    var text = ""
                    for try await result in transcriber.results {
                        try Task.checkCancellation()
                        text += String(result.text.characters)
                    }
                    return text
                }
                do {
                    let file = try AVAudioFile(forReading: url)
                    try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
                    return try await results.value
                } catch {
                    results.cancel()
                    await analyzer.cancelAndFinishNow()
                    throw error
                }
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private func finish(_ item: InboxItem, token: UUID, text: String?, error: String?) {
        guard self.token == token else { return }
        self.token = nil
        operation = nil
        activeID = nil
        let cleaned = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        InboxStore.shared.setTranscription(item.id, state: cleaned.isEmpty ? "failed" : "complete",
            text: cleaned.isEmpty ? nil : cleaned,
            error: cleaned.isEmpty ? (error ?? "No speech was detected. Your recording is kept.") : nil,
            originalText: item.text)
        processPending()
    }
}

private enum CaptureSpeechError: LocalizedError {
    case unavailable, unsupportedLanguage

    var errorDescription: String? {
        switch self {
        case .unavailable: "Apple's new speech transcription isn't available on this device. Your recording is kept."
        case .unsupportedLanguage: "This language isn't supported by Apple's new speech model. Choose another spoken language."
        }
    }
}
