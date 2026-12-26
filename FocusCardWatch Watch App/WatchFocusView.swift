import SwiftUI

struct WatchFocusView: View {
    @State private var connection = CaptureConnectivity.shared
    @State private var alerts = WatchFocusAlerts.shared
    @AppStorage("focus.watch.minutes") private var minutes = 30
    @State private var selectedTask: WatchFocusTask?
    @State private var choosingTask = false
    @State private var configuring = false
    @State private var showCustomDuration = false
    @State private var confirmEnd = false
    @State private var taskCompleted = false
    @State private var starting = false
    @State private var scrollPosition = ScrollPosition(edge: .top)

    private enum Page: Equatable {
        case home, tasks, duration, session(UUID)
    }

    private var page: Page {
        if let focus = connection.focus { return .session(focus.id) }
        if configuring { return .duration }
        return choosingTask ? .tasks : .home
    }

    private var todayTasks: [WatchFocusTask] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard connection.todayPlan?.day == formatter.string(from: Date()) else { return [] }
        return connection.todayPlan?.tasks ?? []
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let focus = connection.focus {
                    WatchFocusTimer(focus: focus)
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        let completed = !focus.isPaused && focus.secondsLeft(at: timeline.date) == 0
                        VStack(spacing: 12) {
                            if completed {
                                if focus.taskChoiceID != nil {
                                    Toggle("Task completed", isOn: $taskCompleted)
                                        .font(.caption)
                                }
                                Button("Finish", systemImage: "checkmark") {
                                    connection.finishFocus(taskCompleted: taskCompleted)
                                }
                                .buttonStyle(.borderedProminent)
                                Text("Saved to iPhone when connected.")
                                    .font(.caption2).foregroundStyle(.secondary)
                            } else {
                                Button(focus.isPaused ? "Resume" : "Pause",
                                       systemImage: focus.isPaused ? "play.fill" : "pause.fill") {
                                    connection.toggleFocusPause()
                                }
                                .buttonStyle(.borderedProminent)
                                Button("End session", role: .destructive) { confirmEnd = true }
                            }
                        }
                        .onChange(of: completed) { _, isComplete in
                            if isComplete { scrollPosition.scrollTo(edge: .top) }
                        }
                    }
                    NavigationLink {
                        WatchFocusCaptureView()
                    } label: {
                        Label("Capture a thought", systemImage: "mic")
                    }
                } else if configuring {
                    Text(selectedTask?.text ?? "Free focus")
                        .font(.headline).multilineTextAlignment(.center)
                    Text("\(minutes) min").font(.title2).monospacedDigit()
                    ForEach([15, 30, 90, 180], id: \.self) { value in
                        Button {
                            minutes = value
                        } label: {
                            HStack {
                                Text(value == 180 ? "3 hours" : "\(value) min")
                                Spacer()
                                if minutes == value { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    Button("Custom duration") { showCustomDuration = true }
                    Button("Start Focus", systemImage: "play.fill") {
                        start(seconds: minutes * 60)
                    }
                    .buttonStyle(.borderedProminent).disabled(starting)
                    Button("Back") { configuring = false }.disabled(starting)
                    #if DEBUG
                    Button("Test · 10s") { start(seconds: 10) }.font(.caption2).disabled(starting)
                    #endif
                } else if choosingTask {
                    Button("Free focus", systemImage: "timer") {
                        selectedTask = nil
                        configuring = true
                    }
                    if todayTasks.isEmpty {
                        Text("Open iPhone to sync today's tasks, or start a free focus.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        WatchFocusTaskSection(title: "Top 3",
                            tasks: todayTasks.filter { $0.group == "Top 3" }, onSelect: select)
                        WatchFocusTaskSection(title: "Daily Routine",
                            tasks: todayTasks.filter { $0.group == "Daily Routine" }, onSelect: select)
                    }
                    Button("Back") { choosingTask = false }
                } else {
                    Button("Start Focus", systemImage: "play.fill") {
                        choosingTask = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                if alerts.needsPermission && (choosingTask || configuring || connection.focus != nil) {
                    Button("Enable end reminder", systemImage: "bell") {
                        Task { await alerts.requestPermission() }
                    }
                    Text("Allow notifications for a sound and wrist alert when focus ends.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if choosingTask || configuring || connection.focus != nil, let message = alerts.message {
                    Text(message).font(.caption2).foregroundStyle(.orange)
                }
            }.padding(.horizontal, 4)
        }
        .scrollPosition($scrollPosition)
        .onChange(of: page) { _, _ in
            // A different step must not inherit the previous step's Crown/scroll offset.
            scrollPosition.scrollTo(edge: .top)
        }
        .onAppear { scrollPosition.scrollTo(edge: .top) }
        .navigationTitle("Focus")
        .sheet(isPresented: $showCustomDuration, onDismiss: {
            scrollPosition.scrollTo(edge: .top)
        }) {
            VStack {
                Picker("Minutes", selection: $minutes) {
                    ForEach(1..<1441, id: \.self) { value in
                        Text("\(value) min").tag(value)
                    }
                }
                Button("Done") { showCustomDuration = false }
                    .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .confirmationDialog("End this focus session?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End session", role: .destructive) { connection.finishFocus(taskCompleted: false) }
            Button("Keep focusing", role: .cancel) { }
        }
        .onChange(of: connection.focus?.id) { _, _ in
            taskCompleted = false
            configuring = false
            choosingTask = false
        }
        .task {
            if !(1...1440).contains(minutes) { minutes = 30 }
            alerts.synchronize(connection.focus)
            connection.retryTransfers()
        }
    }

    private func select(_ task: WatchFocusTask) {
        selectedTask = task
        configuring = true
    }

    private func start(seconds: Int) {
        starting = true
        Task {
            await alerts.requestPermission()
            connection.startFocus(task: selectedTask?.text ?? "Free focus",
                                  seconds: seconds, taskChoiceID: selectedTask?.id)
            starting = false
        }
    }
}

private struct WatchFocusCaptureView: View {
    @State private var audio = CaptureAudio.shared
    @State private var scrollPosition = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView { VoiceCaptureControls() }
            .scrollPosition($scrollPosition)
            .onChange(of: audio.isRecording || audio.isStarting) { _, _ in
                scrollPosition.scrollTo(edge: .top)
            }
            .navigationTitle("Capture")
    }
}

private struct WatchFocusTaskSection: View {
    let title: String
    let tasks: [WatchFocusTask]
    let onSelect: (WatchFocusTask) -> Void

    var body: some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                ForEach(tasks) { task in
                    Button { onSelect(task) } label: {
                        Text(task.text).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

private struct WatchFocusTimer: View {
    let focus: CaptureFocusContext

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let remaining = focus.secondsLeft(at: timeline.date)
            VStack(spacing: 8) {
                Text(focus.task).font(.headline).multilineTextAlignment(.center)
                Text(Duration.seconds(remaining).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(.largeTitle, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.7).lineLimit(1).foregroundStyle(.mint)
                if remaining == 0 && !focus.isPaused {
                    Label("Focus complete", systemImage: "checkmark.circle.fill").foregroundStyle(.mint)
                    let elapsed = FocusCompletion(focus: focus, endedAt: timeline.date, taskCompleted: false).elapsedSeconds
                    Text("Focused \(Duration.seconds(elapsed).formatted(.time(pattern: .minuteSecond)))")
                        .font(.caption)
                    Text("Take a break.").font(.caption)
                } else if focus.isPaused {
                    Text("Paused").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

#Preview { NavigationStack { WatchFocusView() } }
