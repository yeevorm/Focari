import Foundation

enum FocusPreferences {
    static let taskKey = "focus.preferences.task"
    static let minutesKey = "focus.preferences.minutes"
    static let ruleKey = "focus.preferences.rule"

    /// Move the first saved Focus card's settings into the unified flow once.
    /// Legacy per-card values remain intact, including additional cards.
    static func migrate(cards: [CardInstance], defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "focus.preferences.migrated") else { return }
        let legacy = cards.filter { $0.type == "focus" }
        let card = legacy.first(where: {
            !(defaults.string(forKey: "focuscard.\($0.id.uuidString).task") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) ?? legacy.first
        if let card {
            let prefix = "focuscard.\(card.id.uuidString)."
            for (old, new) in [("task", taskKey), ("min", minutesKey), ("rule", ruleKey)] {
                if defaults.object(forKey: new) == nil, let value = defaults.object(forKey: prefix + old) {
                    defaults.set(value, forKey: new)
                }
            }
        }
        defaults.set(true, forKey: "focus.preferences.migrated")
    }
}
