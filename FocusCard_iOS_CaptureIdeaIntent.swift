import AppIntents

// ---------------------------------------------------------------------------
// CaptureIdeaIntent — "Hey Siri, Capture to Focari…"
//
// A hands-free path into the Inbox. When the app isn't running, iOS launches
// it in the background to run this, so `InboxStore.shared` reads/writes the
// same UserDefaults the UI does — the note is simply there next time you open
// QuickCaptureView.
//
// Free-form spoken text can't be predicted inside an App Shortcut phrase, so
// the flow is: say the trigger phrase → Siri asks "What would you like to capture?" → you dictate
// the thought. Passing `idea` directly (e.g. from the Shortcuts app) skips the
// prompt.
// ---------------------------------------------------------------------------
struct CaptureIdeaIntent: AppIntent {
    static var title: LocalizedStringResource = "Capture to Focari"
    static var description = IntentDescription("Save a thought to your Focari Capture inbox.")

    // Prompt for the text if it wasn't supplied up front.
    @Parameter(title: "Thought", requestValueDialog: "What would you like to capture?")
    var idea: String

    static var parameterSummary: some ParameterSummary {
        Summary("Capture to Focari: \(\.$idea)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard InboxStore.shared.capture(idea) else {
            return .result(dialog: "No text was provided. Nothing was saved.")
        }
        return .result(dialog: "Saved.")
    }
}

// Auto-registers the spoken phrases at install time — no Siri entitlement and
// no manual donation needed. `\(.applicationName)` must appear in every phrase.
struct FocusCardShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureIdeaIntent(),
            // Keep existing voice triggers compatible while presenting English UI.
            phrases: [
                "记到 \(.applicationName)",
                "在 \(.applicationName) 记一笔",
                "用 \(.applicationName) 记一下",
                "Capture to \(.applicationName)"
            ],
            shortTitle: "Quick Capture",
            systemImageName: "moon.stars"
        )
    }
}
