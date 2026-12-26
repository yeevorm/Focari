import SwiftUI
import Combine

// ============================================================================
// Enough for Today — the shutdown card.
//
// This is NOT a card. It is a STATE the DAY enters — which is why it lives in
// Today, not in the Cards catalog, and why ShutdownStore is GLOBAL (one per app).
// A day is either closed or it isn't; that fact can't belong to a card instance.
//
// Today owns the whole ritual: tick the last box -> the Close button appears ->
// you close the day and leave a closing thought.
//
// Its whole purpose: give work a definite END, so "should I do a bit more?"
// stops. No todo app dares to do this — they live on you keeping the app open.
//
// Rules of this card (do not violate them):
//   • Shutdown is DECLARED, never automatic. The deliberate act is the value.
//   • Once closed, NO tasks are shown anywhere. Work is visually over.
//   • No celebration, no confetti, no badges, no streak. Quiet and restrained.
// ============================================================================

final class ShutdownStore: ObservableObject {
    // Per-day state (global — the day itself, not a card)
    @Published var isDone = false           { didSet { b(kDone, isDone) } }
    @Published var doneDay = ""             { didSet { s(kDay, doneDay) } }
    @Published var completed: [String] = [] { didSet { if loaded { d.set(try? JSONEncoder().encode(completed), forKey: kItems) } } }
    @Published var didTheOne: Bool? = nil   { didSet { if loaded { d.set(didTheOne.map { $0 ? 1 : 0 } ?? -1, forKey: kOne) } } }

    // Config
    @Published var closingLine = ShutdownStore.defLine { didSet { s(kLine, closingLine) } }

    static let defLine = "The rest can wait."
    static let suggestions = [
        "The rest can wait.",
        "What needed doing, got done.",
        "Let tomorrow hold the rest.",
        "Close the laptop. Walk away."
    ]

    private let d = UserDefaults.standard
    private let kDone  = "shutdown.done"
    private let kDay   = "shutdown.day"
    private let kItems = "shutdown.items"
    private let kOne   = "shutdown.one"
    private let kLine  = "shutdown.line"
    private var loaded = false

    init() {
        isDone  = d.bool(forKey: kDone)
        doneDay = d.string(forKey: kDay) ?? ""
        if let data = d.data(forKey: kItems),
           let c = try? JSONDecoder().decode([String].self, from: data) { completed = c }
        let one = d.object(forKey: kOne) as? Int ?? -1
        didTheOne = one < 0 ? nil : (one == 1)
        closingLine = d.string(forKey: kLine) ?? Self.defLine
        loaded = true
        rolloverIfNeeded()
    }
    private func s(_ k: String, _ v: String) { if loaded { d.set(v, forKey: k) } }
    private func b(_ k: String, _ v: Bool)   { if loaded { d.set(v, forKey: k) } }

    // New day → the day is open again. Shutdown never carries over.
    func rolloverIfNeeded() {
        let today = SessionStore.dayKey(Date())
        if doneDay != today {
            isDone = false
            completed = []
            didTheOne = nil
            doneDay = today
        }
    }

    /// Declare the day closed. Snapshots what got done — nothing else.
    func shutDown(completed items: [String], theOne: Bool? = nil) {
        completed = items
        didTheOne = theOne
        doneDay = SessionStore.dayKey(Date())
        isDone = true
    }

    func reopen() {
        isDone = false
        didTheOne = nil
    }

    func reset() {
        isDone = false
        completed = []
        didTheOne = nil
        closingLine = Self.defLine
    }

}

// The one deliberate act. Lives on the Today page, where the last box gets ticked.
struct ShutdownCloseButton: View {
    let enabled: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text("Enough for today · Close")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(enabled ? FC.paper : FC.ink)
                Text(enabled ? "Declare the day done" : "Finish your Top 3 first")
                    .font(.system(size: 11))
                    .foregroundColor(enabled ? FC.paper.opacity(0.85) : FC.muted)
            }
            .frame(maxWidth: .infinity).padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(enabled ? FC.ink : Color.clear)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(FC.ink, lineWidth: 2))
            )
        }.buttonStyle(.plain)
        .disabled(!enabled)
    }
}
