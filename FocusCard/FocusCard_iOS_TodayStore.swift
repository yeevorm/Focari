import SwiftUI
import Combine

struct TodoItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var text = ""
    var done = false
    init(id: UUID = UUID(), text: String = "", done: Bool = false) {
        self.id = id; self.text = text; self.done = done
    }

    // Tolerate older saves; obsolete display fields are ignored.
    enum CodingKeys: String, CodingKey { case id, text, done }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id           = (try? c.decode(UUID.self,   forKey: .id))           ?? UUID()
        text         = (try? c.decode(String.self, forKey: .text))         ?? ""
        done         = (try? c.decode(Bool.self,   forKey: .done))         ?? false
    }

}
struct RoutineItem: Identifiable, Codable, Equatable {
    var id = UUID(); var text = ""; var done = false
}
// End-of-day snapshot, used for weekly aggregates.
struct DailyStat: Codable, Equatable {
    var day: String            // "yyyy-MM-dd"
    var top3Done: Int
    var routineDone: Int
    var routineTotal: Int
    var top3Texts: [String]
    var completedTop3Texts: [String]

    init(day: String,
         top3Done: Int,
         routineDone: Int,
         routineTotal: Int,
         top3Texts: [String] = [],
         completedTop3Texts: [String] = []) {
        self.day = day
        self.top3Done = top3Done
        self.routineDone = routineDone
        self.routineTotal = routineTotal
        self.top3Texts = top3Texts
        self.completedTop3Texts = completedTop3Texts
    }

    enum CodingKeys: String, CodingKey {
        case day, top3Done, routineDone, routineTotal, top3Texts, completedTop3Texts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(String.self, forKey: .day)
        top3Done = try c.decode(Int.self, forKey: .top3Done)
        routineDone = try c.decode(Int.self, forKey: .routineDone)
        routineTotal = try c.decode(Int.self, forKey: .routineTotal)
        top3Texts = (try? c.decode([String].self, forKey: .top3Texts)) ?? []
        completedTop3Texts = (try? c.decode([String].self, forKey: .completedTop3Texts)) ?? []
    }
}

final class TodayStore: ObservableObject {
    static let shared = TodayStore()
    @Published var northStar: String = ""              { didSet { save() } }
    @Published var top3: [TodoItem] = []               { didSet { save() } }
    @Published var routines: [RoutineItem] = []        { didSet { save() } }
    // Set during Summary review; auto-becomes tomorrow's first Top-3 task on the next day.
    @Published var tomorrowFirstTask: String = ""      { didSet { save() } }
    @Published private(set) var history: [DailyStat] = []   // end-of-day snapshots

    private let kNorth = "today.northStar", kTop3 = "today.top3"
    private let kRout = "today.routines", kTomorrow = "today.tomorrowFirstTask"
    private let kHistory = "today.history", kDay = "today.lastDay", kSeedWeek = "today.lastSeededWeek"
    private var lastDay = ""
    private var lastSeededWeek = ""
    private var loaded = false

    init() {
        let d = UserDefaults.standard
        let previousDefault = "Disciplined actions today, extraordinary results tomorrow."
        let currentDefault = "Do the one thing that makes the rest easier."
        let savedNorthStar = d.string(forKey: kNorth)
        northStar = savedNorthStar ?? currentDefault
        // Update the old starter once; preserve custom text and later example selections.
        if !d.bool(forKey: "today.northStarDefaultUpdated") {
            if savedNorthStar == previousDefault { northStar = currentDefault }
            d.set(northStar, forKey: kNorth)
            d.set(true, forKey: "today.northStarDefaultUpdated")
        }
        if !d.bool(forKey: "today.northStarTypoCorrected") {
            if northStar == "Do the one thing that makes the reset easier." {
                northStar = currentDefault
                d.set(northStar, forKey: kNorth)
            }
            d.set(true, forKey: "today.northStarTypoCorrected")
        }
        top3 = decode(d.data(forKey: kTop3)) ?? [TodoItem(), TodoItem(), TodoItem()]
        routines = decode(d.data(forKey: kRout)) ?? [
            RoutineItem(text: "Pre-market review / plan"),
            RoutineItem(text: "Exercise 30 min"),
            RoutineItem(text: "Write trading journal"),
        ]
        tomorrowFirstTask = d.string(forKey: kTomorrow) ?? ""
        history = decode(d.data(forKey: kHistory)) ?? []
        lastDay = d.string(forKey: kDay) ?? ""
        lastSeededWeek = d.string(forKey: kSeedWeek) ?? ""
        loaded = true
        rolloverIfNeeded()
        routines = LegacyCardMigration.migrate(routines: routines)
        seedDefaultTop3IfNeeded()
        // Existing installs may not change Top 3 on launch; publish once so the widget isn't empty.
        TodayWidgetBridge.publish(top3)
    }

