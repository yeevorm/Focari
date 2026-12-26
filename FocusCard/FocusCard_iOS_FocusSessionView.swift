import SwiftUI
import Combine
import AudioToolbox
import UserNotifications

enum FocusDurations {
    static let options = [15, 30, 90, 180]
    static let `default` = 30

    /// Chip label: 15m / 30m / 90m / 3h
    static func chip(_ m: Int) -> String {
        m >= 60 && m % 60 == 0 ? "\(m / 60)h" : "\(m)m"
    }
}

final class FocusAlerts: ObservableObject {
    static let shared = FocusAlerts()

    @Published var phone   = true { didSet { d.set(phone, forKey: kP); if phone { requestAuth() } } }

    private let d = UserDefaults.standard
    private let kP = "alert.phone"
    // Shared with the Watch app: same ID and content, so both devices describe the same alert.
    private static let noteID = "focus.complete"
    private static let legacyNoteID = "focus.block.complete"

    private init() {
        phone   = d.object(forKey: kP) as? Bool ?? true
    }

    private func requestAuth() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Ring the phone right now (only works while the app is in the foreground).
    func fireNow() {
        guard phone else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        AudioServicesPlaySystemSound(1013)      // a short, unglamorous chime
    }

    /// Arm the backstop: a notification that fires even if iOS suspends the app.
    func schedule(in seconds: Int, task: String) {
        cancel()
        guard phone, seconds > 0 else { return }
        let c = UNMutableNotificationContent()
        c.title = "Focus complete"
        c.body  = task.isEmpty ? "Take a break." : "\(task) — take a break."
        c.sound = .default
        // Break through the iOS Focus mode people often turn on while using Focari.
        c.interruptionLevel = .timeSensitive
        let t = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds), repeats: false)
        UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: Self.noteID, content: c, trigger: t))
    }

    func cancel() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [Self.noteID, Self.legacyNoteID])
    }
}

final class FocusSessionStore: ObservableObject {
    static let shared = FocusSessionStore()
    @Published private(set) var isActive = false
    @Published private(set) var task = ""
    @Published private(set) var minutes = FocusDurations.default
    @Published private(set) var rule = "One task. No switching."

    private let d = UserDefaults.standard
    private let kOn = "focus.active", kTask = "focus.task", kMin = "focus.min", kRule = "focus.rule"

    init() {
        isActive = d.bool(forKey: kOn)
        task     = d.string(forKey: kTask) ?? ""
        minutes  = d.object(forKey: kMin) as? Int ?? FocusDurations.default
        rule     = d.string(forKey: kRule) ?? "One task. No switching."
    }

    func start(task: String, minutes: Int, rule: String) {
        self.task = task.trimmingCharacters(in: .whitespaces)
        self.minutes = minutes
        self.rule = rule
        self.isActive = true
        d.set(self.task, forKey: kTask); d.set(minutes, forKey: kMin)
        d.set(rule, forKey: kRule);      d.set(true, forKey: kOn)
    }

    func end() {
        isActive = false
        d.set(false, forKey: kOn)
        CaptureConnectivity.shared.setFocus(nil)
    }

    func updateCountdown(remaining: Int, running: Bool, newSession: Bool = false, taskChoiceID: String? = nil) {
        let previous = CaptureConnectivity.shared.focus
        CaptureConnectivity.shared.setFocus(CaptureFocusContext(
            id: newSession ? UUID() : (previous?.id ?? UUID()), task: task,
            endDate: running ? Date().addingTimeInterval(TimeInterval(remaining)) : nil,
            remaining: remaining, isPaused: !running, plannedMinutes: minutes,
            taskChoiceID: newSession ? taskChoiceID : previous?.taskChoiceID,
            plannedSeconds: newSession ? remaining : previous?.plannedSeconds,
            startedOn: newSession ? FocusDevice.current : previous?.startedOn))
    }

    func adopt(_ focus: CaptureFocusContext?) {
        isActive = focus != nil
        d.set(isActive, forKey: kOn)
        guard let focus else { FocusAlerts.shared.cancel(); return }
        task = focus.task
        minutes = focus.plannedMinutes ?? max(1, focus.remaining / 60)
        d.set(task, forKey: kTask)
        d.set(minutes, forKey: kMin)
        // A session started on Watch alerts on Watch only.
        if focus.isPaused || !focus.alertsOnThisDevice { FocusAlerts.shared.cancel() }
        else if focus.secondsLeft() > 0 { FocusAlerts.shared.schedule(in: focus.secondsLeft(), task: task) }
    }

}

