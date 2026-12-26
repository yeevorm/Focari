import SwiftUI

struct SessionsView: View {
    @EnvironmentObject var sessions: SessionStore
    @EnvironmentObject var today: TodayStore
    @Binding var path: NavigationPath

    // Both logs are collapsed by default — Summary opens as an at-a-glance page,
    // and the detailed history is one tap away rather than a long scroll.
    @State private var showTaskLog = false
    @State private var showFocusLog = false

    private enum Route: Hashable { case weekly, history }

    private var dateStr: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "MMM d, yyyy · EEEE"
        return f.string(from: Date()).uppercased()
    }

    private var reflectionBinding: Binding<String> {
        Binding(get: { sessions.reflection() }, set: { sessions.setReflection($0) })
    }

    // Group sessions by calendar day, newest day first
    private var grouped: [(day: Date, items: [FocusSession])] {
        let cal = Calendar.current
        let dict = Dictionary(grouping: sessions.sessions) { cal.startOfDay(for: $0.date) }
        return dict.sorted { $0.key > $1.key }.map { (day: $0.key, items: $0.value) }
    }

    // Completed Top-3 tasks, grouped by day, newest day first.
    private var groupedTasks: [(day: Date, items: [CompletedTask])] {
        let cal = Calendar.current
        let dict = Dictionary(grouping: sessions.completedTasks) { cal.startOfDay(for: $0.date) }
        return dict.sorted { $0.key > $1.key }.map { (day: $0.key, items: $0.value) }
    }

    var body: some View {
        NavigationStack(path: $path) {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Summary").font(.serif(34, .semibold)).foregroundColor(FC.ink)
                        Text(dateStr).font(.system(size: 12, weight: .semibold)).tracking(1).foregroundColor(FC.muted)
                    }
                    Spacer()
                    Menu {
                        Button { path.append(Route.history) } label: { Label("Review history", systemImage: "book") }
                        if !sessions.sessions.isEmpty {
                            Button("Clear session history", role: .destructive) { sessions.clearAll() }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 20)).foregroundColor(FC.brass)
                    }
                }

                summaryCard

                VStack(alignment: .leading, spacing: 10) {
                    fcSection("TODAY'S REVIEW")
                    FCCard {
                        TextField("What worked today? Any lesson?",
                                  text: reflectionBinding, axis: .vertical)
                            .font(.system(size: 15)).foregroundColor(FC.ink).lineLimit(2...6)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    fcSection("TOMORROW · FIRST TASK")
                    FCCard {
                        TextField("The first thing you'll do tomorrow…",
                                  text: $today.tomorrowFirstTask, axis: .vertical)
                            .font(.system(size: 15)).foregroundColor(FC.ink).lineLimit(1...3)
                    }
                    Text("Appears at the top of tomorrow's Top 3.")
                        .font(.system(size: 11)).foregroundColor(FC.muted)
                }

                NavigationLink(value: Route.weekly) {
                    HStack {
                        Image(systemName: "calendar")
                        Text("Weekly Review")
                        Spacer()
                        Image(systemName: "arrow.right")
                    }
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(FC.brass)
                    .padding(.vertical, 14).padding(.horizontal, 16)
                    .background(RoundedRectangle(cornerRadius: 12).stroke(FC.hair, lineWidth: 1))
                }.buttonStyle(.plain)

                // TASK LOG — completed Top 3 tasks. Collapsed by default.
                collapsibleSection("TASK LOG", count: sessions.completedTasks.count, isOpen: $showTaskLog) {
                    if sessions.completedTasks.isEmpty {
                        FCCard {
                            Text("No completed tasks yet. Tick off a Top 3 task on Today and it lands here.")
                                .font(.system(size: 13)).foregroundColor(FC.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                        }
                    } else {
                        ForEach(groupedTasks, id: \.day) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(dayLabel(group.day)).font(.system(size: 11, weight: .semibold))
                                    .tracking(1).foregroundColor(FC.muted)
                                FCCard {
                                    ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, t in
                                        taskRow(t)
                                        if idx < group.items.count - 1 { Divider() }
                                    }
                                }
                            }
                        }
                    }
                }

                // FOCUS LOG — finished/ended focus sessions. Collapsed by default.
                collapsibleSection("FOCUS LOG", count: sessions.sessions.count, isOpen: $showFocusLog) {
                    if sessions.sessions.isEmpty {
                        FCCard {
                            Text("No focus sessions yet. Start one from Today — each finished session lands here.")
                                .font(.system(size: 13)).foregroundColor(FC.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                        }
                    } else {
                        ForEach(grouped, id: \.day) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(dayLabel(group.day)).font(.system(size: 11, weight: .semibold))
                                    .tracking(1).foregroundColor(FC.muted)
                                if !Calendar.current.isDateInToday(group.day),
                                   !sessions.reflection(for: group.day).isEmpty {
                                    Text(sessions.reflection(for: group.day))
                                        .font(.system(size: 13)).italic().foregroundColor(FC.muted)
                                }
                                FCCard {
                                    ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, s in
                                        row(s)
                                        if idx < group.items.count - 1 { Divider() }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding()
            .padding(.bottom, 12)
        }
        .background(FC.bg.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .tapToDismissKeyboard()
        .navigationDestination(for: Route.self) { route in
            switch route {
            case .weekly: WeeklySummaryView()
            case .history: ReviewHistoryView()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            today.rolloverIfNeeded()
            today.applyWeeklySeedIfNeeded(
                currentWeek: SessionStore.weekKey(Date()),
                previousWeekPriority: sessions.nextWeek(for: Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()))
        }
        }
    }

    // MARK: - Today's discipline summary
    private var summaryCard: some View {
        let top3Done = today.top3.filter { $0.done && !$0.text.isEmpty }.count
        let routineDone = today.routines.filter { $0.done }.count
        let routineTotal = today.routines.count
        let focus = sessions.totals().minutes
        return FCCard {
            VStack(spacing: 14) {
                HStack {
                    stat("\(top3Done)/3", "Top 3 done")
                    Divider().frame(height: 40)
                    stat("\(routineDone)/\(routineTotal)", "Routine done")
                }
                Divider()
                HStack {
                    stat(focusStr(focus), "Focused today")
                    Divider().frame(height: 40)
                    stat(sessions.reviewStreak > 0 ? "🔥 \(sessions.reviewStreak)" : "0", "Review streak")
                }
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.serif(22, .semibold)).foregroundColor(FC.ink)
            Text(label).font(.system(size: 11)).foregroundColor(FC.muted)
        }
        .frame(maxWidth: .infinity)
    }

    // A collapsible log section: a tappable header with a count badge and a
    // chevron; the content appears only when expanded. Mirrors the DISPLAY
    // PREVIEW disclosure on the Today screen.
    @ViewBuilder
    private func collapsibleSection<C: View>(_ title: String, count: Int, isOpen: Binding<Bool>,
                                             @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.22)) { isOpen.wrappedValue.toggle() }
            } label: {
                HStack {
                    fcSection(title)
                    Text("\(count)").font(.system(size: 11, weight: .semibold))
                        .foregroundColor(FC.muted)
                    Spacer()
                    Image(systemName: isOpen.wrappedValue ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold)).foregroundColor(FC.muted)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain)

            if isOpen.wrappedValue {
                content().transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func taskRow(_ t: CompletedTask) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(FC.brass).font(.system(size: 18))
            Text(t.text).font(.system(size: 15)).foregroundColor(FC.ink).lineLimit(2)
            Spacer()
            Text(timeStr(t.date)).font(.system(size: 12)).foregroundColor(FC.muted)
        }
        .padding(.vertical, 9)
    }

    private func row(_ s: FocusSession) -> some View {
        HStack(spacing: 12) {
            Image(systemName: s.completed ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundColor(s.completed ? FC.brass : FC.muted).font(.system(size: 18))
            VStack(alignment: .leading, spacing: 2) {
                Text(s.taskText).font(.system(size: 15)).foregroundColor(FC.ink).lineLimit(1)
                Text((s.elapsedSeconds.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) } ?? "\(s.minutes)m") + (s.completed ? " · completed" : " · ended early"))
                    .font(.system(size: 12)).foregroundColor(FC.muted)
            }
            Spacer()
            Text(timeStr(s.date)).font(.system(size: 12)).foregroundColor(FC.muted)
        }
        .padding(.vertical, 9)
    }

    // MARK: - Formatting
    private func focusStr(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
    private func timeStr(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "h:mm a"
        return f.string(from: d)
    }
    private func dayLabel(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "TODAY" }
        if cal.isDateInYesterday(d) { return "YESTERDAY" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEE, MMM d"
        return f.string(from: d).uppercased()
    }
}
