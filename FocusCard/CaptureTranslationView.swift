import SwiftUI
import Translation

struct CaptureTranslationView: View {
    let itemID: UUID
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.dismiss) private var dismiss
    @State private var target = "en"
    @State private var languages: [String] = []
    @State private var configuration: TranslationSession.Configuration?
    @State private var sourceText = ""
    @State private var requestedTarget = ""
    @State private var busy = false
    @State private var message: String?
    @State private var showCopied = false
    @State private var sharePayload: CaptureSharePayload?

    private var item: InboxItem? { inbox.items.first { $0.id == itemID } }

    var body: some View {
        NavigationStack {
            Form {
                if let item {
                    Section("Original") {
                        Text(item.text).textSelection(.enabled)
                    }
                    Section("Apple Translation") {
                        Picker("Translate into", selection: $target) {
                            if !languages.contains(target) {
                                Text(Locale.current.localizedString(forIdentifier: target) ?? target).tag(target)
                            }
                            ForEach(languages, id: \.self) { language in
                                Text(Locale.current.localizedString(forIdentifier: language) ?? language).tag(language)
                            }
                        }
                        .disabled(busy)
                        Button("Translate") {
                            sourceText = item.text
                            requestedTarget = target
                            message = nil
                            busy = true
                            if configuration?.target == Locale.Language(identifier: target) {
                                configuration?.invalidate()
                            } else {
                                // Let Apple detect the source language, including after manual edits.
                                configuration = .init(source: nil, target: Locale.Language(identifier: target))
                            }
                        }
                        .disabled(busy || languages.isEmpty || item.transcriptionState == "processing")
                        if busy { ProgressView("Preparing language models and translating…") }
                        Text("Apple may ask to download languages. The translation is saved separately from your original text.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let message { Text(message).foregroundStyle(.red) }
                    }
                    if let translated = item.translationText {
                        Section("Saved translation") {
                            if let language = item.translationLanguage {
                                Text(Locale.current.localizedString(forIdentifier: language) ?? language)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(translated).textSelection(.enabled)
                            if item.translationSourceText != item.text {
                                Text("The original text has changed. Translate again to update this version.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Menu {
                                Button("Copy translation", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = translated
                                    showCopied = true
                                }
                                Button("Share translation", systemImage: "square.and.arrow.up") {
                                    sharePayload = .text(translated)
                                }
                            } label: {
                                Label("Translation actions", systemImage: "ellipsis")
                            }
                        }
                    }
                } else {
                    Text("This capture was removed.")
                }
            }
            .sheet(item: $sharePayload) { CaptureShareSheet(payload: $0) }
            .navigationTitle("Translate capture")
            .alert("Copied", isPresented: $showCopied) {
                Button("OK", role: .cancel) { }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                if let saved = item?.translationLanguage { target = saved }
                languages = await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier).sorted {
                    (Locale.current.localizedString(forIdentifier: $0) ?? $0)
                        .localizedStandardCompare(Locale.current.localizedString(forIdentifier: $1) ?? $1) == .orderedAscending
                }
            }
            .translationTask(configuration) { session in
                let original = sourceText
                let language = requestedTarget
                defer { busy = false }
                do {
                    try await session.prepareTranslation()
                    let response = try await session.translate(original)
                    try Task.checkCancellation()
                    if !inbox.setTranslation(itemID, text: response.targetText, language: language, sourceText: original) {
                        message = "The capture changed during translation. Please try again."
                    }
                } catch is CancellationError {
                    // Closing this sheet cancels its session without replacing saved text.
                } catch {
                    message = "Couldn't translate: \(error.localizedDescription)"
                }
            }
        }
    }
}
