//
//  FocusCardWatchApp.swift
//  FocusCardWatch Watch App
//
//

import SwiftUI
import WatchKit
import WatchConnectivity

@main
struct FocusCardWatch_Watch_AppApp: App {
    @WKApplicationDelegateAdaptor(CaptureWatchDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _ = WatchFocusAlerts.shared
        CaptureConnectivity.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { CaptureConnectivity.shared.retryTransfers() }
                    if phase == .background {
                        CaptureAudio.shared.stopRecording()
                        CaptureAudio.shared.stopPlayback()
                    }
                }
        }
    }
}

final class CaptureWatchDelegate: NSObject, WKApplicationDelegate {
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let connectivityTask = task as? WKWatchConnectivityRefreshBackgroundTask {
                CaptureConnectivity.shared.activate()
                Task { @MainActor in
                    // Allow file transfer acknowledgements to finish before releasing background time.
                    for _ in 0..<100 {
                        if WCSession.default.activationState == .activated && !WCSession.default.hasContentPending { break }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    connectivityTask.setTaskCompletedWithSnapshot(false)
                }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}
