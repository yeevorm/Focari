import Foundation
import Observation
import UserNotifications

@MainActor @Observable
final class WatchFocusAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = WatchFocusAlerts()
    private(set) var needsPermission = false
    private(set) var message: String?
    @ObservationIgnored private var scheduling: Task<Void, Never>?
    @ObservationIgnored private var previous: CaptureFocusContext?
    // Shared with the iPhone app: same ID and content, so both devices describe the same alert.
    private static let identifier = "focus.complete"
    private static let legacyIdentifier = "watch.focus.complete"

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func requestPermission() async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            needsPermission = !granted
            message = granted ? nil : "Allow notifications in Settings to receive end-of-session alerts."
        } catch { message = error.localizedDescription }
        synchronize(CaptureConnectivity.shared.focus)
    }

    func synchronize(_ focus: CaptureFocusContext?) {
        scheduling?.cancel()
        let old = previous
        previous = focus
        let center = UNUserNotificationCenter.current()
        // Finishing on iPhone at the deadline must not race with the Watch's local alert.
        if focus == nil, old?.isComplete == true { return }
        // A session started on iPhone alerts on iPhone only.
        if focus == nil || focus?.isPaused == true || focus?.alertsOnThisDevice == false {
            center.removePendingNotificationRequests(withIdentifiers: [Self.identifier, Self.legacyIdentifier])
        }
        scheduling = Task { [weak self] in
            let settings = await center.notificationSettings()
            guard !Task.isCancelled, let self else { return }
            self.needsPermission = settings.authorizationStatus != .authorized && settings.authorizationStatus != .provisional
            guard !self.needsPermission, let focus, !focus.isPaused, focus.alertsOnThisDevice,
                  let deadline = focus.endDate else { return }
            let delay = deadline.timeIntervalSinceNow
            guard delay > 0 else { return }
            let content = UNMutableNotificationContent()
            content.title = "Focus complete"
            content.body = focus.task.isEmpty ? "Take a break." : "\(focus.task) — take a break."
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.userInfo = ["focusID": focus.id.uuidString]
            let request = UNNotificationRequest(identifier: Self.identifier, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false))
            do {
                try await center.add(request)
                if Task.isCancelled { return }
                self.message = nil
            } catch { self.message = "Couldn't schedule the reminder: \(error.localizedDescription)" }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Foreground apps otherwise suppress notification presentation.
        completionHandler([.banner, .sound])
    }
}
