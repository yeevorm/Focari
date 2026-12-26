import SwiftUI
import Combine

// A captured thought. Deliberately minimal: text + when it landed + whether
// it's been dealt with. This is the raw inbox — NOT a Top-3 commitment. Those
// live in TodayStore and stay scarce; anything you jot at 1 a.m. lands here
// first and gets triaged later.
struct InboxItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String = ""
    var createdAt: Date = Date()
    var done: Bool = false
    var voice: VoiceClip?
    var transcriptionState: String?
    var transcriptionError: String?
    var transcriptionLanguage: String?
    var translationText: String?
    var translationLanguage: String?
    var translationSourceText: String?
    var focus: CaptureFocusContext?
    /// The short action this capture turns into. Required before it can go to
    /// Top 3, Reminders, or Calendar — raw captures are too long to show there.
    var title: String?
    /// Where this capture has been sent ("today", "reminders", "calendar"). Sending
    /// doesn't archive it, so it stays in Pending and can be sent again.
    var sentTo: [String]?
    /// The reminder created from this capture, so sending again updates it instead of duplicating.
    var reminderID: String?

    var trimmedTitle: String { (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}

// Same shape as the other *Store types (TodayStore, SessionStore): an
// ObservableObject that mirrors itself into UserDefaults via `didSet { save() }`.
//
// Unlike TodayStore this is a singleton, on purpose: the Siri App Intent runs
// outside any SwiftUI view and has no @EnvironmentObject to reach for, so it
// writes through `InboxStore.shared`. The UI observes that very same instance.
final class InboxStore: ObservableObject {
    static let shared = InboxStore()

    @Published private(set) var items: [InboxItem] = [] { didSet { save() } }

    private let defaults: UserDefaults
    private let kItems = "inbox.items"
    private var loaded = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        items = decode(defaults.data(forKey: kItems)) ?? []
        loaded = true
    }

    // Newest first — a fresh capture belongs at the top of the pile.
    // Returns false (and stores nothing) for empty/whitespace input, so the
    // Siri intent can say "nothing captured" instead of saving a blank line.
    @discardableResult
    func capture(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        items.insert(InboxItem(text: text, focus: CaptureConnectivity.shared.currentFocus), at: 0)
        return true
    }

    func toggle(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].done.toggle()
    }

    @discardableResult
    func update(_ id: UUID, text raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let index = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        items[index].text = text
        return true
    }

    func setTitle(_ id: UUID, title raw: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        items[index].title = title.isEmpty ? nil : title
    }

    func setReminderID(_ id: UUID, reminderID: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].reminderID = reminderID
    }

    func markSent(_ id: UUID, to destination: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var sent = items[index].sentTo ?? []
        if !sent.contains(destination) { sent.append(destination) }
        items[index].sentTo = sent
    }

    enum PromotionResult {
        case added, alreadyPresent, full, missing, needsTitle
    }

    /// Keep the original capture as processed and fill only an empty Top 3 slot.
    /// Reusing its ID prevents duplicate tasks if the action is retried.
    func moveToToday(_ id: UUID, top3: inout [TodoItem]) -> PromotionResult {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return .missing }
        let item = items[index]
        let title = item.trimmedTitle
        guard !title.isEmpty else { return .needsTitle }
        func isBlank(_ task: TodoItem) -> Bool {
            task.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        // A slot cleared in Today keeps this capture's ID but no longer holds the task.
        if top3.contains(where: {
            ($0.id == item.id && !isBlank($0)) ||
            $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
                .localizedCaseInsensitiveCompare(title) == .orderedSame
        }) {
            return .alreadyPresent
        }
        // Reuse that cleared slot first, so two rows never share the capture's ID.
        if let slot = top3.prefix(3).firstIndex(where: { $0.id == item.id && isBlank($0) })
            ?? top3.prefix(3).firstIndex(where: { !$0.done && isBlank($0) }) {
            top3[slot] = TodoItem(id: item.id, text: title)
        } else if top3.count < 3 {
            top3.append(TodoItem(id: item.id, text: title))
        } else {
            return .full
        }
        markSent(id, to: "today")
        return .added
    }

    func remove(_ id: UUID) {
        if items.first(where: { $0.id == id })?.voice != nil {
            CaptureTranscriber.shared.cancel(id)
            if CaptureAudio.shared.playingID == id { CaptureAudio.shared.stopPlayback() }
            do { try VoiceLibrary.shared.remove(id) }
            catch { VoiceLibrary.shared.errorMessage = error.localizedDescription; return }
        }
        items.removeAll { $0.id == id }
    }

    func clearDone() {
        for id in items.filter(\.done).map(\.id) { remove(id) }
    }

    func importRecordings() {
        importRecordings(VoiceLibrary.shared.clips)
        CaptureTranscriber.shared.processPending()
    }

    func importRecordings(_ clips: [VoiceClip]) {
        var imported = Set(defaults.stringArray(forKey: "inbox.importedVoiceIDs") ?? [])
        for clip in clips {
            guard !imported.contains(clip.id.uuidString) else { continue }
            if !items.contains(where: { $0.id == clip.id }) {
                items.insert(InboxItem(id: clip.id, text: "Voice capture", createdAt: clip.createdAt,
                                       voice: clip, transcriptionState: "pending", focus: clip.focus), at: 0)
            }
            imported.insert(clip.id.uuidString)
        }
        defaults.set(Array(imported), forKey: "inbox.importedVoiceIDs")
        items.sort { $0.createdAt > $1.createdAt }
    }

    func setTranscription(_ id: UUID, state: String, text: String? = nil, error: String? = nil,
                          originalText: String? = nil) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].transcriptionState = state
        items[index].transcriptionError = error
        // A result must never overwrite text the person edited while recognition was running.
        if let text, originalText == nil || items[index].text == originalText {
            items[index].text = text
        }
    }

    func setTranscriptionLanguage(_ id: UUID, language: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].transcriptionLanguage = language
    }

    @discardableResult
    func setTranslation(_ id: UUID, text: String, language: String, sourceText: String) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].text == sourceText else { return false }
        items[index].translationText = text
        items[index].translationLanguage = language
        items[index].translationSourceText = sourceText
        return true
    }

    private func save() {
        guard loaded else { return }
        defaults.set(try? JSONEncoder().encode(items), forKey: kItems)
    }
    private func decode<T: Decodable>(_ data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
