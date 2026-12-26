import SwiftUI
import WatchConnectivity

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("capture.autoTranscribe") private var automatic = true
    @StateObject private var alerts = FocusAlerts.shared
    @State private var transcriber = CaptureTranscriber.shared
    @State private var connection = CaptureConnectivity.shared

    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["CFBundleShortVersionString"] as? String ?? "—"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Voice capture") {
                    CaptureLanguagePicker()
                    Toggle("Automatically transcribe new recordings", isOn: $automatic)
                    Text("You can choose a different spoken language on each recording. Original audio is kept.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Focus") {
                    Toggle("Notify on iPhone when focus ends", isOn: $alerts.phone)
                    Text("Apple Watch manages its own focus completion alert. iPhone alerts also require notification permission in iOS Settings.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Apple Watch") {
                    TimelineView(.periodic(from: .now, by: 5)) { _ in
                        LabeledContent("Connection", value: watchStatus)
                    }
                    Text("Recordings transfer automatically when available. A background connection does not mean your recordings are lost.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let message = connection.errorMessage {
                        Text(message).font(.caption)
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: version)
                    NavigationLink("Privacy & data") {
                        AppInformationView(topic: .privacy)
                    }
                    NavigationLink("Help & support") {
                        AppInformationView(topic: .support)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(FC.paper)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(FC.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .buttonStyle(FCSolidActionStyle())
                }
            }
        }
        .tint(FC.ink)
        .preferredColorScheme(.light)
        .presentationBackground(FC.paper)
        .task { connection.activate() }
        .onChange(of: automatic) { _, enabled in
            if enabled { Task { await transcriber.prepare() } }
        }
        .onChange(of: alerts.phone) { _, enabled in
            if enabled, let focus = connection.currentFocus, !focus.isPaused, focus.alertsOnThisDevice {
                alerts.schedule(in: focus.secondsLeft(), task: focus.task)
            } else {
                alerts.cancel()
            }
        }
    }

    private var watchStatus: String {
        guard WCSession.isSupported() else { return "Unavailable" }
        let session = WCSession.default
        guard session.activationState == .activated else { return "Connecting…" }
        guard session.isPaired else { return "No paired Watch" }
        guard session.isWatchAppInstalled else { return "Watch app not installed" }
        return session.isReachable ? "Available now" : "Background connection"
    }
}
