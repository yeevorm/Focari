import Foundation
import Testing
@testable import FocusCard

@MainActor
struct CaptureTests {
    @Test func focusCardMigrationPreservesSettingsAndDoesNotOverwriteNewPreferences() throws {
        let name = "FocusPreferencesTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let card = CardInstance(type: "focus", name: "Focus Session")
        let prefix = "focuscard.\(card.id.uuidString)."
        defaults.set("Write proposal", forKey: prefix + "task")
        defaults.set(90, forKey: prefix + "min")
        defaults.set("No messaging", forKey: prefix + "rule")
        FocusPreferences.migrate(cards: [card], defaults: defaults)
        #expect(defaults.string(forKey: FocusPreferences.taskKey) == "Write proposal")
        #expect(defaults.integer(forKey: FocusPreferences.minutesKey) == 90)
        #expect(defaults.string(forKey: FocusPreferences.ruleKey) == "No messaging")
        defaults.set(15, forKey: FocusPreferences.minutesKey)
        FocusPreferences.migrate(cards: [card], defaults: defaults)
        #expect(defaults.integer(forKey: FocusPreferences.minutesKey) == 15)
        #expect(defaults.string(forKey: prefix + "task") == "Write proposal")
    }

    @Test func retiredCardsMigrateActiveHabitsOnceWithoutLosingHistory() throws {
        let suite = "CardMigrationTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let card = CardInstance(type: "habit", name: "Habits")
        defaults.set(try JSONEncoder().encode([card]), forKey: "cards.list")
        let prefix = "habit.\(card.id.uuidString)."
        defaults.set("Read", forKey: prefix + "buildIt.name")
        defaults.set(true, forKey: prefix + "buildIt.active")
        defaults.set("After lunch", forKey: prefix + "buildIt.trigger")
        let records = try JSONEncoder().encode(["2026-11-26": true])
        defaults.set(records, forKey: prefix + "buildIt.records")
        defaults.set("Scrolling", forKey: prefix + "breakIt.name")
        defaults.set(false, forKey: prefix + "breakIt.active")
        let original = (1...5).map { RoutineItem(text: "Routine \($0)") }
        let migrated = LegacyCardMigration.migrate(routines: original, defaults: defaults, day: "2026-11-26")
        #expect(migrated.count == 6)
        #expect(migrated.last?.text == "Read")
        #expect(migrated.last?.done == true)
        #expect(Array(migrated.prefix(5)) == original)
        #expect(defaults.data(forKey: prefix + "buildIt.records") == records)
        #expect(defaults.string(forKey: prefix + "buildIt.trigger") == "After lunch")
        #expect(LegacyCardMigration.migrate(routines: migrated, defaults: defaults) == migrated)
        // Removing a migrated item must not cause it to reappear on launch.
        #expect(LegacyCardMigration.migrate(routines: original, defaults: defaults) == original)
    }

    @Test func watchFocusCompletionPreservesTimingThroughPauseAndResume() throws {
        let start = Date(timeIntervalSince1970: 1000)
        let focus = CaptureFocusContext(id: UUID(), task: "Read", endDate: start.addingTimeInterval(1800),
            remaining: 1800, isPaused: false, plannedMinutes: 30,
            taskChoiceID: "routine.example", plannedSeconds: 1800)
        let paused = focus.paused(at: start.addingTimeInterval(120))
        let resumed = paused.resumed(at: start.addingTimeInterval(720))
        let event = FocusCompletion(focus: resumed, endedAt: start.addingTimeInterval(780), taskCompleted: false)
        #expect(event.elapsedSeconds == 180)
        #expect(!event.timerCompleted)
        #expect(event.focus.taskChoiceID == focus.taskChoiceID)
        let completed = FocusCompletion(focus: resumed, endedAt: start.addingTimeInterval(2500), taskCompleted: false)
        #expect(completed.elapsedSeconds == 1800)
        #expect(completed.timerCompleted)
        #expect(!completed.taskCompleted)
        #expect(try JSONDecoder().decode(FocusCompletion.self, from: JSONEncoder().encode(event)) == event)
    }