    private func seedDefaultTop3IfNeeded() {
        let defaults = UserDefaults.standard
        let key = "today.defaultTop3Initialized"
        guard !defaults.bool(forKey: key) else { return }

        // Offer editable starter tasks once, without replacing an existing plan.
        if top3.allSatisfy({ !$0.done && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            top3 = [
                TodoItem(text: "Plan today's priorities"),
                TodoItem(text: "Focus on one important task"),
                TodoItem(text: "Review today's progress"),
            ]
        }
        defaults.set(true, forKey: key)
    }

    func watchPlan() -> WatchFocusPlan {
        rolloverIfNeeded()
        let tasks = top3.filter { !$0.done && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { WatchFocusTask(id: "top3." + $0.id.uuidString, text: $0.text, group: "Top 3") }
        let daily = routines.filter { !$0.done && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { WatchFocusTask(id: "routine." + $0.id.uuidString, text: $0.text, group: "Daily Routine") }
        return WatchFocusPlan(day: SessionStore.dayKey(Date()), tasks: tasks + daily)
    }

    func completeFocusTask(_ event: FocusCompletion) {
        rolloverIfNeeded()
        // A late Watch transfer must not check off today's recurring task.
        guard event.taskCompleted, SessionStore.dayKey(event.endedAt) == SessionStore.dayKey(Date()),
              let choice = event.focus.taskChoiceID else { return }
        if let index = top3.firstIndex(where: { "top3." + $0.id.uuidString == choice }) {
            top3[index].done = true
            SessionStore.shared.markCompleted(taskID: top3[index].id.uuidString, text: top3[index].text)
        } else if let index = routines.firstIndex(where: { "routine." + $0.id.uuidString == choice }) {
            routines[index].done = true
        }
    }

    /// Fill empty Top 3 slots in order; never replaces a written or finished task, never grows past 3.
    func fillOpenSlots(with texts: [String]) {
        var items = top3
        for raw in texts {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !items.contains(where: {
                $0.text.trimmingCharacters(in: .whitespacesAndNewlines).localizedCaseInsensitiveCompare(text) == .orderedSame
            }) else { continue }
            if let slot = items.prefix(3).firstIndex(where: {
                !$0.done && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                items[slot] = TodoItem(text: text)
            } else if items.count < 3 {
                items.append(TodoItem(text: text))
            }
        }
        top3 = items
    }

    // On the first open of a new week, seed last week's "one priority" as the first Top-3 task.
    func applyWeeklySeedIfNeeded(currentWeek: String, previousWeekPriority: String) {
        guard lastSeededWeek != currentWeek else { return }
        lastSeededWeek = currentWeek
        UserDefaults.standard.set(lastSeededWeek, forKey: kSeedWeek)

        let p = previousWeekPriority.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !top3.contains(where: { $0.text == p }) else { return }
        var arr = top3
        arr.insert(TodoItem(text: p), at: 0)
        top3 = Array(arr.prefix(3))
    }

    // Live stats for the current day (today isn't in `history` until it rolls over).
    func liveStatToday() -> DailyStat {
        let planned = top3.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let completed = top3.filter { $0.done }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return DailyStat(day: Self.day(Date()),
                         top3Done: top3.filter { $0.done && !$0.text.isEmpty }.count,
                         routineDone: routines.filter { $0.done }.count,
                         routineTotal: routines.count,
                         top3Texts: planned,
                         completedTop3Texts: completed)
    }

    // Called whenever Today/Summary appears: detect a new day and roll over.
    func rolloverIfNeeded() {
        let today = Self.day(Date())
        guard lastDay != today else { return }
        if lastDay.isEmpty { lastDay = today; UserDefaults.standard.set(lastDay, forKey: kDay); return }

        // Snapshot the day that's ending, for weekly aggregates.
        let plannedTop3 = top3.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let completedTop3 = top3.filter { $0.done }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let stat = DailyStat(day: lastDay,
                             top3Done: top3.filter { $0.done && !$0.text.isEmpty }.count,
                             routineDone: routines.filter { $0.done }.count,
                             routineTotal: routines.count,
                             top3Texts: plannedTop3,
                             completedTop3Texts: completedTop3)
        history.removeAll { $0.day == lastDay }
        history.append(stat)
        if history.count > 90 { history = Array(history.suffix(90)) }

        for i in routines.indices { routines[i].done = false }   // routines reset each day

        // Top 3: keep unfinished, drop finished, then seed yesterday's "tomorrow first task" at the top.
        var kept = top3.filter { !$0.done && !$0.text.isEmpty }
        let seed = tomorrowFirstTask.trimmingCharacters(in: .whitespacesAndNewlines)
        if !seed.isEmpty {
            kept.insert(TodoItem(text: seed), at: 0)
            tomorrowFirstTask = ""
        }
        while kept.count < 3 { kept.append(TodoItem()) }
        top3 = Array(kept.prefix(3))

        lastDay = today
        UserDefaults.standard.set(lastDay, forKey: kDay)
    }

    private func save() {
        guard loaded else { return }
        let d = UserDefaults.standard
        d.set(northStar, forKey: kNorth)
        d.set(try? JSONEncoder().encode(top3), forKey: kTop3)
        d.set(try? JSONEncoder().encode(routines), forKey: kRout)
        d.set(tomorrowFirstTask, forKey: kTomorrow)
        d.set(try? JSONEncoder().encode(history), forKey: kHistory)
        TodayWidgetBridge.publish(top3)
    }
    private func decode<T: Decodable>(_ data: Data?) -> T? {
        guard let data else { return nil }; return try? JSONDecoder().decode(T.self, from: data)
    }
    private static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }
}
