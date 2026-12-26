import Foundation

/// Decode retired cards solely to preserve existing installations' data.
struct CardInstance: Identifiable, Codable, Equatable {
    var id = UUID()
    var type: String
    var name: String
}

enum LegacyCardMigration {
    static func migrate(routines: [RoutineItem], defaults: UserDefaults = .standard,
                        day: String = SessionStore.dayKey(Date())) -> [RoutineItem] {
        guard !defaults.bool(forKey: "cards.retired.migrated") else { return routines }
        let data = defaults.data(forKey: "cards.list")
        let cards: [CardInstance]
        if let data {
            guard let decoded = try? JSONDecoder().decode([CardInstance].self, from: data) else {
                return routines
            }
            cards = decoded
        } else {
            cards = []
        }
        FocusPreferences.migrate(cards: cards, defaults: defaults)
        var result = routines
        for card in cards where card.type == "habit" {
            let base = "habit.\(card.id.uuidString)."
            let selectedMode = defaults.string(forKey: base + "mode") ?? "breakIt"
            for mode in ["breakIt", "buildIt"] {
                let prefix = base + mode + "."
                let flatName = mode == selectedMode ? defaults.string(forKey: base + "behavior") : nil
                let name = (defaults.string(forKey: prefix + "name")
                            ?? defaults.string(forKey: prefix + "behavior") ?? flatName ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let active = defaults.object(forKey: prefix + "active") as? Bool ?? !name.isEmpty
                guard active, !name.isEmpty else { continue }
                let flatRecords = mode == selectedMode ? defaults.data(forKey: base + "records") : nil
                let records = (defaults.data(forKey: prefix + "records") ?? flatRecords)
                    .flatMap { try? JSONDecoder().decode([String: Bool].self, from: $0) } ?? [:]
                result.append(RoutineItem(text: mode == "breakIt" ? "Hold: \(name)" : name,
                                          done: records[day] == true))
            }
        }
        // Persist before marking complete; never remove the original rules or history.
        guard let encoded = try? JSONEncoder().encode(result) else { return routines }
        defaults.set(encoded, forKey: "today.routines")
        defaults.set(true, forKey: "cards.retired.migrated")
        return result
    }
}
