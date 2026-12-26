import Foundation
import AVFoundation
import Observation

nonisolated struct CaptureFocusContext: Codable, Equatable, Sendable {
    var id: UUID
    var task: String
    var endDate: Date?
    var remaining: Int
    var isPaused: Bool
    var plannedMinutes: Int?
    var taskChoiceID: String?
    var plannedSeconds: Int?
    /// FocusDevice that started the session; it alone schedules the end-of-session alert.
    var startedOn: String? = nil

    func secondsLeft(at date: Date = Date()) -> Int {
        isPaused ? remaining : max(0, Int(ceil((endDate ?? date).timeIntervalSince(date))))
    }
}

nonisolated struct VoiceClip: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var createdAt: Date
    var duration: TimeInterval
    var source: String
    var focus: CaptureFocusContext?
    var isComplete: Bool
    var receivedByPhone: Bool = false
}

/// Audio and its metadata live together on disk. A journal is written before
/// recording so an interrupted app can recover the recording on next launch.
nonisolated enum CaptureFiles {
    static func directory() throws -> URL {
        let url = try FileManager.default.url(for: .applicationSupportDirectory,
                                             in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("VoiceCaptures", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func audioURL(_ id: UUID) throws -> URL {
        try directory().appendingPathComponent(id.uuidString + ".m4a")
    }

    static func save(_ clip: VoiceClip) throws {
        try JSONEncoder().encode(clip).write(
            to: directory().appendingPathComponent(clip.id.uuidString + ".json"), options: .atomic)
    }

    /// Removes an unsaved recording's audio and journal.
    static func discard(_ id: UUID) {
        guard let folder = try? directory() else { return }
        for ext in ["m4a", "json"] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(id.uuidString + "." + ext))
        }
    }

    /// Called synchronously inside WCSession's file callback, before its temporary file disappears.
    static func receive(_ url: URL, metadata: Data) throws -> UUID {
        var clip = try JSONDecoder().decode(VoiceClip.self, from: metadata)
        guard clip.isComplete, clip.duration.isFinite, clip.duration > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let destination = try audioURL(clip.id)
        let tombstone = try directory().appendingPathComponent(clip.id.uuidString + ".deleted")
        if FileManager.default.fileExists(atPath: tombstone.path) { return clip.id }
        if !FileManager.default.fileExists(atPath: destination.path) {
            // Publish only a complete copy. An interrupted copy must not be
            // mistaken for a successfully received recording on the next retry.
            let staging = destination.deletingLastPathComponent()
                .appendingPathComponent(UUID().uuidString + ".incoming")
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.copyItem(at: url, to: staging)
            try FileManager.default.moveItem(at: staging, to: destination)
        }
        clip.receivedByPhone = true
        try save(clip)
        return clip.id
    }
}

@MainActor @Observable
final class VoiceLibrary {
    static let shared = VoiceLibrary()
    private(set) var clips: [VoiceClip] = []
    var errorMessage: String?

    init() { reload(recoverIncomplete: true) }

    func reload(recoverIncomplete: Bool = false) {
        do {
            let files = try FileManager.default.contentsOfDirectory(at: CaptureFiles.directory(),
                                                                   includingPropertiesForKeys: nil)
            var loaded: [VoiceClip] = []
            for file in files where file.pathExtension == "json" {
                guard var clip = try? JSONDecoder().decode(VoiceClip.self, from: Data(contentsOf: file)) else {
                    errorMessage = "One recording's metadata couldn't be read. Its audio is kept on this device."
                    continue
                }
                let tombstone = file.deletingPathExtension().appendingPathExtension("deleted")
                if FileManager.default.fileExists(atPath: tombstone.path) { continue }
                if !clip.isComplete {
                    guard recoverIncomplete else { continue }
                    // A crash or system termination may leave a playable partial recording.
                    if let player = try? AVAudioPlayer(contentsOf: CaptureFiles.audioURL(clip.id)), player.duration > 0 {
                        clip.duration = player.duration
                        clip.isComplete = true
                        try CaptureFiles.save(clip)
                    } else { continue }
                }
                loaded.append(clip)
            }
            clips = loaded.sorted { $0.createdAt > $1.createdAt }
        } catch { errorMessage = "Couldn't read saved recordings: \(error.localizedDescription)" }
    }

    func save(_ clip: VoiceClip) throws {
        try CaptureFiles.save(clip)
        clips.removeAll { $0.id == clip.id }
        if clip.isComplete { clips.insert(clip, at: 0) }
        clips.sort { $0.createdAt > $1.createdAt }
    }

    func acknowledge(_ id: UUID) {
        guard var clip = clips.first(where: { $0.id == id }) else { return }
        clip.receivedByPhone = true
        do { try save(clip) } catch { errorMessage = error.localizedDescription }
    }

    func remove(_ id: UUID) throws {
        let folder = try CaptureFiles.directory()
        // A retried Watch transfer must not resurrect a recording deleted on iPhone.
        try Data().write(to: folder.appendingPathComponent(id.uuidString + ".deleted"), options: .atomic)
        for ext in ["m4a", "json"] {
            let url = folder.appendingPathComponent(id.uuidString + "." + ext)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
        clips.removeAll { $0.id == id }
    }
}
