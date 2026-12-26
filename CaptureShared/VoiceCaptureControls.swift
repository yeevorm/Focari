import SwiftUI

struct VoiceCaptureControls: View {
    @State private var audio = CaptureAudio.shared
    @State private var connection = CaptureConnectivity.shared

    var body: some View {
        VStack(spacing: 12) {
            if audio.isRecording {
                Label("Recording", systemImage: "record.circle.fill").foregroundStyle(.red)
                Text(Duration.seconds(audio.elapsed).formatted(.time(pattern: .minuteSecond)))
                    .font(.title.monospacedDigit())
                ProgressView(value: Double(audio.level)).tint(.mint)
                    .accessibilityLabel("Microphone level")
                Button {
                    audio.stopRecording()
                } label: {
                    Label("Stop & Save", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.red)
                #if os(watchOS)
                .handGestureShortcut(.primaryAction)
                #endif
            } else {
                Button {
                    Task { await audio.start(focus: connection.currentFocus) }
                } label: {
                    #if os(watchOS)
                    // Nearly full-screen target: the deliberate second step after opening from the complication.
                    VStack(spacing: 6) {
                        Image(systemName: "mic.fill").font(.largeTitle)
                        Text(audio.isStarting ? "Preparing…" : "Record a thought")
                    }
                    .frame(maxWidth: .infinity, minHeight: 110)
                    #else
                    Label(audio.isStarting ? "Preparing…" : "Record a thought", systemImage: "mic.fill")
                        .frame(maxWidth: .infinity)
                    #endif
                }
                .buttonStyle(.borderedProminent)
                #if os(watchOS)
                .handGestureShortcut(.primaryAction)
                #endif
                .disabled(audio.isStarting)
                #if os(watchOS)
                // Only one line fits below the tall button, so the latest result replaces the hint.
                if let notice = audio.notice {
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                } else if audio.savedCount > 0 {
                    Text("Saved on Watch").font(.caption).foregroundStyle(.mint)
                } else {
                    Text("Leaving the app stops and saves recording.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                #else
                Text("Leaving the app stops and saves recording.")
                    .font(.caption2).foregroundStyle(.secondary)
                if let notice = audio.notice {
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                } else if audio.savedCount > 0 {
                    Text("Saved to Inbox").font(.caption).foregroundStyle(.mint)
                }
                #endif
            }
            if let message = audio.errorMessage {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 8)
        .sensoryFeedback(.success, trigger: audio.savedCount)
    }
}

struct VoicePlaybackButton: View {
    let id: UUID
    let duration: TimeInterval
    @State private var audio = CaptureAudio.shared

    var body: some View {
        Button { audio.play(id) } label: {
            Label {
                Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
            } icon: {
                Image(systemName: audio.playingID == id ? "stop.fill" : "play.fill")
            }
        }
        .accessibilityLabel(audio.playingID == id ? "Stop playback" : "Play recording")
        .disabled(audio.isRecording || audio.isStarting)
    }
}
