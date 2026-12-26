import Foundation
import Observation
import WatchConnectivity

@MainActor @Observable
final class CaptureConnectivity: NSObject, WCSessionDelegate {
    static let shared = CaptureConnectivity()
    private(set) var focus: CaptureFocusContext?
    var errorMessage: String?
    private(set) var todayPlan: WatchFocusPlan?
    private var pendingCompletions: [FocusCompletion] = []
    private var endedSessionIDs: Set<String> = []

    @ObservationIgnored private var activated = false
    @ObservationIgnored private var state = FocusSyncState(focus: nil, revision: 0, author: "")
    @ObservationIgnored private let author: String

    override init() {
        let defaults = UserDefaults.standard
        author = defaults.string(forKey: "focus.deviceID") ?? UUID().uuidString
        super.init()
        endedSessionIDs = Set(defaults.stringArray(forKey: "focus.endedSessionIDs") ?? [])
        if let data = defaults.data(forKey: "focus.todayPlan") {
            todayPlan = try? JSONDecoder().decode(WatchFocusPlan.self, from: data)
        }
        if let data = defaults.data(forKey: "focus.pendingCompletions") {
            pendingCompletions = (try? JSONDecoder().decode([FocusCompletion].self, from: data)) ?? []
        }
        defaults.set(author, forKey: "focus.deviceID")
        if let data = defaults.data(forKey: "focus.syncState"),
           let saved = try? JSONDecoder().decode(FocusSyncState.self, from: data) {
            state = saved.excludingEndedSessions(endedSessionIDs, author: author)
            focus = state.focus
        } else if let data = defaults.data(forKey: "capture.focusContext") {
            focus = try? JSONDecoder().decode(CaptureFocusContext.self, from: data)
            state.focus = focus
        }
    }

    var currentFocus: CaptureFocusContext? {
        guard let focus, focus.isPaused || focus.secondsLeft() > 0 else { return nil }
        return focus
    }

    func activate() {
        guard WCSession.isSupported(), !activated else { return }
        activated = true
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func setFocus(_ value: CaptureFocusContext?) {
        state = FocusSyncState(focus: value, revision: state.revision + 1, author: author)
        applyFocus(value)
        sendFocus()
    }

    private func applyFocus(_ value: CaptureFocusContext?) {
        focus = value
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: "capture.focusContext")
        UserDefaults.standard.set(try? JSONEncoder().encode(state), forKey: "focus.syncState")
        #if os(iOS)
        FocusSessionStore.shared.adopt(value)
        #elseif os(watchOS)
        WatchFocusAlerts.shared.synchronize(value)
        #endif
    }

    func startFocus(task: String, seconds: Int, taskChoiceID: String? = nil) {
        guard focus == nil else { return }
        let title = task.trimmingCharacters(in: .whitespacesAndNewlines)
        setFocus(CaptureFocusContext(id: UUID(), task: title.isEmpty ? "Deep work" : title,
            endDate: Date().addingTimeInterval(TimeInterval(seconds)), remaining: seconds,
            isPaused: false, plannedMinutes: max(1, seconds / 60),
            taskChoiceID: taskChoiceID, plannedSeconds: seconds, startedOn: FocusDevice.current))
    }

    func toggleFocusPause() {
        guard let focus, !focus.isComplete else { return }
        setFocus(focus.isPaused ? focus.resumed() : focus.paused())
    }

    func finishFocus(taskCompleted: Bool) {
        guard let focus else { return }
        let event = FocusCompletion(focus: focus, endedAt: Date(), taskCompleted: taskCompleted)
        rememberEndedSession(event.id)
        #if os(iOS)
        acceptCompletion(event)
        #else
        if !pendingCompletions.contains(where: { $0.id == event.id }) {
            pendingCompletions.append(event)
            persistCompletions()
        }
        #endif
        setFocus(nil)
        retryTransfers()
    }

    private func rememberEndedSession(_ id: UUID) {
        endedSessionIDs.insert(id.uuidString)
        UserDefaults.standard.set(Array(endedSessionIDs), forKey: "focus.endedSessionIDs")
    }

    private func persistCompletions() {
        UserDefaults.standard.set(try? JSONEncoder().encode(pendingCompletions), forKey: "focus.pendingCompletions")
    }

    #if os(iOS)
    func publishTodayPlan() {
        let plan = TodayStore.shared.watchPlan()
        guard plan != todayPlan else { return }
        todayPlan = plan
        UserDefaults.standard.set(try? JSONEncoder().encode(plan), forKey: "focus.todayPlan")
        sendFocus()
    }

    private func acceptCompletion(_ event: FocusCompletion) {
        rememberEndedSession(event.id)
        let defaults = UserDefaults.standard
        var received = Set(defaults.stringArray(forKey: "focus.receivedCompletions") ?? [])
        guard !received.contains(event.id.uuidString) else { return }
        SessionStore.shared.record(event)
        TodayStore.shared.completeFocusTask(event)
        received.insert(event.id.uuidString)
        defaults.set(Array(received), forKey: "focus.receivedCompletions")
        publishTodayPlan()
    }
    #endif

    private func receivePlan(_ payload: [String: Any]) {
        #if os(watchOS)
        if let data = payload["todayPlan"] as? Data,
           let plan = try? JSONDecoder().decode(WatchFocusPlan.self, from: data) {
            todayPlan = plan
            UserDefaults.standard.set(data, forKey: "focus.todayPlan")
        }
        #endif
    }

