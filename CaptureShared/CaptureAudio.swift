import AVFoundation
import Foundation
import Observation

@MainActor @Observable
final class CaptureAudio: NSObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    static let shared = CaptureAudio()
    private(set) var isRecording = false
    private(set) var isStarting = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var level: Float = 0
    private(set) var playingID: UUID?
    var errorMessage: String?
    /// Neutral status, e.g. an accidental tap that produced a too-short recording.
    private(set) var notice: String?
    var savedCount = 0
    /// Recordings shorter than this are treated as accidental and discarded instead of synced.
    static let minimumDuration: TimeInterval = 1
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var clip: VoiceClip?
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var interruptionTask: Task<Void, Never>?

    override init() {
        super.init()
        interruptionTask = Task { [weak self] in
            for await notification in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      type == AVAudioSession.InterruptionType.began.rawValue else { continue }
                self?.stopRecording()
                self?.stopPlayback()
            }
        }
    }

    func start(focus: CaptureFocusContext?) async {
        guard !isRecording, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        errorMessage = nil
        notice = nil
        guard await AVAudioApplication.requestRecordPermission() else {
            errorMessage = "Allow microphone access in Settings to record a thought."
            return
        }
        stopPlayback()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default)
            try session.setActive(true)
            #if os(watchOS)
            let source = "Apple Watch"
            #else
            let source = "iPhone"
            #endif
            let entry = VoiceClip(id: UUID(), createdAt: Date(), duration: 0,
                                  source: source, focus: focus, isComplete: false)
            try CaptureFiles.save(entry)
            let recorder = try AVAudioRecorder(url: CaptureFiles.audioURL(entry.id), settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ])
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
            clip = entry
            elapsed = 0
            isRecording = true
            meterTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled, let self, let recorder = self.recorder else { return }
                    self.elapsed = recorder.currentTime
                    recorder.updateMeters()
                    self.level = max(0, min(1, (recorder.averagePower(forChannel: 0) + 50) / 50))
                }
            }
        } catch {
            errorMessage = "Couldn't start recording: \(error.localizedDescription)"
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func stopRecording() {
        guard isRecording, let recorder else { return }
        elapsed = max(elapsed, recorder.currentTime)
        recorder.stop()
        finishRecording()
    }

    private func finishRecording() {
        guard var entry = clip else { return }
        meterTask?.cancel()
        isRecording = false
        recorder = nil
        clip = nil
        level = 0
        entry.duration = (try? AVAudioPlayer(contentsOf: CaptureFiles.audioURL(entry.id)).duration) ?? elapsed
        entry.isComplete = true
        if entry.duration > 0, entry.duration < Self.minimumDuration {
            // Never added to the library, so there is nothing to sync or tombstone.
            CaptureFiles.discard(entry.id)
            notice = "Too short — not saved."
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        do {
            guard entry.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
            try VoiceLibrary.shared.save(entry)
            savedCount += 1
            CaptureConnectivity.shared.recordingSaved()
        } catch {
            // Keep both journal and audio, so the next launch can retry recovery.
            errorMessage = "Couldn't finish saving. The recording is kept on this device: \(error.localizedDescription)"
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func play(_ id: UUID) {
        guard !isRecording, !isStarting else { return }
        if playingID == id { stopPlayback(); return }
        stopPlayback()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(contentsOf: CaptureFiles.audioURL(id))
            player.delegate = self
            guard player.play() else { throw CocoaError(.fileReadCorruptFile) }
            self.player = player
            playingID = id
        } catch { errorMessage = "Couldn't play recording: \(error.localizedDescription)" }
    }

    func stopPlayback() {
        player?.stop()
        player = nil
        playingID = nil
        if !isRecording { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let url = recorder.url
        Task { @MainActor [weak self] in
            guard self?.recorder?.url == url else { return }
            self?.finishRecording()
            if !flag { self?.errorMessage = "Recording was interrupted. Any recoverable audio has been saved." }
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        let url = recorder.url
        let message = error?.localizedDescription ?? "Recording was interrupted."
        Task { @MainActor [weak self] in
            guard self?.recorder?.url == url else { return }
            self?.stopRecording()
            self?.errorMessage = message
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.stopPlayback() }
    }
}
