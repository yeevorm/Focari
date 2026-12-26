import SwiftUI
import Combine

struct FocusSession: Identifiable, Codable, Equatable {
    var id = UUID()
    var taskText: String
    var minutes: Int          // planned duration of the session
    var date: Date
    var completed: Bool        // true = finished, false = ended early
    var elapsedSeconds: Int?
}

// A Top-3 task the user ticked done. Distinct from a FocusSession (no timer, no
// minutes) — this is the plain "I finished it" log surfaced in Summary. Keyed by
// the originating TodoItem id + day so ticking is idempotent and un-ticking undoes.
struct CompletedTask: Identifiable, Codable, Equatable {
    var id = UUID()
    var taskID: String        // TodoItem.id.uuidString it came from
    var text: String
    var date: Date
}

final class SessionStore: ObservableObject {
    static let shared = SessionStore()
    @Published private(set) var sessions: [FocusSession] = []
    @Published private(set) var completedTasks: [CompletedTask] = []        // ticked Top-3 tasks
    @Published private(set) var reflections: [String: String] = [:]        // "yyyy-MM-dd" -> note
    @Published private(set) var weeklyReviews: [String: String] = [:]      // week-start "yyyy-MM-dd" -> note
    @Published private(set) var nextWeekFocus: [String: String] = [:]      // week-start "yyyy-MM-dd" -> priority

    private let key = "sessions.v1"
    private let completedKey = "completedTasks.v1"
    private let reflectionKey = "reflections.v1"
    private let weeklyKey = "weeklyReviews.v1"
    private let nextWeekKey = "nextWeekFocus.v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    // MARK: - Weekly notes
    func weeklyReview(for week: Date = Date()) -> String { weeklyReviews[Self.weekKey(week)] ?? "" }
    func setWeeklyReview(_ text: String, for week: Date = Date()) {
        let k = Self.weekKey(week)
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { weeklyReviews[k] = nil } else { weeklyReviews[k] = text }
        defaults.set(try? JSONEncoder().encode(weeklyReviews), forKey: weeklyKey)
    }
    func nextWeek(for week: Date = Date()) -> String { nextWeekFocus[Self.weekKey(week)] ?? "" }
    func setNextWeek(_ text: String, for week: Date = Date()) {
        let k = Self.weekKey(week)
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { nextWeekFocus[k] = nil } else { nextWeekFocus[k] = text }
        defaults.set(try? JSONEncoder().encode(nextWeekFocus), forKey: nextWeekKey)
    }

    // Completed focus minutes on a given day.
    func focusMinutes(on day: Date) -> Int {
        let cal = Calendar.current
        return sessions.filter { cal.isDate($0.date, inSameDayAs: day) && $0.completed }
            .reduce(0) { $0 + ($1.elapsedSeconds.map { $0 / 60 } ?? $1.minutes) }
    }

    // Weeks run Monday–Sunday.
    static var weekCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2   // Monday
        return c
    }
    static func weekKey(_ d: Date) -> String {
        let start = weekCalendar.dateInterval(of: .weekOfYear, for: d)?.start ?? d
        return dayKey(start)
    }

    // MARK: - Daily reflection
    func reflection(for day: Date = Date()) -> String { reflections[Self.dayKey(day)] ?? "" }

    func setReflection(_ text: String, for day: Date = Date()) {
        let k = Self.dayKey(day)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { reflections[k] = nil } else { reflections[k] = text }
        defaults.set(try? JSONEncoder().encode(reflections), forKey: reflectionKey)
    }

    static func dayKey(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    // "Showing up" streak: consecutive days with a written daily review.
    // Today not being done yet doesn't break it — we count back from yesterday in that case.
    var reviewStreak: Int {
        let cal = Calendar.current
        var day = Date()
        if reflection(for: day).isEmpty { day = cal.date(byAdding: .day, value: -1, to: day)! }
        var count = 0
        while !reflection(for: day).isEmpty {
            count += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return count
    }

    func log(taskText: String, minutes: Int, completed: Bool) {
        let text = taskText.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = FocusSession(taskText: text.isEmpty ? "Deep work" : text,
                             minutes: minutes, date: Date(), completed: completed)
        sessions.insert(s, at: 0)     // newest first
        save()
    }

    /// Use the session ID as the log identity so retried Watch delivery is idempotent.
    func record(_ event: FocusCompletion) {
        guard !sessions.contains(where: { $0.id == event.id }) else { return }
        sessions.insert(FocusSession(id: event.id, taskText: event.focus.task,
            minutes: event.focus.plannedMinutes ?? 0, date: event.endedAt,
            completed: event.timerCompleted, elapsedSeconds: event.elapsedSeconds), at: 0)
        sessions.sort { $0.date > $1.date }
        save()
    }

    func delete(_ s: FocusSession) {
        sessions.removeAll { $0.id == s.id }
        save()
    }

    // MARK: - Completed Top-3 tasks
    // Idempotent: ticking a task that's already logged today does nothing, so the
    // reconcile pass in TodayView can be called freely on every top3 change.
    func markCompleted(taskID: String, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let cal = Calendar.current
        guard !completedTasks.contains(where: { $0.taskID == taskID && cal.isDateInToday($0.date) }) else { return }
        completedTasks.insert(CompletedTask(taskID: taskID, text: t, date: Date()), at: 0)
        saveCompleted()
    }

    // Un-ticking undoes today's entry for that task (reversible completion).
    func unmarkCompleted(taskID: String) {
        let cal = Calendar.current
        let before = completedTasks.count
        completedTasks.removeAll { $0.taskID == taskID && cal.isDateInToday($0.date) }
        if completedTasks.count != before { saveCompleted() }
    }

    func completedCount(on day: Date = Date()) -> Int {
        let cal = Calendar.current
        return completedTasks.filter { cal.isDate($0.date, inSameDayAs: day) }.count
    }

    private func saveCompleted() {
        defaults.set(try? JSONEncoder().encode(completedTasks), forKey: completedKey)
    }

    func clearAll() {
        sessions.removeAll()
        completedTasks.removeAll()
        save()
        saveCompleted()
    }

    // Totals for a given day (defaults to today)
    func totals(on day: Date = Date()) -> (count: Int, minutes: Int) {
        let cal = Calendar.current
        let todays = sessions.filter { cal.isDate($0.date, inSameDayAs: day) && $0.completed }
        return (todays.count, todays.reduce(0) { $0 + ($1.elapsedSeconds.map { $0 / 60 } ?? $1.minutes) })
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(sessions), forKey: key)
    }
    private func load() {
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([FocusSession].self, from: data) {
            sessions = decoded
        }
        if let data = defaults.data(forKey: completedKey),
           let decoded = try? JSONDecoder().decode([CompletedTask].self, from: data) {
            completedTasks = decoded
        }
        if let data = defaults.data(forKey: reflectionKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            reflections = decoded
        }
        if let data = defaults.data(forKey: weeklyKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            weeklyReviews = decoded
        }
        if let data = defaults.data(forKey: nextWeekKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            nextWeekFocus = decoded
        }
    }
}