    private func receiveFocus(_ data: Data) {
        guard let incoming = try? JSONDecoder().decode(FocusSyncState.self, from: data),
              incoming.isNewer(than: state) else { return }
        state = incoming.excludingEndedSessions(endedSessionIDs, author: author)
        applyFocus(state.focus)
        if state != incoming { sendFocus() }
    }

    private func sendFocus() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        do {
            let data = try JSONEncoder().encode(focus)
            var payload: [String: Any] = ["focus": data, "focusState": try JSONEncoder().encode(state)]
            #if os(iOS)
            if let todayPlan { payload["todayPlan"] = try JSONEncoder().encode(todayPlan) }
            #endif
            try WCSession.default.updateApplicationContext(payload)
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: { _ in
                    // Application context remains queued if the immediate message fails.
                })
            }
        } catch { errorMessage = "Focus will sync when your Watch reconnects." }
    }

    func recordingSaved() {
        #if os(watchOS)
        retryTransfers()
        #else
        InboxStore.shared.importRecordings()
        #endif
    }

    func retryTransfers() {
        activate()
        #if os(watchOS)
        guard WCSession.default.activationState == .activated else { return }
        let queuedEvents = Set(WCSession.default.outstandingUserInfoTransfers.compactMap {
            $0.userInfo["completionID"] as? String
        })
        for event in pendingCompletions where !queuedEvents.contains(event.id.uuidString) {
            if let data = try? JSONEncoder().encode(event) {
                WCSession.default.transferUserInfo(["focusCompletion": data, "completionID": event.id.uuidString])
            }
        }
        sendFocus()
        WatchFocusAlerts.shared.synchronize(focus)
        let queued = Set(WCSession.default.outstandingFileTransfers.compactMap {
            $0.file.metadata?["id"] as? String
        })
        for clip in VoiceLibrary.shared.clips where !clip.receivedByPhone && !queued.contains(clip.id.uuidString) {
            do {
                let url = try CaptureFiles.audioURL(clip.id)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                WCSession.default.transferFile(url, metadata: ["id": clip.id.uuidString,
                                                                "clip": try JSONEncoder().encode(clip)])
            } catch { errorMessage = error.localizedDescription }
        }
        #else
        InboxStore.shared.importRecordings()
        publishTodayPlan()
        sendFocus()
        #endif
    }

    func cancelTransfer(_ id: UUID) {
        guard WCSession.isSupported() else { return }
        for transfer in WCSession.default.outstandingFileTransfers
            where transfer.file.metadata?["id"] as? String == id.uuidString {
            transfer.cancel()
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: (any Error)?) {
        Task { @MainActor [weak self] in
            if let error { self?.errorMessage = error.localizedDescription }
            if activationState == .activated {
                self?.receivePlan(session.receivedApplicationContext)
                if let data = session.receivedApplicationContext["focusState"] as? Data { self?.receiveFocus(data) }
                self?.retryTransfers()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        #if os(iOS)
        guard let metadata = file.metadata?["clip"] as? Data else { return }
        do {
            let id = try CaptureFiles.receive(file.fileURL, metadata: metadata)
            // Acknowledge durable local storage, not just a successful transport.
            session.transferUserInfo(["received": id.uuidString])
            Task { @MainActor in
                VoiceLibrary.shared.reload()
                InboxStore.shared.importRecordings()
            }
        } catch {
            Task { @MainActor [weak self] in self?.errorMessage = "Couldn't save Watch recording: \(error.localizedDescription)" }
        }
        #endif
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        if let data = userInfo["focusCompletion"] as? Data,
           let event = try? JSONDecoder().decode(FocusCompletion.self, from: data) {
            #if os(iOS)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.acceptCompletion(event)
                if self.focus?.id == event.id { self.setFocus(nil) }
                session.transferUserInfo(["focusCompletionReceived": event.id.uuidString])
            }
            #endif
            return
        }
        if let id = userInfo["focusCompletionReceived"] as? String {
            Task { @MainActor [weak self] in
                self?.pendingCompletions.removeAll { $0.id.uuidString == id }
                self?.persistCompletions()
            }
            return
        }
        guard let raw = userInfo["received"] as? String, let id = UUID(uuidString: raw) else { return }
        Task { @MainActor in VoiceLibrary.shared.acknowledge(id) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor [weak self] in self?.receivePlan(applicationContext) }
        if let data = applicationContext["focusState"] as? Data {
            Task { @MainActor [weak self] in self?.receiveFocus(data) }
            return
        }
        guard let data = applicationContext["focus"] as? Data else { return }
        let value = try? JSONDecoder().decode(CaptureFocusContext?.self, from: data)
        Task { @MainActor [weak self] in
            guard let self, self.state.revision == 0 else { return }
            self.state.focus = value
            self.applyFocus(value)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor [weak self] in self?.receivePlan(message) }
        guard let data = message["focusState"] as? Data else { return }
        Task { @MainActor [weak self] in self?.receiveFocus(data) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in
            if session.isReachable {
                self?.retryTransfers()
            } else {
                self?.sendFocus()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: (any Error)?) {
        if let error {
            Task { @MainActor [weak self] in
                self?.errorMessage = "Saved on Watch. Sync will retry when you reopen the app: \(error.localizedDescription)"
            }
        }
    }

    #if os(iOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) { }
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #endif
}
