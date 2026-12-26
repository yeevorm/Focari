import SwiftUI
import EventKit
import EventKitUI

/// Sends a titled capture to the system apps that hold future plans.
/// Writing happens only on an explicit tap; Top 3 import reads them back later.
enum CaptureExport {
    enum ExportError: LocalizedError {
        case noAccess, noList
        var errorDescription: String? {
            switch self {
            case .noAccess: "Allow Focari to use Reminders in Settings to save this capture."
            case .noList: "Couldn't find a Reminders list to save to."
            }
        }
    }

    /// The reminder this capture created earlier, if it still exists in Reminders.
    /// Returns nil without asking for access, so just opening the sheet never prompts.
    static func existingReminder(_ id: String?, in store: EKEventStore) -> EKReminder? {
        guard let id, EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return nil }
        return store.calendarItem(withIdentifier: id) as? EKReminder
    }

    /// Creates the reminder, or updates the one this capture already made (deleted
    /// in Reminders → a new one is created). Returns its identifier.
    static func saveReminder(existingID: String?, title: String, notes: String,
                             due: Date?, includesTime: Bool, in store: EKEventStore) async throws -> String {
        guard try await store.requestFullAccessToReminders() else { throw ExportError.noAccess }
        let reminder: EKReminder
        if let existing = existingReminder(existingID, in: store) {
            reminder = existing
        } else {
            guard let list = store.defaultCalendarForNewReminders() else { throw ExportError.noList }
            reminder = EKReminder(eventStore: store)
            reminder.calendar = list
            reminder.notes = notes
        }
        reminder.title = title
        // Sending again means "do this", so reopen a reminder ticked off in Reminders.
        reminder.isCompleted = false
        // Drop only the alarm Focari set for the previous due time; keep alarms the person added.
        if let previous = reminder.dueDateComponents, previous.hour != nil,
           let previousDue = Calendar.current.date(from: previous) {
            reminder.alarms?.filter { $0.absoluteDate == previousDue }.forEach { reminder.removeAlarm($0) }
        }
        if let due {
            let fields: Set<Calendar.Component> = includesTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
            reminder.dueDateComponents = Calendar.current.dateComponents(fields, from: due)
            // A timed reminder should alert, as it does when set in the Reminders app.
            if includesTime { reminder.addAlarm(EKAlarm(absoluteDate: due)) }
        } else {
            reminder.dueDateComponents = nil
        }
        try store.save(reminder, commit: true)
        return reminder.calendarItemIdentifier
    }

    /// A likely date mentioned in the capture ("tomorrow", "next Friday"), if any.
    static func suggestedDate(in text: String) -> Date? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let startOfToday = Calendar.current.startOfDay(for: Date())
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap(\.date)
            .first { $0 >= startOfToday }
    }

    /// Calendar needs a time: keep a future time if the date has one, otherwise
    /// the next whole hour today, or 9:00 on a later day.
    static func eventStart(on date: Date?) -> Date {
        let calendar = Calendar.current
        let now = Date()
        let day = date ?? now
        let hasTime = calendar.component(.hour, from: day) != 0 || calendar.component(.minute, from: day) != 0
        if hasTime, day > now { return day }
        if calendar.isDateInToday(day) || day < now {
            return calendar.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now
        }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }

    /// Sentences of a capture, offered as one-tap title candidates.
    static func sentences(in text: String) -> [String] {
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            let trimmed = (sentence ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { result.append(trimmed) }
        }
        return result
    }
}

/// The system "New Event" sheet, prefilled. It runs out of process, so Focari
/// needs no Calendar write access — the person reviews and saves it themselves.
struct CaptureEventEditor: UIViewControllerRepresentable {
    let title: String
    let notes: String
    let start: Date
    var onFinish: (_ saved: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = title
        event.notes = notes
        event.startDate = start
        event.endDate = start.addingTimeInterval(60 * 60)
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let onFinish: (Bool) -> Void
        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }

        func eventEditViewController(_ controller: EKEventEditViewController,
                                     didCompleteWith action: EKEventEditViewAction) {
            onFinish(action == .saved)
        }
    }
}

/// Choose when a capture is due before it goes to Reminders. If this capture
/// already made a reminder that still exists, the same sheet updates it.
struct CaptureReminderSheet: View {
    let item: InboxItem
    var onSaved: (_ reminderID: String, _ message: String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var store = EKEventStore()
    @State private var existing: EKReminder?
    @State private var hasDate = true
    @State private var hasTime = false
    @State private var date: Date
    @State private var saving = false
    @State private var errorMessage: String?

    init(item: InboxItem, onSaved: @escaping (String, String) -> Void) {
        self.item = item
        self.onSaved = onSaved
        let suggested = CaptureExport.suggestedDate(in: item.text)
        _date = State(initialValue: suggested ?? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(item.trimmedTitle).font(.headline)
                    if existing != nil {
                        Label("Already in Reminders. Saving updates it — no duplicate.", systemImage: "checkmark.circle")
                            .font(.caption).foregroundStyle(FC.brass)
                    }
                }
                Section {
                    Toggle("Date", isOn: $hasDate.animation())
                    if hasDate {
                        DatePicker("Date", selection: $date, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                        Toggle("Time", isOn: $hasTime.animation())
                        if hasTime {
                            DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute)
                        }
                    }
                } footer: {
                    Text(hasDate
                         ? "On that day it shows up in Import to Top 3."
                         : "Without a date it won't show up in Import to Top 3.")
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.orange)
                }
            }
            .navigationTitle(existing == nil ? "Add to Reminders" : "Update Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "Add" : "Update") { save() }
                        .disabled(saving)
                }
            }
            .task { load() }
        }
        .tint(FC.brass)
    }

    private func load() {
        guard let reminder = CaptureExport.existingReminder(item.reminderID, in: store) else { return }
        existing = reminder
        if let components = reminder.dueDateComponents, let due = Calendar.current.date(from: components) {
            hasDate = true
            hasTime = components.hour != nil
            date = due
        } else {
            hasDate = false
        }
    }

    private func save() {
        saving = true
        let wasExisting = existing != nil
        Task {
            do {
                let id = try await CaptureExport.saveReminder(existingID: item.reminderID, title: item.trimmedTitle,
                                                              notes: item.text, due: hasDate ? date : nil,
                                                              includesTime: hasTime, in: store)
                var message = wasExisting ? "Reminder updated" : "Added to Reminders"
                if hasDate {
                    message += ", due " + (hasTime
                        ? date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
                        : date.formatted(.dateTime.month(.abbreviated).day()))
                }
                onSaved(id, message + ".")
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                saving = false
            }
        }
    }
}
