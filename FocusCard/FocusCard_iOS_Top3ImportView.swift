import SwiftUI
import EventKit

// Morning import: Calendar and Reminders hold what was planned for later; Focari
// only holds today's Top 3. The user hand-picks into empty slots — nothing syncs
// automatically, and nothing is written back to Calendar or Reminders.

nonisolated struct DayPlanItem: Identifiable, Equatable, Sendable {
    enum Source: Sendable { case calendar, reminder }
    let id: String
    let title: String
    /// Start of the event, or the reminder's due date.
    let date: Date
    /// False for all-day events and reminders due on a day without a time.
    let hasTime: Bool
    let source: Source
}

@MainActor @Observable
final class DayPlanSource {
    /// Today plus the next six days.
    nonisolated static let dayCount = 7

    private(set) var calendarStatus = EKEventStore.authorizationStatus(for: .event)
    private(set) var reminderStatus = EKEventStore.authorizationStatus(for: .reminder)
    private(set) var items: [DayPlanItem] = []
    private(set) var loaded = false
    var errorMessage: String?

    @ObservationIgnored private let store = EKEventStore()

    func load() async {
        calendarStatus = EKEventStore.authorizationStatus(for: .event)
        reminderStatus = EKEventStore.authorizationStatus(for: .reminder)
        let events = calendarStatus == .fullAccess ? Self.upcomingEvents(in: store) : []
        let reminders = reminderStatus == .fullAccess ? await Self.upcomingReminders(in: store) : []
        // Timed items by time; all-day events and date-only reminders lead their day.
        items = (events + reminders).sorted {
            let day0 = Calendar.current.startOfDay(for: $0.date), day1 = Calendar.current.startOfDay(for: $1.date)
            if day0 != day1 { return day0 < day1 }
            if $0.hasTime != $1.hasTime { return !$0.hasTime }
            return $0.date < $1.date
        }
        loaded = true
    }

    func connectCalendar() async {
        do { _ = try await store.requestFullAccessToEvents() }
        catch { errorMessage = error.localizedDescription }
        await load()
    }

    func connectReminders() async {
        do { _ = try await store.requestFullAccessToReminders() }
        catch { errorMessage = error.localizedDescription }
        await load()
    }

    private nonisolated static func window() -> (start: Date, end: Date)? {
        let start = Calendar.current.startOfDay(for: Date())
        guard let end = Calendar.current.date(byAdding: .day, value: dayCount, to: start) else { return nil }
        return (start, end)
    }

    private nonisolated static func upcomingEvents(in store: EKEventStore) -> [DayPlanItem] {
        guard let (start, end) = window() else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).compactMap { event in
            let title = (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            // A multi-day event that began earlier shows on today.
            let date = max(event.startDate, start)
            return DayPlanItem(id: "event." + event.calendarItemIdentifier + "." + String(event.startDate.timeIntervalSince1970),
                               title: title, date: date, hasTime: !event.isAllDay && event.startDate >= start,
                               source: .calendar)
        }
    }

    /// Incomplete reminders due within the window, plus overdue ones.
    /// Kept nonisolated: EventKit calls the completion on a background queue.
    private nonisolated static func upcomingReminders(in store: EKEventStore) async -> [DayPlanItem] {
        guard let (_, end) = window() else { return [] }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { found in
                let items = (found ?? []).compactMap { reminder -> DayPlanItem? in
                    let title = (reminder.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty, let components = reminder.dueDateComponents,
                          let due = Calendar.current.date(from: components) else { return nil }
                    return DayPlanItem(id: "reminder." + reminder.calendarItemIdentifier,
                                       title: title, date: due, hasTime: components.hour != nil,
                                       source: .reminder)
                }
                continuation.resume(returning: items)
            }
        }
    }
}

struct Top3ImportView: View {
    @EnvironmentObject private var today: TodayStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var source = DayPlanSource()
    @State private var selected: [String] = []      // in tap order, so slots fill in the order chosen

