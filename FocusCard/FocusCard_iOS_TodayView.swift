import SwiftUI
import UniformTypeIdentifiers

struct TodayView: View {
    @EnvironmentObject var sessions: SessionStore
    @EnvironmentObject var store: TodayStore
    @EnvironmentObject var shutdown: ShutdownStore

    @State private var showSettings = false
    @State private var showFocus = false
    @State private var showImport = false
    @State private var draggedTop3ID: TodoItem.ID?

    private var dateStr: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "MMM d, yyyy · EEEE"
        return f.string(from: Date()).uppercased()
    }
    private var focusTasks: [FocusTaskOption] {
        let top3 = store.top3.map {
            FocusTaskOption(id: "top3." + $0.id.uuidString, text: $0.text, done: $0.done, group: "Top 3")
        }
        let routines = store.routines.map {
            FocusTaskOption(id: "routine." + $0.id.uuidString, text: $0.text, done: $0.done, group: "Daily Routine")
        }
        return (top3 + routines).filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    // The day's commitment — and whether it's been met.
    private var committed: [TodoItem] { store.top3.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } }
    private var doneItems: [String] { committed.filter { $0.done }.map { $0.text } }
    private var allDone: Bool { !committed.isEmpty && committed.allSatisfy { $0.done } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Today").font(.serif(34, .semibold)).foregroundColor(FC.ink)
                        Text(dateStr).font(.system(size: 12, weight: .semibold)).tracking(1).foregroundColor(FC.muted)
                    }
                    Spacer()
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                            .font(.title3)
                            .foregroundStyle(FC.ink)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Settings")
                }

                section("NORTH STAR") {
                    NorthStarField(text: $store.northStar)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        fcSection("TOP 3")
                        Spacer()
                        if !shutdown.isDone {
                            Button { showImport = true } label: {
                                Label("Import", systemImage: "calendar.badge.plus")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(FC.brass)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Pick today's events or reminders into Top 3.")
                        }
                    }
                    FCCard {
                        ForEach(Array(store.top3.enumerated()), id: \.element.id) { i, item in
                            top3Row(i)
                                .opacity(draggedTop3ID == item.id ? 0.45 : 1)
                                .onDrag {
                                    draggedTop3ID = item.id
                                    return NSItemProvider(object: item.id.uuidString as NSString)
                                }
                                .onDrop(of: [UTType.text],
                                        delegate: Top3DropDelegate(item: item,
                                                                   top3: $store.top3,
                                                                   draggedID: $draggedTop3ID))
                            if i < store.top3.count - 1 { Divider() }
                        }
                    }
                }

                // ---- THE MOMENT OF COMPLETION ----
                // When the commitment is met, the shutdown prompt appears right here,
                // where the last box got ticked. Not buried in another tab.
                if shutdown.isDone {
                    dayClosedBanner
                } else if allDone {
                    // Close the day when the user chooses.
                    ShutdownCloseButton(enabled: true) {
                        shutdown.shutDown(completed: doneItems)
                    }
                }

                // Simple daily items reset their checkmarks each day.
                VStack(alignment: .leading, spacing: 10) {
                    fcSection("DAILY ROUTINE")
                    FCCard {
                        ForEach(store.routines.indices, id: \.self) { i in
                            let item = store.routines[i]
                            HStack(spacing: 12) {
                                checkButton(store.routines[i].done) { store.routines[i].done.toggle() }
                                TextField("Routine…", text: $store.routines[i].text)
                                    .font(.system(size: 15)).strikethrough(store.routines[i].done)
                                    .foregroundColor(store.routines[i].done ? FC.muted : FC.ink)
                                Button { store.routines.removeAll { $0.id == item.id } } label: {
                                    Image(systemName: "xmark").font(.system(size: 12)).foregroundColor(FC.hair)
                                }.buttonStyle(.plain)
                            }
                            .padding(.vertical, 7)
                            Divider()
                        }
                        if store.routines.count < 5 {
                            Button { store.routines.append(RoutineItem()) } label: {
                                Label("Add routine", systemImage: "plus").font(.system(size: 14)).foregroundColor(FC.brass)
                            }.buttonStyle(.plain).padding(.vertical, 8)
                        } else {
                            Text("Up to 5 routines").font(.system(size: 12)).foregroundColor(FC.muted).padding(.vertical, 8)
                        }
                    }
                }

                VStack(spacing: 10) {
                    Button { showFocus = true } label: {
                        Label("Start Focus", systemImage: "play.fill")
                            .font(.system(size: 16, weight: .semibold)).foregroundColor(FC.paper)
                            .frame(maxWidth: .infinity).padding(13)
                            .background(RoundedRectangle(cornerRadius: 12).fill(FC.ink))
                    }.buttonStyle(.plain)

                }
            }
            .padding()
            .padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .tapToDismissKeyboard()
        .keyboardDone()
        .background(FC.bg.ignoresSafeArea())
        .onChange(of: store.top3) { _, _ in syncCompletedLog() }
        .onAppear {
            store.rolloverIfNeeded()
            shutdown.rolloverIfNeeded()
            store.applyWeeklySeedIfNeeded(
                currentWeek: SessionStore.weekKey(Date()),
                previousWeekPriority: sessions.nextWeek(for: Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()))
            syncCompletedLog()
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showImport) { Top3ImportView() }
        .fullScreenCover(isPresented: $showFocus) {
            FocusSessionView(tasks: focusTasks)
        }
    }

    @ViewBuilder private func top3Row(_ i: Int) -> some View {
        if store.top3.indices.contains(i) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 12) {
                    checkButton(store.top3[i].done) { store.top3[i].done.toggle() }
                    TextField("Task \(i + 1)", text: $store.top3[i].text)
                        .font(.system(size: 15)).strikethrough(store.top3[i].done)
                        .foregroundColor(store.top3[i].done ? FC.muted : FC.ink)
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(FC.hair)
                        .frame(width: 24, height: 30)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
    }

    /// Keep the Summary "TASK LOG" in step with the Top 3 tick state. Idempotent
    /// on the store side, so calling it on every top3 change (a tick, a text edit,
    /// a focus-session completion) is safe — done tasks get logged, un-ticked ones
    /// get their entry removed.
    private func syncCompletedLog() {
        for item in store.top3 {
            let t = item.text.trimmingCharacters(in: .whitespaces)
            if item.done && !t.isEmpty {
                sessions.markCompleted(taskID: item.id.uuidString, text: t)
            } else {
                sessions.unmarkCompleted(taskID: item.id.uuidString)
            }
        }
    }

    private var dayClosedBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Enough for today.")
                .font(.serif(26, .semibold)).foregroundColor(FC.paper)
            TextField("The rest can wait.",
                      text: $shutdown.closingLine, axis: .vertical)
                .font(.system(size: 14)).italic()
                .foregroundColor(FC.paper.opacity(0.9))
                .tint(FC.brass)
                .lineLimit(1...3)
            Button("Reopen the day") { shutdown.reopen() }
                .font(.system(size: 12)).foregroundColor(FC.paper.opacity(0.7))
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14).fill(FC.ink))
    }

    private func checkButton(_ done: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundColor(done ? FC.brass : FC.muted).font(.system(size: 20))
        }.buttonStyle(.plain)
    }
    @ViewBuilder private func section<C: View>(_ t: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { fcSection(t); content() }
    }
}

