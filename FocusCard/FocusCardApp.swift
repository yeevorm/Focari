//
//  FocusCardApp.swift
//  FocusCard
//

import SwiftUI

@main
struct FocusCardApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() { CaptureConnectivity.shared.activate() }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        CaptureConnectivity.shared.retryTransfers()
                        CaptureTranscriber.shared.recoverInterrupted()
                    } else if phase == .background {
                        CaptureAudio.shared.stopRecording()
                        CaptureAudio.shared.stopPlayback()
                    }
                }
        }
    }
}