struct FocusTaskOption: Identifiable {
    let id: String
    let text: String
    let done: Bool
    let group: String
}

struct FocusSessionView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var session: FocusSessionStore
    @StateObject private var alerts = FocusAlerts.shared
    var tasks: [FocusTaskOption] = []
    @AppStorage(FocusPreferences.taskKey) private var customTask = ""
    @AppStorage(FocusPreferences.minutesKey) private var rememberedMinutes = FocusDurations.default
    @State private var showCustomDuration = false
    @State private var customMinutes = ""
    private var initialMinutes: Int {
        (1...1440).contains(rememberedMinutes) ? rememberedMinutes : FocusDurations.default
    }
    // (selected task id, task text, planned minutes, completed?)
    var onStart: (Int) -> Void = { _ in }   // the block the user actually picked
    var onFinish: (String?, String, Int, Bool) -> Void = { _, _, _, _ in }

    @State private var selectedID: String?
    @State private var selectionConfirmed = false
    @State private var totalMinutes = FocusDurations.default
    @State private var remaining = FocusDurations.default * 60
    @State private var running = false
    @State private var started = false
    @State private var showCapture = false
    @State private var connection = CaptureConnectivity.shared
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var timeStr: String { String(format: "%02d:%02d", remaining / 60, remaining % 60) }
    private var headerText: String {
        if started, let focus = connection.focus { return focus.task }
        if let id = selectedID, let t = tasks.first(where: { $0.id == id }) { return t.text }
        return customTask.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ZStack {
            FC.paper.ignoresSafeArea()
            if !started && !selectionConfirmed {
                FocusTaskSelectionView(tasks: tasks, selectedID: selectedID, customTask: $customTask) { choice in
                    selectedID = choice.id
                    selectionConfirmed = true
                } onCustom: {
                    selectedID = nil
                    selectionConfirmed = true
                } onClose: {
                    dismiss()
                }
            } else {
                VStack(spacing: 22) {
                    HStack {
                        if !started {
                            Button {
                                selectionConfirmed = false
                            } label: {
                                Label("Back", systemImage: "chevron.left")
                                    .foregroundStyle(FC.muted)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        Button {
                            if started { connection.finishFocus(taskCompleted: false) }
                            dismiss()
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).foregroundColor(FC.muted)
                        }
                    }

                    Text("FOCUS").font(.system(size: 13, weight: .semibold)).tracking(3).foregroundColor(FC.brass)
                        .padding(.top, 10)
                    Text(headerText.isEmpty ? "Deep work" : headerText)
                        .font(.serif(24)).foregroundColor(FC.ink)
                        .multilineTextAlignment(.center).padding(.horizontal)

                    Spacer(minLength: 16)

                    Text(timeStr).font(.system(size: 56, weight: .heavy, design: .monospaced)).foregroundColor(FC.ink)

                    if !started {
                        HStack(spacing: 12) {
                            ForEach(FocusDurations.options, id: \.self) { m in
                                Button { totalMinutes = m; remaining = m * 60 } label: {
                                    Text(FocusDurations.chip(m)).font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(totalMinutes == m ? FC.paper : FC.ink)
                                        .padding(.horizontal, 18).padding(.vertical, 10)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(totalMinutes == m ? FC.ink : .clear)
                                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(FC.hair, lineWidth: 1)))
                                }.buttonStyle(.plain)
                            }
                        }
                        Button {
                            customMinutes = String(max(1, totalMinutes))
                            showCustomDuration = true
                        } label: {
                            Label(FocusDurations.options.contains(totalMinutes) || totalMinutes == 0
                                  ? "Custom duration" : "Custom · \(totalMinutes) min",
                                  systemImage: "clock")
                        }
                        .font(.callout).foregroundStyle(FC.brass)
                        #if DEBUG
                        // DEBUG: 10-second run to test the finish screen
                        Button { totalMinutes = 0; remaining = 10 } label: {
                            Text("DEBUG · 10s").font(.system(size: 11, weight: .semibold)).tracking(1)
                                .foregroundColor(FC.muted)
                                .padding(.horizontal, 14).padding(.vertical, 6)
                                .background(Capsule().stroke(FC.hair, lineWidth: 1))
                        }.buttonStyle(.plain)

                        #endif

                        // Phone alerts at the end of the block.
                        VStack(spacing: 8) {
                            Text("WHEN THE BLOCK ENDS")
                                .font(.system(size: 10, weight: .semibold)).tracking(1.6)
                                .foregroundColor(FC.muted)
                            HStack(spacing: 10) {
                                alertChip("Phone", "iphone.radiowaves.left.and.right", on: alerts.phone) {
                                    alerts.phone.toggle()
                                }
                            }
                            Text(alertHint)
                                .font(.system(size: 10)).foregroundColor(FC.muted.opacity(0.8))
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 4)
                    }

                    Spacer()

                    if remaining == 0 {
                        Text("Done ✓").font(.system(size: 18, weight: .semibold)).foregroundColor(FC.brass)
                        Button {
                            finishSession(completed: true)
                        } label: { primary("Finish") }.buttonStyle(.plain)
                    } else {
                        Button {
                            if !started {
                                started = true
                                running = true
                                beginSession()
                            } else {
                                setRunning(!running)
                            }
                        } label: {
                            primary(running ? "Pause" : (started ? "Resume" : "Start Focus"))
                        }.buttonStyle(.plain)
                        if started {
                            Button("Capture a thought", systemImage: "mic.fill") { showCapture = true }
                                .foregroundStyle(FC.brass)
                            Button {
                                finishSession(completed: false)
                            } label: {
                                Text("End session").font(.system(size: 14)).foregroundColor(FC.muted)
                            }.buttonStyle(.plain).padding(.top, 2)
                        }
                    }

                    Spacer().frame(height: 8)
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 8)
            }
        }
        .onAppear {
            // Adopt the block the card was set to — one source of truth.
            totalMinutes = initialMinutes
            remaining = initialMinutes * 60
            adoptCountdown(connection.focus)
        }
        .onChange(of: connection.focus) { _, value in adoptCountdown(value) }
        .onReceive(ticker) { _ in
            guard running, remaining > 0 else { return }
            remaining = CaptureConnectivity.shared.focus?.secondsLeft() ?? max(0, remaining - 1)
            if remaining == 0 {
                running = false
                endOfBlock()
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .sheet(isPresented: $showCustomDuration) {
            NavigationStack {
                Form {
                    Section("Duration in minutes") {
                        TextField("Minutes", text: $customMinutes)
                            .keyboardType(.numberPad)
                            .accessibilityLabel("Custom minutes")
                        Text("Choose 1–1440 minutes.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .scrollContentBackground(.hidden)
                .background(FC.paper)
                .foregroundStyle(FC.ink)
                .navigationTitle("Custom duration")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(FC.paper, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .keyboardDone()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showCustomDuration = false }
                            .buttonStyle(FCSolidActionStyle(prominent: false))
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply") {
                            guard let minutes = Int(customMinutes), (1...1440).contains(minutes) else { return }
                            totalMinutes = minutes
                            remaining = minutes * 60
                            showCustomDuration = false
                        }
                        .buttonStyle(FCSolidActionStyle())
                        .disabled(Int(customMinutes).map { !(1...1440).contains($0) } ?? true)
                    }
                }
            }
            .presentationDetents([.medium])
            .presentationBackground(FC.paper)
            .preferredColorScheme(.light)
        }
        .sheet(isPresented: $showCapture) {
            NavigationStack {
                VoiceCaptureControls().padding()
                    .navigationTitle("Capture")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { CaptureAudio.shared.stopRecording(); showCapture = false }
                        }
                    }
            }
            .presentationDetents([.medium])
            .interactiveDismissDisabled(CaptureAudio.shared.isRecording)
        }
    }

    // Notify the user when the block ends.
    private func endOfBlock() {
        alerts.cancel()             // the in-app path got here first; kill the backstop
        alerts.fireNow()            // buzz + chime (foreground only)
    }

    private func adoptCountdown(_ focus: CaptureFocusContext?) {
        guard let focus else {
            if started {
                started = false
                running = false
                totalMinutes = initialMinutes
                remaining = initialMinutes * 60
            }
            return
        }
        started = true
        selectionConfirmed = true
        totalMinutes = focus.plannedMinutes ?? max(1, focus.remaining / 60)
        remaining = focus.secondsLeft()
        running = !focus.isPaused && remaining > 0
        // A Watch-created session has no Today selection; never match by display text.
        selectedID = focus.taskChoiceID
    }

    private func finishSession(completed: Bool) {
        let id = selectedID
        let text = headerText
        let minutes = totalMinutes
        connection.finishFocus(taskCompleted: completed)
        onFinish(id, text, minutes, completed)
        dismiss()
    }

    // Start the session and schedule its completion notification.
    private func beginSession() {
        let t = headerText.trimmingCharacters(in: .whitespaces)
        // Report the chosen block back to whoever opened us, so the card remembers
        // it right away — not only when the session is finished.
        onStart(totalMinutes)
        if (1...1440).contains(totalMinutes) { rememberedMinutes = totalMinutes }
        session.start(task: t.isEmpty ? "Deep work" : t, minutes: totalMinutes, rule: "")
        session.updateCountdown(remaining: remaining, running: true, newSession: true, taskChoiceID: selectedID)

        // Keep the foreground timer running while a block is active.
        UIApplication.shared.isIdleTimerDisabled = true
        alerts.schedule(in: remaining, task: session.task)

    }

    // Pausing must also pause the alarm, or it goes off while you're on a call.
    private func setRunning(_ on: Bool) {
        running = on
        session.updateCountdown(remaining: remaining, running: on)
        if on, CaptureConnectivity.shared.focus?.alertsOnThisDevice != false {
            alerts.schedule(in: remaining, task: session.task)
        } else {
            alerts.cancel()
        }
    }

    private var alertHint: String {
        alerts.phone ? "Your phone will notify you when the block ends."
                     : "Phone notifications are off."
    }

    private func alertChip(_ title: String, _ icon: String, on: Bool,
                           _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 12))
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(on ? FC.paper : FC.muted)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9)
                .fill(on ? FC.ink : Color.clear)
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(FC.hair, lineWidth: 1)))
        }.buttonStyle(.plain)
    }

    private func primary(_ t: String) -> some View {
        Text(t).font(.system(size: 17, weight: .semibold)).foregroundColor(FC.paper)
            .frame(maxWidth: .infinity).padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(FC.ink))
    }
}