// ---------------------------------------------------------------------------
// NorthStarField — not a text field. An epigraph.
//
// No box, no rounded rect, no form chrome: two hairlines holding a line of
// serif type, the way a printed page sets an opening quotation. The empty state
// is an italic invitation, not a grey form hint. Hairlines warm to brass on
// focus; the compass star lights up only once you've actually set a course.
// ---------------------------------------------------------------------------
// Editable examples shown when North Star is empty. The previous default stays first.
enum NorthStar {
    static let prompts = [
        "What principle will guide today?",
        "What is today really for?",
        "If today goes right, what made it right?",
        "What will you refuse today?"
    ]

    static let creed = [
        "Disciplined actions today, extraordinary results tomorrow.",
        "Protect the deep work. Everything else can wait.",
        "Fewer things, finished.",
        "The hard thing first — before the day gets a vote.",
        "What you don't do decides what you do.",
        "Trade the plan, not the mood.",
        "Don't chase. Don't revenge. Follow the rules.",
        "Calm is the edge.",
        "Enough is a decision, not a feeling.",
        "Finish before you start something new."
    ]

    // Deterministic per-day rotation — steady all day, different tomorrow.
    private static var daySeed: Int {
        Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
    }
    static var promptOfTheDay: String { prompts[daySeed % prompts.count] }
    static func creedOfTheDay(_ n: Int = 3) -> [String] {
        guard n > 0, let first = creed.first else { return [] }
        let rotating = Array(creed.dropFirst())
        guard !rotating.isEmpty else { return [first] }
        let start = daySeed % rotating.count
        return [first] + (0..<min(n - 1, rotating.count)).map {
            rotating[(start + $0) % rotating.count]
        }
    }
}

