import Foundation

/// A persisted logical revision lets both devices edit a session without a
/// delayed background update restoring a timer that was already paused or ended.
nonisolated struct FocusSyncState: Codable, Equatable, Sendable {
    var focus: CaptureFocusContext?
    var revision: Int
    var author: String

    func excludingEndedSessions(_ ids: Set<String>, author: String) -> Self {
        guard let focus, ids.contains(focus.id.uuidString) else { return self }
        return Self(focus: nil, revision: revision + 1, author: author)
    }

    func isNewer(than other: FocusSyncState) -> Bool {
        revision > other.revision || (revision == other.revision && author > other.author)
    }
}

nonisolated enum FocusDevice {
    #if os(watchOS)
    static let current = "watch"
    #else
    static let current = "phone"
    #endif
}

extension CaptureFocusContext {
    /// Only the device that started a session alerts when it ends, so the wrist doesn't get
    /// a second, forwarded iPhone alert. Sessions from older builds (nil) alert on both, as before.
    nonisolated var alertsOnThisDevice: Bool { startedOn == nil || startedOn == FocusDevice.current }

    nonisolated var isComplete: Bool { !isPaused && secondsLeft() == 0 }

    nonisolated func paused(at date: Date = Date()) -> Self {
        var copy = self
        copy.remaining = secondsLeft(at: date)
        copy.endDate = nil
        copy.isPaused = true
        return copy
    }

    nonisolated func resumed(at date: Date = Date()) -> Self {
        var copy = self
        copy.endDate = date.addingTimeInterval(TimeInterval(remaining))
        copy.isPaused = false
        return copy
    }
}


// The phone owns the task list; completed sessions travel as durable events.
nonisolated struct WatchFocusTask: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var text: String
    var group: String
}

nonisolated struct WatchFocusPlan: Codable, Equatable, Sendable {
    var day: String
    var tasks: [WatchFocusTask]
}

nonisolated struct FocusCompletion: Codable, Equatable, Identifiable, Sendable {
    var id: UUID { focus.id }
    var focus: CaptureFocusContext
    var endedAt: Date
    var taskCompleted: Bool

    var elapsedSeconds: Int {
        let planned = focus.plannedSeconds ?? (focus.plannedMinutes ?? 0) * 60
        return max(0, planned - focus.secondsLeft(at: endedAt))
    }
    var timerCompleted: Bool { !focus.isPaused && focus.secondsLeft(at: endedAt) == 0 }
}