    @Test func watchFocusLogIsIdempotentAcrossReloads() throws {
        let suite = "WatchFocusLogTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let end = Date()
        let focus = CaptureFocusContext(id: UUID(), task: "Write", endDate: end,
            remaining: 60, isPaused: false, plannedMinutes: 1, plannedSeconds: 60)
        let event = FocusCompletion(focus: focus, endedAt: end, taskCompleted: false)
        let store = SessionStore(defaults: defaults)
        store.record(event)
        store.record(event)
        let reloaded = SessionStore(defaults: defaults)
        reloaded.record(event)
        #expect(reloaded.sessions.count == 1)
        #expect(reloaded.sessions.first?.id == focus.id)
        #expect(reloaded.sessions.first?.elapsedSeconds == 60)
        #expect(reloaded.sessions.first?.completed == true)
    }

    @Test func endedSessionCannotReturnFromNewerDelayedSnapshot() {
        let focus = CaptureFocusContext(id: UUID(), task: "Done", endDate: Date(),
            remaining: 0, isPaused: false, plannedMinutes: 30)
        let delayed = FocusSyncState(focus: focus, revision: 99, author: "phone")
        let resolved = delayed.excludingEndedSessions([focus.id.uuidString], author: "watch")
        #expect(resolved.focus == nil)
        #expect(resolved.isNewer(than: delayed))
        let other = FocusSyncState(focus: CaptureFocusContext(id: UUID(), task: "Next",
            endDate: Date().addingTimeInterval(60), remaining: 60, isPaused: false), revision: 100, author: "phone")
        #expect(other.excludingEndedSessions([focus.id.uuidString], author: "watch") == other)
    }

    private func withStore(_ body: (InboxStore, UserDefaults) throws -> Void) throws {
        let name = "CaptureTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(InboxStore(defaults: defaults), defaults)
    }

    @Test func legacyTextCapturesDecode() throws {
        let id = UUID()
        let data = Data("""
        [{"id":"\(id.uuidString)","text":"Keep this thought","createdAt":10,"done":false}]
        """.utf8)
        let item = try #require(JSONDecoder().decode([InboxItem].self, from: data).first)
        #expect(item.id == id)
        #expect(item.text == "Keep this thought")
        #expect(item.voice == nil)
        #expect(item.focus == nil)
        #expect(item.transcriptionLanguage == nil)
        #expect(item.translationText == nil)
    }

