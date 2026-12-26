import SwiftUI

struct ContentView: View {
    private enum Page: Hashable { case focus, capture }

    @State private var page = Page.focus
    // Bumped on each complication tap so Capture returns to its record button.
    @State private var captureLaunch = 0

    var body: some View {
        TabView(selection: $page) {
            NavigationStack { WatchFocusView() }
                .tag(Page.focus)
            WatchCaptureView()
                .id(captureLaunch)
                .tag(Page.capture)
        }
        .tabViewStyle(.verticalPage)
        .tint(.mint)
        .onOpenURL { url in
            // Sent by the Quick Capture complication. Only opens the page; recording needs a separate tap.
            guard url.scheme == "focari-dev", url.host() == "capture" else { return }
            captureLaunch += 1
            page = .capture
        }
    }
}

private struct WatchCaptureView: View {
    @State private var library = VoiceLibrary.shared
    @State private var connection = CaptureConnectivity.shared
    @State private var audio = CaptureAudio.shared

    @State private var scrollPosition = ScrollPosition(edge: .top)

    private var pendingCount: Int { library.clips.filter { !$0.receivedByPhone }.count }
    private var syncedCount: Int { library.clips.filter(\.receivedByPhone).count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VoiceCaptureControls()
                    if !audio.isRecording && !audio.isStarting {
                        if pendingCount > 0 {
                            NavigationLink {
                                WatchRecordingList(synced: false)
                            } label: {
                                Label("Waiting to sync · \(pendingCount)", systemImage: "arrow.triangle.2.circlepath")
                            }
                        } else {
                            Text("Say it now. Organize it on iPhone later.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if syncedCount > 0 {
                            NavigationLink {
                                WatchRecordingList(synced: true)
                            } label: {
                                Label("Synced · \(syncedCount)", systemImage: "checkmark.iphone")
                            }
                            .font(.caption)
                        }
                    }
                    if let message = connection.errorMessage ?? library.errorMessage {
                        Text(message)
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 4)
            }
            .scrollPosition($scrollPosition)
            .onChange(of: audio.isRecording || audio.isStarting) { _, _ in
                scrollPosition.scrollTo(edge: .top)
            }
            .onAppear { scrollPosition.scrollTo(edge: .top) }
            .navigationTitle("Capture")
        }
        .tint(.mint)
    }
}

private struct WatchRecordingList: View {
    let synced: Bool
    @State private var library = VoiceLibrary.shared
    @State private var connection = CaptureConnectivity.shared
    @State private var audio = CaptureAudio.shared
    @State private var deleting: VoiceClip?
    @State private var showDelete = false
    @State private var showClear = false
    @State private var scrollPosition = ScrollPosition(edge: .top)

    private var recordings: [VoiceClip] { library.clips.filter { $0.receivedByPhone == synced } }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if recordings.isEmpty {
                    Text(synced ? "No synced copies on Watch." : "All recordings have synced.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    if synced {
                        Text("Saved on iPhone. You can remove these Watch copies.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Clear Watch copies", systemImage: "trash", role: .destructive) {
                            showClear = true
                        }
                    } else {
                        Button("Retry sync", systemImage: "arrow.triangle.2.circlepath") {
                            connection.retryTransfers()
                        }
                    }
                    ForEach(recordings) { clip in
                        WatchCaptureRow(clip: clip) { deleting = clip; showDelete = true }
                    }
                }
                if let message = connection.errorMessage ?? library.errorMessage {
                    Text(message).font(.caption).foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 4)
        }
        .scrollPosition($scrollPosition)
        .onChange(of: recordings.isEmpty) { _, isEmpty in
            if isEmpty { scrollPosition.scrollTo(edge: .top) }
        }
        .navigationTitle(synced ? "Synced" : "Waiting to sync")
        .onDisappear { audio.stopPlayback() }
        .confirmationDialog("Delete recording from Watch?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let deleting else { return }
                remove(deleting.id)
            }
        } message: {
            Text(deleting?.receivedByPhone == true
                 ? "The iPhone copy is kept."
                 : "This recording hasn't been saved on your iPhone yet.")
        }
        .confirmationDialog("Clear synced Watch copies?", isPresented: $showClear, titleVisibility: .visible) {
            Button("Clear Watch copies", role: .destructive) {
                // Only acknowledged recordings are eligible; pending transfers stay on Watch.
                let ids = library.clips.filter(\.receivedByPhone).map(\.id)
                for id in ids { remove(id) }
            }
        } message: {
            Text("Your iPhone recordings and transcripts are kept. Recordings waiting to sync stay on Watch.")
        }
    }

    private func remove(_ id: UUID) {
        if audio.playingID == id { audio.stopPlayback() }
        connection.cancelTransfer(id)
        do { try library.remove(id) }
        catch { library.errorMessage = error.localizedDescription }
    }
}

private struct WatchCaptureRow: View {
    let clip: VoiceClip
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(clip.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute()).font(.caption)
            VoicePlaybackButton(id: clip.id, duration: clip.duration)
            Label(clip.receivedByPhone ? "Synced to iPhone" : "Saved · waiting to sync",
                  systemImage: clip.receivedByPhone ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                .font(.caption2).foregroundStyle(clip.receivedByPhone ? Color.mint : Color.secondary)
            if let focus = clip.focus { Text(focus.task).font(.caption2).foregroundStyle(.secondary) }
            Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                .font(.caption2).buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }
}

#Preview { ContentView() }