struct NorthStarField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(focused ? FC.brass : FC.hair)
                .frame(height: focused ? 1.5 : 1)

            HStack(alignment: .top, spacing: 14) {
                CompassStar()
                    .fill(isEmpty ? FC.hair : FC.brass)
                    .frame(width: 22, height: 22)
                    .padding(.top, 5)

                ZStack(alignment: .topLeading) {
                    if isEmpty {
                        Text(NorthStar.promptOfTheDay)
                            .font(.serif(22))
                            .italic()
                            .foregroundColor(FC.muted.opacity(0.65))
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $text, axis: .vertical)
                        .font(.serif(22))
                        .foregroundColor(FC.ink)
                        .lineLimit(1...4)
                        .focused($focused)
                        .tint(FC.brass)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 22)
            .contentShape(Rectangle())
            .onTapGesture { focused = true }

            Rectangle()
                .fill(focused ? FC.brass : FC.hair)
                .frame(height: focused ? 1.5 : 1)

            // Examples appear when the user clears the editable North Star.
            if isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Tap one to start — or write your own.")
                        .font(.system(size: 11))
                        .foregroundColor(FC.muted.opacity(0.75))
                        .padding(.top, 12)
                        .padding(.bottom, 2)

                    ForEach(NorthStar.creedOfTheDay(), id: \.self) { line in
                        Button {
                            text = line
                            focused = false
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Circle().fill(FC.hair).frame(width: 5, height: 5)
                                Text(line)
                                    .font(.serif(15))
                                    .foregroundColor(FC.muted)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: focused)
        .animation(.easeInOut(duration: 0.2), value: isEmpty)
    }
}

// Compass-rose north star: 4 long cardinal points + 4 short diagonal points.
struct CompassStar: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let R = min(rect.width, rect.height) / 2
        let long = R
        let short = R * 0.40
        let inner = R * 0.15
        func pt(_ r: CGFloat, _ deg: Double) -> CGPoint {
            let a = deg * .pi / 180
            return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
        }
        var pts: [CGPoint] = []
        for i in 0..<8 {
            let tipAngle = Double(i) * 45.0 - 90.0
            let tipR = (i % 2 == 0) ? long : short
            pts.append(pt(tipR, tipAngle))
            pts.append(pt(inner, tipAngle + 22.5))
        }
        var p = Path()
        p.move(to: pts[0])
        for point in pts.dropFirst() { p.addLine(to: point) }
        p.closeSubpath()
        return p
    }
}

private struct Top3DropDelegate: DropDelegate {
    let item: TodoItem
    @Binding var top3: [TodoItem]
    @Binding var draggedID: TodoItem.ID?

    func dropEntered(info: DropInfo) {
        guard let draggedID,
              draggedID != item.id,
              let from = top3.firstIndex(where: { $0.id == draggedID }),
              let to = top3.firstIndex(where: { $0.id == item.id })
        else { return }

        withAnimation(.easeInOut(duration: 0.18)) {
            top3.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}