    @Test func translationPersistsWithoutReplacingOriginal() throws {
        try withStore { store, defaults in
            let clip = VoiceClip(id: UUID(), createdAt: Date(), duration: 3,
                                 source: "iPhone", focus: nil, isComplete: true)
            store.importRecordings([clip])
            store.setTranscription(clip.id, state: "complete", text: "这个 feature 需要优化")
            #expect(store.setTranslation(clip.id, text: "This feature needs improvement.",
                                        language: "en", sourceText: "这个 feature 需要优化"))
            let reloaded = InboxStore(defaults: defaults)
            let item = try #require(reloaded.items.first)
            #expect(item.text == "这个 feature 需要优化")
            #expect(item.translationText == "This feature needs improvement.")
            #expect(item.translationLanguage == "en")
            #expect(item.translationSourceText == item.text)
            #expect(reloaded.update(clip.id, text: "Changed while translating"))
            #expect(!reloaded.setTranslation(clip.id, text: "Stale result", language: "fr",
                                            sourceText: item.text))
            #expect(reloaded.items.first?.translationText == item.translationText)
            #expect(reloaded.items.first?.translationSourceText != reloaded.items.first?.text)
        }
    }

    @Test func recordingLanguagesAreIndependentAndPersistAcrossLaunches() throws {
        try withStore { store, defaults in
            let chinese = VoiceClip(id: UUID(), createdAt: Date(), duration: 12,
                                    source: "iPhone", focus: nil, isComplete: true)
            let english = VoiceClip(id: UUID(), createdAt: Date(), duration: 15,
                                    source: "Apple Watch", focus: nil, isComplete: true)
            store.importRecordings([chinese, english])
            store.setTranscriptionLanguage(chinese.id, language: "zh-CN")
            store.setTranscriptionLanguage(english.id, language: "en-US")
            let reloaded = InboxStore(defaults: defaults)
            #expect(reloaded.items.first(where: { $0.id == chinese.id })?.transcriptionLanguage == "zh-CN")
            #expect(reloaded.items.first(where: { $0.id == english.id })?.transcriptionLanguage == "en-US")
            reloaded.setTranscriptionLanguage(chinese.id, language: "fr-FR")
            #expect(reloaded.items.first(where: { $0.id == english.id })?.transcriptionLanguage == "en-US")
        }
    }

    @Test func duplicateTransfersAndRelaunchKeepOneCapture() throws {
        try withStore { store, defaults in
            let clip = VoiceClip(id: UUID(), createdAt: Date(), duration: 12,
                                 source: "Apple Watch", focus: nil, isComplete: true)
            store.importRecordings([clip, clip])
            #expect(store.items.count == 1)
            #expect(store.items.first?.voice?.duration == 12)
            let reloaded = InboxStore(defaults: defaults)
            reloaded.importRecordings([clip])
            #expect(reloaded.items.count == 1)
        }
    }

    @Test func transcriptDoesNotOverwriteAnEdit() throws {
        try withStore { store, _ in
            let clip = VoiceClip(id: UUID(), createdAt: Date(), duration: 12,
                                 source: "iPhone", focus: nil, isComplete: true)
            store.importRecordings([clip])
            #expect(store.update(clip.id, text: "My correction"))
            store.setTranscription(clip.id, state: "complete", text: "Machine transcript", originalText: "Voice capture")
            #expect(store.items.first?.text == "My correction")
            #expect(store.items.first?.transcriptionState == "complete")
        }
    }

    @Test func voicePromotionPreservesOriginalAndDoesNotOverwriteTopThree() throws {
        try withStore { store, _ in
            let clip = VoiceClip(id: UUID(), createdAt: Date(), duration: 12,
                                 source: "Apple Watch", focus: nil, isComplete: true)
            store.importRecordings([clip])
            store.setTranscription(clip.id, state: "complete", text: "Remember to send the proposal before Friday")
            var tasks = [TodoItem(text: "A"), TodoItem(text: "B"), TodoItem(text: "C")]
            // A capture needs a short title before it can take a Top 3 slot.
            #expect(store.moveToToday(clip.id, top3: &tasks) == .needsTitle)
            store.setTitle(clip.id, title: "  Send proposal  ")
            #expect(store.moveToToday(clip.id, top3: &tasks) == .full)
            #expect(tasks.map(\.text) == ["A", "B", "C"])
            tasks.removeLast()
            #expect(store.moveToToday(clip.id, top3: &tasks) == .added)
            #expect(tasks.last?.text == "Send proposal")
            #expect(store.items.first?.text == "Remember to send the proposal before Friday")
            #expect(store.items.first?.voice == clip)
            // Sending doesn't archive: the capture stays pending and records where it went.
            #expect(store.items.first?.done == false)
            #expect(store.items.first?.sentTo == ["today"])
            #expect(store.moveToToday(clip.id, top3: &tasks) == .alreadyPresent)

            // Clearing the task in Today frees it to be added again, into the same slot.
            tasks[2].text = ""
            #expect(store.moveToToday(clip.id, top3: &tasks) == .added)
            #expect(tasks.map(\.text) == ["A", "B", "Send proposal"])
            #expect(Set(tasks.map(\.id)).count == tasks.count)
        }
    }

    @Test func focusTimeUsesDeadlineAndPauseSnapshot() {
        let now = Date()
        var focus = CaptureFocusContext(id: UUID(), task: "Write",
                                        endDate: now.addingTimeInterval(20), remaining: 20, isPaused: false)
        #expect(focus.secondsLeft(at: now.addingTimeInterval(7)) == 13)
        #expect(focus.secondsLeft(at: now.addingTimeInterval(25)) == 0)
        focus.isPaused = true
        #expect(focus.secondsLeft(at: now.addingTimeInterval(25)) == 20)
    }

    @Test func resumeUsesPausedRemainingTime() {
        let start = Date(timeIntervalSince1970: 1_000)
        let focus = CaptureFocusContext(id: UUID(), task: "Write",
                                       endDate: start.addingTimeInterval(60), remaining: 60, isPaused: false)
        let paused = focus.paused(at: start.addingTimeInterval(20))
        #expect(paused.secondsLeft(at: start.addingTimeInterval(200)) == 40)
        let resumed = paused.resumed(at: start.addingTimeInterval(200))
        #expect(resumed.endDate == start.addingTimeInterval(240))
        #expect(resumed.id == focus.id)
    }

    @Test func focusChoiceSurvivesSyncAndPauseWithoutMatchingTaskText() throws {
        let id = "routine." + UUID().uuidString
        let focus = CaptureFocusContext(id: UUID(), task: "Read",
            endDate: Date().addingTimeInterval(60), remaining: 60, isPaused: false,
            plannedMinutes: 1, taskChoiceID: id)
        let restored = try JSONDecoder().decode(CaptureFocusContext.self, from: JSONEncoder().encode(focus))
        #expect(restored.paused().resumed().taskChoiceID == id)
        let legacy = Data("""
        {"id":"\(UUID().uuidString)","task":"Read","remaining":60,"isPaused":true}
        """.utf8)
        #expect(try JSONDecoder().decode(CaptureFocusContext.self, from: legacy).taskChoiceID == nil)
    }

    @Test func delayedFocusUpdateCannotRestoreEndedSession() {
        let old = FocusSyncState(focus: CaptureFocusContext(id: UUID(), task: "Write",
            endDate: Date().addingTimeInterval(60), remaining: 60, isPaused: false), revision: 3, author: "watch")
        let ended = FocusSyncState(focus: nil, revision: 4, author: "phone")
        #expect(!old.isNewer(than: ended))
        #expect(ended.isNewer(than: old))
        let simultaneous = FocusSyncState(focus: nil, revision: 4, author: "watch")
        #expect(simultaneous.isNewer(than: ended) != ended.isNewer(than: simultaneous))
    }

    @Test func deletionTombstonePreventsRedelivery() throws {
        let id = UUID()
        let folder = try CaptureFiles.directory()
        defer {
            for ext in ["m4a", "json", "deleted"] {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(id.uuidString + "." + ext))
            }
        }
        try Data().write(to: folder.appendingPathComponent(id.uuidString + ".deleted"))
        let clip = VoiceClip(id: id, createdAt: Date(), duration: 1,
                             source: "Apple Watch", focus: nil, isComplete: true)
        let result = try CaptureFiles.receive(URL(fileURLWithPath: "/does-not-exist"),
                                             metadata: JSONEncoder().encode(clip))
        #expect(result == id)
        #expect(!FileManager.default.fileExists(atPath: try CaptureFiles.audioURL(id).path))
    }

    @Test func failedFileDeliveryCanRetryAndDuplicateKeepsOriginalBytes() throws {
        let id = UUID()
        let folder = try CaptureFiles.directory()
        let source = folder.appendingPathComponent(UUID().uuidString + ".test-source")
        let destination = try CaptureFiles.audioURL(id)
        let metadataURL = folder.appendingPathComponent(id.uuidString + ".json")
        defer {
            for url in [source, destination, metadataURL] {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let clip = VoiceClip(id: id, createdAt: Date(), duration: 3,
                             source: "Apple Watch", focus: nil, isComplete: true)
        let metadata = try JSONEncoder().encode(clip)
        #expect(throws: (any Error).self) {
            try CaptureFiles.receive(source, metadata: metadata)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(!FileManager.default.fileExists(atPath: metadataURL.path))
        let original = Data("Original recording bytes".utf8)
        try original.write(to: source)
        #expect(try CaptureFiles.receive(source, metadata: metadata) == id)
        try Data("Duplicate delivery must not replace saved audio".utf8).write(to: source)
        #expect(try CaptureFiles.receive(source, metadata: metadata) == id)
        #expect(try Data(contentsOf: destination) == original)
        let restored = try JSONDecoder().decode(VoiceClip.self, from: Data(contentsOf: metadataURL))
        #expect(restored.id == id)
        #expect(restored.receivedByPhone)
        #expect(restored.isComplete)
    }
}
