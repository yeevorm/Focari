import SwiftUI

struct ContentView: View {
    @StateObject private var sessions = SessionStore.shared
    @StateObject private var today = TodayStore.shared
    @StateObject private var shutdown = ShutdownStore()
    @StateObject private var session = FocusSessionStore.shared
    @State private var tab = 0
    @State private var summaryPath = NavigationPath()

    var body: some View {
        phoneMode
        .environmentObject(sessions)
        .environmentObject(today)
        .environmentObject(shutdown)
        .environmentObject(session)
        .environmentObject(InboxStore.shared)   // night captures — shared with the Siri intent
    }

    private var phoneMode: some View {
        TabView(selection: $tab) {
            TodayView().tabItem { Label("Today", systemImage: "sun.max") }.tag(0)
            QuickCaptureView().tabItem { Label("Capture", systemImage: "sparkles") }.tag(4)
            SessionsView(path: $summaryPath).tabItem { Label("Summary", systemImage: "chart.bar") }.tag(2)
        }
        .onAppear { CaptureConnectivity.shared.publishTodayPlan() }
        .onChange(of: today.top3) { _, _ in CaptureConnectivity.shared.publishTodayPlan() }
        .onChange(of: today.routines) { _, _ in CaptureConnectivity.shared.publishTodayPlan() }
        .tint(FC.brass)
        .keyboardDone()          // one Done bar, for every field in every tab
        .onOpenURL { url in
            // Sent by the Top 3 widget.
            if url.scheme == "focari-dev", url.host() == "today" { tab = 0 }
        }
        .onChange(of: tab) { _, newValue in
            if newValue != 2 { summaryPath = NavigationPath() }   // leaving Summary → reset to its home
        }
    }
}

#Preview { ContentView() }