    private var openSlots: Int {
        let empty = today.top3.prefix(3).filter {
            !$0.done && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count
        return empty + max(0, 3 - today.top3.count)
    }

    /// Overdue reminders first, then one group per day from today on.
    private var days: [(title: String, items: [DayPlanItem])] {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: Date())
        var groups: [(key: Date, items: [DayPlanItem])] = []
        for item in source.items {
            // Every overdue reminder shares one "Overdue" group keyed just before today.
            let key = item.date < startOfToday ? startOfToday.addingTimeInterval(-1) : calendar.startOfDay(for: item.date)
            if let index = groups.firstIndex(where: { $0.key == key }) { groups[index].items.append(item) }
            else { groups.append((key, [item])) }
        }
        return groups.map { group in
            let title: String
            if group.key < startOfToday { title = "OVERDUE" }
            else if calendar.isDateInToday(group.key) { title = "TODAY" }
            else if calendar.isDateInTomorrow(group.key) { title = "TOMORROW" }
            else { title = group.key.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()).uppercased() }
            return (title, group.items)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(openSlots == 0
                         ? "Top 3 is full. Finish or clear a task to make room."
                         : "Pick up to \(openSlots) from the next 7 days to work on today. Calendar and Reminders stay unchanged.")
                        .font(.system(size: 13)).foregroundStyle(FC.muted)
                        .listRowBackground(Color.clear)
                }
                connectionSection
                if source.loaded, days.isEmpty, hasAnyAccess {
                    Text("Nothing in the next 7 days.").font(.system(size: 14)).foregroundStyle(FC.muted)
                        .listRowBackground(Color.white)
                }
                ForEach(days, id: \.title) { day in
                    Section {
                        ForEach(day.items) { row($0).listRowBackground(Color.white) }
                    } header: {
                        fcSection(day.title)
                    }
                }
                if let message = source.errorMessage {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
            }
            .scrollContentBackground(.hidden)
            .background(FC.bg.ignoresSafeArea())
            .navigationTitle("Import to Top 3")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selected.isEmpty ? "Add" : "Add \(selected.count)") { addSelected() }
                        .disabled(selected.isEmpty)
                }
            }
            .task { await source.load() }
        }
        .tint(FC.brass)
        // Same as Settings: the paper palette uses ink text, which disappears on dark list rows.
        .preferredColorScheme(.light)
        .presentationBackground(FC.bg)
    }

    private var hasAnyAccess: Bool {
        source.calendarStatus == .fullAccess || source.reminderStatus == .fullAccess
    }

    /// Each source asks for access only when tapped, so people who never use Reminders aren't prompted for it.
    @ViewBuilder private var connectionSection: some View {
        if source.calendarStatus != .fullAccess || source.reminderStatus != .fullAccess {
            Section {
                connectionRow(name: "Calendar", icon: "calendar", status: source.calendarStatus) {
                    await source.connectCalendar()
                }
                .listRowBackground(Color.white)
                connectionRow(name: "Reminders", icon: "checklist", status: source.reminderStatus) {
                    await source.connectReminders()
                }
                .listRowBackground(Color.white)
            } header: {
                fcSection("SOURCES")
            }
        }
    }

    @ViewBuilder
    private func connectionRow(name: String, icon: String, status: EKAuthorizationStatus,
                               connect: @escaping () async -> Void) -> some View {
        switch status {
        case .fullAccess:
            Label("\(name) connected", systemImage: icon).font(.system(size: 14)).foregroundStyle(FC.muted)
        case .notDetermined:
            Button { Task { await connect() } } label: {
                Label("Connect \(name)", systemImage: icon).font(.system(size: 15))
            }
        default:
            // Denied, restricted, or write-only: only Settings can change it.
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Label("Allow \(name) in Settings", systemImage: icon).font(.system(size: 15))
            }
        }
    }

    private func detail(_ item: DayPlanItem) -> String {
        let kind = item.source == .calendar ? "Calendar" : "Reminder"
        if item.date < Calendar.current.startOfDay(for: Date()) {
            return "\(kind) · due " + item.date.formatted(.dateTime.month(.abbreviated).day())
        }
        guard item.hasTime else { return item.source == .calendar ? "Calendar · All day" : kind }
        return "\(kind) · " + item.date.formatted(date: .omitted, time: .shortened)
    }

    private func row(_ item: DayPlanItem) -> some View {
        let inTop3 = today.top3.contains {
            $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
                .localizedCaseInsensitiveCompare(item.title) == .orderedSame
        }
        let isSelected = selected.contains(item.id)
        let canSelect = isSelected || (selected.count < openSlots && !inTop3)
        return Button {
            if isSelected { selected.removeAll { $0 == item.id } }
            else if canSelect { selected.append(item.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? FC.brass : FC.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.system(size: 15)).foregroundStyle(FC.ink)
                    Label(inTop3 ? "Already in Top 3" : detail(item),
                          systemImage: item.source == .calendar ? "calendar" : "checklist")
                        .font(.system(size: 12)).foregroundStyle(FC.muted)
                }
                Spacer(minLength: 0)
            }
            .opacity(canSelect || inTop3 ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(inTop3)
    }

    private func addSelected() {
        let titles = selected.compactMap { id in source.items.first { $0.id == id }?.title }
        today.fillOpenSlots(with: titles)
        dismiss()
    }
}