private struct FocusTaskSelectionView: View {
    let tasks: [FocusTaskOption]
    let selectedID: String?
    @Binding var customTask: String
    let onSelect: (FocusTaskOption) -> Void
    let onCustom: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Start Focus").font(.serif(28, .semibold)).foregroundStyle(FC.ink)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .frame(width: 44, height: 44)
                        .foregroundStyle(FC.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            Text("What will you focus on?")
                .font(.body).foregroundStyle(FC.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(["Top 3", "Daily Routine"], id: \.self) { group in
                        let choices = tasks.filter { $0.group == group }
                        if !choices.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(group).font(.headline).foregroundStyle(FC.muted)
                                ForEach(choices) { choice in
                                    Button { onSelect(choice) } label: {
                                        HStack(spacing: 12) {
                                            Text(choice.text)
                                                .font(.body)
                                                .foregroundStyle(choice.done ? FC.muted : FC.ink)
                                                .multilineTextAlignment(.leading)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            if choice.done {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(FC.brass)
                                            }
                                            Image(systemName: "chevron.right")
                                                .font(.caption).foregroundStyle(FC.muted)
                                        }
                                        .padding(16)
                                        .frame(minHeight: 56)
                                        .background(RoundedRectangle(cornerRadius: 12)
                                            .stroke(selectedID == choice.id ? FC.brass : FC.hair,
                                                    lineWidth: selectedID == choice.id ? 2 : 1))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityValue(choice.done ? "Completed" : "")
                                    .accessibilityHint("Set focus duration")
                                }
                            }
                        }
                    }
                }
                .padding(2)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Custom focus").font(.headline).foregroundStyle(FC.muted)
                    TextField("What deserves your attention?", text: $customTask, axis: .vertical)
                        .font(.body).foregroundStyle(FC.ink)
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: 12).stroke(FC.hair))
                    Button("Continue", systemImage: "arrow.right", action: onCustom)
                        .buttonStyle(.borderedProminent).tint(FC.ink)
                        .disabled(customTask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.top, 24)
                .padding(.bottom, 16)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
    }
}
