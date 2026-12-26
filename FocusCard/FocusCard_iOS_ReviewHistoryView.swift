import SwiftUI

struct ReviewHistoryView: View {
    @EnvironmentObject var today: TodayStore
    @EnvironmentObject var sessions: SessionStore

    @State private var expanded: Set<String> = []
    @State private var didSeed = false

    // All weeks (Mon-start) that have any data, newest first.
    private var weekStarts: [Date] {
        let cal = SessionStore.weekCalendar
        var keys = Set<String>()
        for k in sessions.reflections.keys { if let d = parse(k) { keys.insert(SessionStore.weekKey(d)) } }
        for k in sessions.weeklyReviews.keys { keys.insert(k) }
        for s in today.history { if let d = parse(s.day) { keys.insert(SessionStore.weekKey(d)) } }
        for s in sessions.sessions { keys.insert(SessionStore.weekKey(s.date)) }
        keys.insert(SessionStore.weekKey(Date()))
        return keys.compactMap { parse($0) }.map { cal.startOfDay(for: $0) }.sorted(by: >)
    }

    private var months: [String] {
        var set = Set<String>()
        for w in weekStarts { set.insert(monthKey(w)) }
        return set.sorted(by: >)
    }
    private func weeks(in month: String) -> [Date] { weekStarts.filter { monthKey($0) == month } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(months, id: \.self) { month in
                    monthSection(month)
                }
            }
            .padding()
            .padding(.bottom, 12)
        }
        .background(FC.bg.ignoresSafeArea())
        .navigationTitle("Review History")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !didSeed { expanded.insert(monthKey(Date())); didSeed = true } }
    }

    // MARK: - Month (collapsible)
    private func monthSection(_ month: String) -> some View {
        let isOpen = expanded.contains(month)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                if isOpen { expanded.remove(month) } else { expanded.insert(month) }
            } label: {
                HStack {
                    Text(monthLabel(month)).font(.serif(22, .semibold)).foregroundColor(FC.ink)
                    Spacer()
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 14, weight: .semibold)).foregroundColor(FC.muted)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain)

            if isOpen {
                ForEach(weeks(in: month), id: \.self) { start in weekBlock(start) }
            }
        }
    }

    // MARK: - One week
    private func weekBlock(_ start: Date) -> some View {
        let cal = SessionStore.weekCalendar
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        let stats = days.compactMap { stat(for: $0) }
        let top3Done = stats.reduce(0) { $0 + $1.top3Done }
        let top3Total = 3 * stats.count
        let routineDone = stats.reduce(0) { $0 + $1.routineDone }
        let routineTotal = stats.reduce(0) { $0 + $1.routineTotal }
        let focus = days.reduce(0) { $0 + sessions.focusMinutes(on: $1) }
        let weekly = sessions.weeklyReview(for: start)
        let next = sessions.nextWeek(for: start)

        return VStack(alignment: .leading, spacing: 10) {
            fcSection("WEEK OF \(rangeLabel(start, days.last ?? start))")

            FCCard {
                VStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.offset) { idx, day in
                        dayRow(day)
                        if idx < days.count - 1 { Divider() }
                    }
                }
            }

            FCCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("WEEK TOTAL").font(.system(size: 11, weight: .semibold)).tracking(1).foregroundColor(FC.muted)
                    Text("Top 3 \(top3Done)/\(top3Total)  ·  Routine \(routineDone)/\(routineTotal)  ·  \(focusStr(focus))")
                        .font(.system(size: 14, weight: .medium)).foregroundColor(FC.ink)
                    if !weekly.isEmpty {
                        Divider().padding(.vertical, 2)
                        Text(weekly).font(.system(size: 15)).foregroundColor(FC.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !next.isEmpty {
                        Text("Next: \(next)").font(.system(size: 13)).italic().foregroundColor(FC.brass)
                    }
                    if weekly.isEmpty && next.isEmpty {
                        Text("No weekly review.").font(.system(size: 13)).foregroundColor(FC.muted)
                    }
                }
            }
        }
    }

    // MARK: - One day
    private func dayRow(_ day: Date) -> some View {
        let s = stat(for: day)
        let focus = sessions.focusMinutes(on: day)
        let review = sessions.reflection(for: day)
        let hasData = s != nil || focus > 0 || !review.isEmpty

        return HStack(alignment: .top, spacing: 12) {
            Text(dayCol(day)).font(.system(size: 12, weight: .semibold)).foregroundColor(hasData ? FC.ink : FC.muted)
                .frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                if hasData {
                    Text(statLine(s, focus)).font(.system(size: 12)).foregroundColor(FC.muted)
                    if !review.isEmpty {
                        Text(review).font(.system(size: 14)).foregroundColor(FC.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text("—").font(.system(size: 13)).foregroundColor(FC.hair)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
    }

    private func statLine(_ s: DailyStat?, _ focus: Int) -> String {
        var parts: [String] = []
        if let s { parts.append("Top 3 \(s.top3Done)/3"); parts.append("Routine \(s.routineDone)/\(s.routineTotal)") }
        if focus > 0 { parts.append(focusStr(focus)) }
        return parts.isEmpty ? "no data" : parts.joined(separator: " · ")
    }

    private func stat(for day: Date) -> DailyStat? {
        if Calendar.current.isDateInToday(day) { return today.liveStatToday() }
        return today.history.first { $0.day == SessionStore.dayKey(day) }
    }

    // MARK: - Formatting
    private func parse(_ key: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)
    }
    private func monthKey(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM"
        return f.string(from: d)
    }
    private func monthLabel(_ key: String) -> String {
        let inF = DateFormatter(); inF.locale = Locale(identifier: "en_US_POSIX"); inF.dateFormat = "yyyy-MM"
        guard let d = inF.date(from: key) else { return key }
        let outF = DateFormatter(); outF.locale = Locale(identifier: "en_US"); outF.dateFormat = "MMMM yyyy"
        return outF.string(from: d)
    }
    private func dayCol(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEE d"
        return f.string(from: d)
    }
    private func rangeLabel(_ a: Date, _ b: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "MMM d"
        return "\(f.string(from: a)) – \(f.string(from: b))".uppercased()
    }
    private func focusStr(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
}
