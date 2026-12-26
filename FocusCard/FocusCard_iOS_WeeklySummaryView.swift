import SwiftUI

struct WeeklySummaryView: View {
    @EnvironmentObject var today: TodayStore
    @EnvironmentObject var sessions: SessionStore
    @State private var selectedBar: Int?

    // This week (Mon–Sun) up to today, for stats.
    private var weekDays: [Date] {
        let cal = SessionStore.weekCalendar
        guard let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start else { return [Date()] }
        var result: [Date] = []; var d = start
        let today = cal.startOfDay(for: Date())
        while d <= today { result.append(d); guard let n = cal.date(byAdding: .day, value: 1, to: d) else { break }; d = n }
        return result
    }
    // Full week Mon–Sun, for the trend bars.
    private var weekFull: [Date] {
        let cal = SessionStore.weekCalendar
        guard let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start else { return [] }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    private func stat(for day: Date) -> DailyStat? {
        if Calendar.current.isDateInToday(day) { return today.liveStatToday() }
        return today.history.first { $0.day == SessionStore.dayKey(day) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(rangeLabel).font(.system(size: 12, weight: .semibold)).tracking(1).foregroundColor(FC.muted)

                statsCard
                barCard
                autoSummaryCard
                dailyReviewsCard

                VStack(alignment: .leading, spacing: 10) {
                    fcSection("WEEKLY REVIEW")
                    FCCard {
                        TextField("What worked? What will you adjust next week?",
                                  text: weeklyBinding, axis: .vertical)
                            .font(.system(size: 15)).foregroundColor(FC.ink)
                            .lineLimit(5...14).frame(minHeight: 96, alignment: .top)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    fcSection("NEXT WEEK · ONE PRIORITY")
                    FCCard {
                        TextField("The one thing that matters most next week…",
                                  text: nextWeekBinding, axis: .vertical)
                            .font(.system(size: 15)).foregroundColor(FC.ink).lineLimit(1...3)
                    }
                    Text("This becomes your first priority next Monday.")
                        .font(.system(size: 11)).foregroundColor(FC.muted)
                }
            }
            .padding()
            .padding(.bottom, 12)
        }
        .background(FC.bg.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .tapToDismissKeyboard()
        .navigationTitle("Weekly Review")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Stats (this week)
    private var statsCard: some View {
        let top3Done = weekDays.reduce(0) { $0 + (stat(for: $1)?.top3Done ?? 0) }
        let top3Total = 3 * weekDays.count
        let routineDone = weekDays.reduce(0) { $0 + (stat(for: $1)?.routineDone ?? 0) }
        let routineTotal = weekDays.reduce(0) { $0 + (stat(for: $1)?.routineTotal ?? today.routines.count) }
        let focus = weekDays.reduce(0) { $0 + sessions.focusMinutes(on: $1) }
        return FCCard {
            VStack(spacing: 14) {
                HStack {
                    cell("\(top3Done)/\(top3Total)", "Top 3 · \(pct(top3Done, top3Total))%")
                    Divider().frame(height: 40)
                    cell("\(routineDone)/\(routineTotal)", "Routine · \(pct(routineDone, routineTotal))%")
                }
                Divider()
                HStack {
                    cell(focusStr(focus), "Focused")
                    Divider().frame(height: 40)
                    cell(bestDayLabel, "Best day")
                }
            }
        }
    }

    // Mon–Sun focus trend — tap a bar to see that day's focus time
    private var barCard: some View {
        let mins = weekFull.map { sessions.focusMinutes(on: $0) }
        let maxMin = max(mins.max() ?? 0, 1)
        return FCCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("FOCUS · MON – SUN").font(.system(size: 11, weight: .semibold)).tracking(1).foregroundColor(FC.muted)
                    Spacer()
                    if let sel = selectedBar {
                        Text("\(weekdayName(weekFull[sel])) · \(focusStr(mins[sel]))")
                            .font(.system(size: 11, weight: .semibold)).foregroundColor(FC.brass)
                    }
                }
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(Array(weekFull.enumerated()), id: \.offset) { idx, day in
                        Button { selectedBar = (selectedBar == idx ? nil : idx) } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(mins[idx] > 0 ? FC.brass : FC.hair)
                                    .opacity(selectedBar == nil || selectedBar == idx ? 1 : 0.35)
                                    .frame(height: max(CGFloat(mins[idx]) / CGFloat(maxMin) * 70, 3))
                                Text(weekdayShort(day)).font(.system(size: 10))
                                    .foregroundColor(selectedBar == idx ? FC.brass : FC.muted)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                .frame(height: 92, alignment: .bottom)
            }
        }
    }

    private func cell(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.serif(20, .semibold)).foregroundColor(FC.ink)
            Text(label).font(.system(size: 11)).foregroundColor(FC.muted)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Local weekly summary
    private var autoSummaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            fcSection("THIS WEEK · AUTO SUMMARY")
            FCCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(summaryHeadline)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(FC.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Divider()

                    summaryBlock("COMPLETED TOP 3", completedTaskLines)
                    summaryBlock("CURRENT TOP 3", currentTop3Lines)
                    summaryBlock("REVIEW MATERIAL", reviewMaterialLines)
                }
            }
        }
    }

    private var dailyReviewsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            fcSection("DAILY REVIEWS")
            FCCard {
                VStack(spacing: 0) {
                    ForEach(Array(weekDays.enumerated()), id: \.offset) { idx, day in
                        dailyReviewRow(day)
                        if idx < weekDays.count - 1 { Divider() }
                    }
                }
            }
        }
    }

    private func summaryBlock(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .tracking(1)
                .foregroundColor(FC.muted)
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(.system(size: 14))
                    .foregroundColor(FC.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func dailyReviewRow(_ day: Date) -> some View {
        let review = sessions.reflection(for: day).trimmingCharacters(in: .whitespacesAndNewlines)
        let s = stat(for: day)
        let top3 = top3Texts(for: day, stat: s)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(dayLabel(day))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(FC.ink)
                Spacer()
                Text(statLine(s, sessions.focusMinutes(on: day)))
                    .font(.system(size: 11))
                    .foregroundColor(FC.muted)
            }
            if !top3.isEmpty {
                Text(top3.joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundColor(FC.muted)
                    .lineLimit(2)
            }
            Text(review.isEmpty ? "No review yet." : review)
                .font(.system(size: 14))
                .foregroundColor(review.isEmpty ? FC.hair : FC.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
    }

    // MARK: - Bindings
    private var weeklyBinding: Binding<String> {
        Binding(get: { sessions.weeklyReview() }, set: { sessions.setWeeklyReview($0) })
    }
    private var nextWeekBinding: Binding<String> {
        Binding(get: { sessions.nextWeek() }, set: { sessions.setNextWeek($0) })
    }

    // MARK: - Formatting
    private func pct(_ done: Int, _ total: Int) -> Int { total > 0 ? Int(round(Double(done) / Double(total) * 100)) : 0 }

    private var summaryHeadline: String {
        let top3Done = weekDays.reduce(0) { $0 + (stat(for: $1)?.top3Done ?? 0) }
        let top3Total = 3 * weekDays.count
        let focus = weekDays.reduce(0) { $0 + sessions.focusMinutes(on: $1) }
        let reviewCount = weekDays.filter {
            !sessions.reflection(for: $0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count
        return "Top 3 \(top3Done)/\(top3Total) · Focus \(focusStr(focus)) · Daily reviews \(reviewCount)/\(weekDays.count)"
    }

    private var completedTaskLines: [String] {
        let tasks = completedTasksThisWeek.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !tasks.isEmpty else { return ["No completed Top 3 tasks logged yet."] }
        return Array(tasks.prefix(8)).map { "• \($0)" }
    }

    private var currentTop3Lines: [String] {
        let lines = today.top3.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return ["No active Top 3 items right now."] }
        return lines.map { "• \($0)" }
    }

    private var reviewMaterialLines: [String] {
        let reviews = weekDays.map { sessions.reflection(for: $0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !reviews.isEmpty else { return ["Write Today's Review in Summary to feed this section."] }
        return Array(reviews.prefix(3)).map { "• \($0)" }
    }

    private var completedTasksThisWeek: [CompletedTask] {
        guard let interval = currentWeekInterval else { return [] }
        return sessions.completedTasks
            .filter { interval.contains($0.date) }
            .sorted { $0.date < $1.date }
    }

    private var currentWeekInterval: DateInterval? {
        SessionStore.weekCalendar.dateInterval(of: .weekOfYear, for: Date())
    }

    private func top3Texts(for day: Date, stat: DailyStat?) -> [String] {
        if Calendar.current.isDateInToday(day) {
            return today.top3.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        return stat?.top3Texts ?? []
    }

    private func statLine(_ s: DailyStat?, _ focus: Int) -> String {
        var parts: [String] = []
        if let s { parts.append("Top 3 \(s.top3Done)/3"); parts.append("Routine \(s.routineDone)/\(s.routineTotal)") }
        if focus > 0 { parts.append(focusStr(focus)) }
        return parts.isEmpty ? "No data" : parts.joined(separator: " · ")
    }

    private var bestDayLabel: String {
        let best = weekDays.max { sessions.focusMinutes(on: $0) < sessions.focusMinutes(on: $1) }
        guard let best, sessions.focusMinutes(on: best) > 0 else { return "—" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEEE"
        return f.string(from: best)
    }
    private var rangeLabel: String {
        let cal = SessionStore.weekCalendar
        guard let interval = cal.dateInterval(of: .weekOfYear, for: Date()) else { return "THIS WEEK" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "MMM d"
        return "THIS WEEK · \(f.string(from: interval.start)) – \(f.string(from: Date()))"
    }
    private func focusStr(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
    private func weekdayShort(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEEEE"
        return f.string(from: d)
    }
    private func weekdayName(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEEE"
        return f.string(from: d)
    }
    private func dayLabel(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEE, MMM d"
        return f.string(from: d)
    }
}
