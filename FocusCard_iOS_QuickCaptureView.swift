import SwiftUI
import Speech

private enum CapturePalette {
    static let background = Color(red: 0.05, green: 0.05, blue: 0.07)
    static let card = Color(red: 0.11, green: 0.11, blue: 0.14)
    static let ink = Color(red: 0.92, green: 0.90, blue: 0.84)
    static let muted = Color(red: 0.68, green: 0.67, blue: 0.63)
    static let border = Color(red: 0.25, green: 0.25, blue: 0.29)
}

struct QuickCaptureView: View {
    @EnvironmentObject private var inbox: InboxStore
    @EnvironmentObject private var today: TodayStore
    @EnvironmentObject private var shutdown: ShutdownStore
    @AppStorage("capture.draft") private var draft = ""
    @State private var editingItem: InboxItem?
    @State private var focusTitleOnEdit = false
    @State private var calendarItem: InboxItem?
    @State private var reminderItem: InboxItem?
    @State private var deletingItem: InboxItem?
    @State private var showDelete = false
    @State private var showClearDone = false
    @State private var showMessage = false
    @State private var message: LocalizedStringResource = ""
    @State private var feedback: LocalizedStringResource?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VoiceCaptureControls()
                    CaptureSpeechSettings()
                    CaptureComposer(text: $draft, feedback: feedback) {
                        guard inbox.capture(draft) else { return }
                        draft = ""
                        feedback = "Saved to Inbox."
                    }
                    CaptureInboxSection(
                        items: inbox.items,
                        onEdit: { focusTitleOnEdit = false; editingItem = $0 },
                        onToggle: { inbox.toggle($0.id) },
                        onPromote: moveToToday,
                        onReminders: addToReminders,
                        onCalendar: addToCalendar,
                        onDelete: {
                            deletingItem = $0
                            showDelete = true
                        },
                        onClearDone: { showClearDone = true }
                    )
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(CapturePalette.background.ignoresSafeArea())
            .navigationTitle("Capture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(CapturePalette.background, for: .navigationBar)
            .sheet(item: $editingItem) { item in
                CaptureEditor(item: item, focusTitle: focusTitleOnEdit, onPromote: moveToToday) { inbox.update(item.id, text: $0) }
            }
            .confirmationDialog("Delete this capture?", isPresented: $showDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let item = deletingItem { inbox.remove(item.id) }
                    deletingItem = nil
                }
                Button("Cancel", role: .cancel) { deletingItem = nil }
            } message: {
                Text("This removes the capture from your inbox. Tasks already added to Today are kept.")
            }
            .confirmationDialog("Delete all processed captures?", isPresented: $showClearDone, titleVisibility: .visible) {
                Button("Delete processed captures", role: .destructive) { inbox.clearDone() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Pending captures and Today tasks are kept.")
            }
            .sheet(item: $calendarItem) { item in
                CaptureEventEditor(title: item.trimmedTitle, notes: item.text,
                                   start: CaptureExport.eventStart(on: CaptureExport.suggestedDate(in: item.text))) { saved in
                    if saved { inbox.markSent(item.id, to: "calendar") }
                    calendarItem = nil
                }
                .ignoresSafeArea()
            }
            .sheet(item: $reminderItem) { item in
                CaptureReminderSheet(item: item) { reminderID, text in
                    inbox.setReminderID(item.id, reminderID: reminderID)
                    inbox.markSent(item.id, to: "reminders")
                    feedback = nil
                    message = "\(text)"
                    showMessage = true
                }
            }
            .alert("Capture", isPresented: $showMessage) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(message)
            }
        }
        .preferredColorScheme(.dark)
        .tint(FC.brass)
        .task {
            inbox.importRecordings()
            CaptureTranscriber.shared.recoverInterrupted()
        }
    }

    /// Untitled captures go to the editor first; a title is what gets sent.
    private func requireTitle(_ item: InboxItem) -> Bool {
        guard item.trimmedTitle.isEmpty else { return true }
        focusTitleOnEdit = true
        editingItem = item
        return false
    }

    private func addToReminders(_ item: InboxItem) {
        guard requireTitle(item) else { return }
        reminderItem = item
    }

    private func addToCalendar(_ item: InboxItem) {
        guard requireTitle(item) else { return }
        calendarItem = item
    }

    private func moveToToday(_ item: InboxItem) {
        today.rolloverIfNeeded()
        shutdown.rolloverIfNeeded()
        guard !shutdown.isDone else {
            message = "You've closed today. Reopen the day in Today before adding a task."
            showMessage = true
            return
        }

        switch inbox.moveToToday(item.id, top3: &today.top3) {
        case .added:
            feedback = "Added to Today."
        case .alreadyPresent:
            message = "This capture is already in Today. Your inbox entry is unchanged."
            showMessage = true
        case .full:
            message = "Your Top 3 is full. Make room in Today first; this capture stays in your inbox."
            showMessage = true
        case .missing:
            message = "This capture is no longer available."
            showMessage = true
        case .needsTitle:
            // Raw captures are too long for a Top 3 row; ask for a short title first.
            focusTitleOnEdit = true
            editingItem = item
        }
    }
}

private struct CaptureComposer: View {
    @Binding var text: String
    let feedback: LocalizedStringResource?
    var onSave: () -> Void
    @FocusState private var focused: Bool

    private var canSave: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("GET IT OUT OF YOUR HEAD")
                .font(.caption.weight(.semibold))
                .tracking(1.4)
                .foregroundStyle(FC.brass)

            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("What's on your mind?")
                        .foregroundStyle(CapturePalette.muted)
                        .padding(.horizontal, 13).padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(CapturePalette.ink)
                    .padding(8)
                    .focused($focused)
                    .accessibilityLabel("New capture")
            }
            .font(.body)
            .frame(height: 150)
            .background(CapturePalette.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(CapturePalette.border))

            Text("Type or use your keyboard's dictation button. Your draft is saved automatically.")
                .font(.caption)
                .foregroundStyle(CapturePalette.muted)

            Button {
                onSave()
                focused = false
            } label: {
                Label("Save to Inbox", systemImage: "tray.and.arrow.down")
                    .font(.headline)
                    .foregroundStyle(canSave ? CapturePalette.background : CapturePalette.muted)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(canSave ? FC.brass : CapturePalette.card, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(!canSave)

            if let feedback {
                Text(feedback)
                    .font(.callout)
                    .foregroundStyle(FC.brass)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = false }
            }
        }
    }
}

private enum CaptureFilter: String {
    case pending, processed, all
}

private struct CaptureInboxSection: View {
    let items: [InboxItem]
    var onEdit: (InboxItem) -> Void
    var onToggle: (InboxItem) -> Void
    var onPromote: (InboxItem) -> Void
    var onReminders: (InboxItem) -> Void
    var onCalendar: (InboxItem) -> Void
    var onDelete: (InboxItem) -> Void
    var onClearDone: () -> Void
    @State private var filter: CaptureFilter = .pending
    @State private var search = ""

    private var visibleItems: [InboxItem] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            let matchesStatus = filter == .all || (filter == .processed ? item.done : !item.done)
            return matchesStatus && (query.isEmpty || item.text.localizedStandardContains(query)
                                     || item.trimmedTitle.localizedStandardContains(query))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Inbox").font(.title2.weight(.semibold))
                Spacer()
                Text("\(items.filter { !$0.done }.count) pending")
                    .font(.caption).foregroundStyle(CapturePalette.muted)
            }

            Picker("Show captures", selection: $filter) {
                Text("Pending").tag(CaptureFilter.pending)
                Text("Processed").tag(CaptureFilter.processed)
                Text("All").tag(CaptureFilter.all)
            }
            .pickerStyle(.segmented)

            HStack {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField("Search captures", text: $search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .accessibilityLabel("Clear search")
                }
            }
            .foregroundStyle(CapturePalette.muted)
            .padding(12)
            .background(CapturePalette.card, in: RoundedRectangle(cornerRadius: 10))

            if visibleItems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(search.isEmpty ? "Nothing here right now." : "No matching captures.")
                        .font(.headline)
                    Text("Capture a thought now. Decide what to do with it later.")
                        .font(.callout).foregroundStyle(CapturePalette.muted)
                }
                .padding(.vertical, 16)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(visibleItems) { item in
                        CaptureRow(
                            item: item,
                            onEdit: { onEdit(item) },
                            onToggle: { onToggle(item) },
                            onPromote: { onPromote(item) },
                            onReminders: { onReminders(item) },
                            onCalendar: { onCalendar(item) },
                            onDelete: { onDelete(item) }
                        )
                    }
                }
            }

            if filter != .pending && items.contains(where: \.done) {
                Button("Delete processed captures", role: .destructive, action: onClearDone)
                    .font(.callout)
                    .padding(.vertical, 8)
            }
        }
        .foregroundStyle(CapturePalette.ink)
    }
}

private struct CaptureRow: View {
    let item: InboxItem
    var onEdit: () -> Void
    var onToggle: () -> Void
    var onPromote: () -> Void
    var onReminders: () -> Void
    var onCalendar: () -> Void
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Button(action: onToggle) {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(item.done ? FC.brass : CapturePalette.muted)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.done ? "Move back to pending" : "Mark processed")

                Button(action: onEdit) {
                    VStack(alignment: .leading, spacing: 4) {
                        if item.trimmedTitle.isEmpty {
                            Text(item.text)
                                .foregroundStyle(item.done ? CapturePalette.muted : CapturePalette.ink)
                            if !item.done {
                                Label("Add a title", systemImage: "plus")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(FC.brass)
                            }
                        } else {
                            Text(item.trimmedTitle)
                                .font(.headline)
                                .foregroundStyle(item.done ? CapturePalette.muted : CapturePalette.ink)
                            Text(item.text)
                                .font(.callout)
                                .foregroundStyle(CapturePalette.muted)
                                .lineLimit(2)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit this capture")

                Menu {
                    Button("Edit", systemImage: "pencil", action: onEdit)
                    Button("Add to Today", systemImage: "sun.max", action: onPromote)
                    Button("Add to Reminders", systemImage: "checklist", action: onReminders)
                    Button("Add to Calendar", systemImage: "calendar.badge.plus", action: onCalendar)
                    Button(item.done ? "Move back to pending" : "Mark processed",
                           systemImage: item.done ? "arrow.uturn.backward" : "checkmark",
                           action: onToggle)
                    Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Capture actions")
            }
            Label {
                Text(item.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
            } icon: {
                Image(systemName: item.voice == nil ? "text.cursor" : "mic.fill")
            }
            .font(.caption)
            .foregroundStyle(CapturePalette.muted)
            .padding(.leading, 54)
            .accessibilityLabel(item.voice == nil ? "Text capture" : "Voice capture")
            if let voice = item.voice {
                HStack {
                    VoicePlaybackButton(id: item.id, duration: voice.duration)
                    Text(voice.source).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.leading, 54)
                CaptureTranscriptionStatus(item: item)
                    .padding(.leading, 54)
            }
            if let focus = item.focus {
                Label(focus.task, systemImage: "timer")
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, 54)
            }
            if let sent = item.sentTo, !sent.isEmpty {
                Label(sent.map { $0 == "today" ? "Today" : $0 == "reminders" ? "Reminders" : "Calendar" }
                        .joined(separator: " · "),
                      systemImage: "checkmark")
                    .font(.caption).foregroundStyle(FC.brass).padding(.leading, 54)
                    .accessibilityLabel("Sent to " + sent.joined(separator: ", "))
            }
        }
        .padding(10)
        .background(CapturePalette.card, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct CaptureEditor: View {
    let item: InboxItem
    var focusTitle = false
    var onPromote: (InboxItem) -> Void
    var onSave: (String) -> Bool
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var title: String
    @State private var showReminderSheet = false
    @State private var showError = false
    @State private var showCopied = false
    @State private var showEventEditor = false
    @State private var exportError: String?
    @State private var reminderNotice: String?
    @State private var sharePayload: CaptureSharePayload?
    @FocusState private var titleFocused: Bool

    /// Longer titles get cut off in a Top 3 row and the widget.
    private static let titleLimit = 60
    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var sentences: [String] { CaptureExport.sentences(in: text) }

    private var currentItem: InboxItem? { inbox.items.first { $0.id == item.id } }

    private var canShareText: Bool {
        guard let currentItem, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return currentItem.voice == nil || text != "Voice capture" || currentItem.transcriptionState == "complete"
    }

    private var recordingURL: URL? {
        guard currentItem?.voice != nil,
              let url = try? CaptureFiles.audioURL(item.id),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    init(item: InboxItem, focusTitle: Bool = false,
         onPromote: @escaping (InboxItem) -> Void, onSave: @escaping (String) -> Bool) {
        self.item = item
        self.focusTitle = focusTitle
        self.onPromote = onPromote
        self.onSave = onSave
        _text = State(initialValue: item.text)
        _title = State(initialValue: item.title ?? "")
    }

    /// Saves both the capture text and its title; false if the capture is gone.
    private func saveAll() -> Bool {
        guard onSave(text) else { showError = true; return false }
        inbox.setTitle(item.id, title: title)
        return true
    }

    private var eventStart: Date { CaptureExport.eventStart(on: CaptureExport.suggestedDate(in: text)) }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TITLE")
                .font(.caption.weight(.semibold)).tracking(1.4).foregroundStyle(FC.brass)
            TextField("One short action", text: $title)
                .focused($titleFocused)
                .submitLabel(.done)
                .foregroundStyle(CapturePalette.ink)
                .padding(12)
                .background(CapturePalette.card, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("Task title")
            if trimmedTitle.isEmpty {
                Text("A title is what goes to Top 3, Reminders, or Calendar.")
                    .font(.caption).foregroundStyle(CapturePalette.muted)
            } else if trimmedTitle.count > Self.titleLimit {
                Text("Keep it to one short action — long titles get cut off in Top 3.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    /// One tap turns a sentence of a long capture into the title, ready to trim.
    @ViewBuilder private var sentencePicks: some View {
        if sentences.count > 1 || text.count > Self.titleLimit {
            VStack(alignment: .leading, spacing: 6) {
                Text("TAP A SENTENCE TO USE IT")
                    .font(.caption.weight(.semibold)).tracking(1.4).foregroundStyle(CapturePalette.muted)
                ForEach(Array(sentences.prefix(6).enumerated()), id: \.offset) { _, sentence in
                    Button {
                        title = sentence
                        titleFocused = true
                    } label: {
                        Label(sentence, systemImage: "text.quote")
                            .font(.callout)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(CapturePalette.ink)
                }
            }
        }
    }

    private var destinations: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SEND TO")
                .font(.caption.weight(.semibold)).tracking(1.4).foregroundStyle(FC.brass)
            Button("Add to Today's Top 3", systemImage: "sun.max") {
                guard saveAll(), let current = inbox.items.first(where: { $0.id == item.id }) else { return }
                dismiss()
                onPromote(current)
            }
            .buttonStyle(.borderedProminent)
            HStack {
                Button("Add to Reminders", systemImage: "checklist") {
                    guard saveAll() else { return }
                    showReminderSheet = true
                }
                Button("Add to Calendar", systemImage: "calendar.badge.plus") {
                    guard saveAll() else { return }
                    showEventEditor = true
                }
            }
            .buttonStyle(.bordered)
        }
        .disabled(trimmedTitle.isEmpty)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                titleSection
                destinations
                if let exportError {
                    Text(exportError).font(.caption).foregroundStyle(.orange)
                }
                if let reminderNotice {
                    Label(reminderNotice, systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(FC.brass)
                }
                sentencePicks
                if let current = inbox.items.first(where: { $0.id == item.id }), let voice = current.voice {
                    VoicePlaybackButton(id: item.id, duration: voice.duration)
                    Label(voice.source, systemImage: voice.source == "Apple Watch" ? "applewatch" : "iphone")
                        .font(.caption).foregroundStyle(.secondary)
                    CaptureTranscriptionStatus(item: current)
                }
                if let focus = item.focus {
                    Label(focus.task, systemImage: "timer").font(.caption).foregroundStyle(.secondary)
                }
                Text("CAPTURE")
                    .font(.caption.weight(.semibold)).tracking(1.4).foregroundStyle(CapturePalette.muted)
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .foregroundStyle(CapturePalette.ink)
                .padding(8)
                .background(CapturePalette.card, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("Capture text")
                .frame(height: 180)
                Button(item.done ? "Move back to pending" : "Archive") {
                    guard saveAll() else { return }
                    inbox.toggle(item.id)
                    dismiss()
                }
            }
                .padding()
            }
                .navigationTitle(item.voice == nil ? "Edit capture" : "Voice capture")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if canShareText {
                                Button("Copy text", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = text
                                    showCopied = true
                                }
                                Button("Share text", systemImage: "square.and.arrow.up") {
                                    sharePayload = .text(text)
                                }
                            }
                            if let url = recordingURL {
                                ShareLink(item: url) {
                                    Label("Share recording", systemImage: "waveform")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .disabled(!canShareText && recordingURL == nil)
                        .accessibilityLabel("Copy and share")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if saveAll() { dismiss() }
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .alert("Copied", isPresented: $showCopied) {
                    Button("OK", role: .cancel) { }
                }
                .alert("Couldn't save this capture", isPresented: $showError) {
                    Button("OK", role: .cancel) { }
                } message: {
                    Text("It may have been removed. Your edited text is still here.")
                }
        }
        .sheet(item: $sharePayload) { CaptureShareSheet(payload: $0) }
        .sheet(isPresented: $showReminderSheet) {
            if let current = inbox.items.first(where: { $0.id == item.id }) {
                CaptureReminderSheet(item: current) { reminderID, message in
                    inbox.setReminderID(item.id, reminderID: reminderID)
                    inbox.markSent(item.id, to: "reminders")
                    exportError = nil
                    reminderNotice = message
                }
            }
        }
        .sheet(isPresented: $showEventEditor) {
            CaptureEventEditor(title: trimmedTitle, notes: text, start: eventStart) { saved in
                showEventEditor = false
                if saved {
                    inbox.markSent(item.id, to: "calendar")
                    dismiss()
                }
            }
            .ignoresSafeArea()
        }
        .onAppear { if focusTitle { titleFocused = true } }
        .interactiveDismissDisabled(text != item.text || title != (item.title ?? ""))
        .preferredColorScheme(.dark)
        .tint(FC.brass)
        .onChange(of: inbox.items.first(where: { $0.id == item.id })?.text) { oldValue, newValue in
            if text == oldValue, let newValue { text = newValue }
        }
        .onDisappear { CaptureAudio.shared.stopPlayback() }
    }
}

private struct CaptureSpeechSettings: View {
    @AppStorage("capture.autoTranscribe") private var automatic = true
    @State private var transcriber = CaptureTranscriber.shared
    @State private var library = VoiceLibrary.shared
    @State private var connection = CaptureConnectivity.shared

    var body: some View {
        DisclosureGroup("Transcription & sync") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Automatically transcribe new recordings", isOn: $automatic)
                CaptureLanguagePicker()
                Button("Refresh supported languages") { Task { await transcriber.prepare() } }
                Text("Automatic transcription uses the default language. For recordings in different languages, turn it off and choose the spoken language on each recording before converting. Original audio is kept. Apple speech models run on this device; the first use of a language may require a model download. Mixed-language accuracy can vary.")
                    .font(.caption).foregroundStyle(.secondary)
                if let message = library.errorMessage { Text(message).foregroundStyle(.red).font(.caption) }
                if let message = connection.errorMessage { Text(message).font(.caption) }
            }
            .padding(.top, 8)
        }
        .foregroundStyle(CapturePalette.ink)
        .onChange(of: automatic) { _, enabled in
            if enabled { Task { await transcriber.prepare() } }
        }
    }
}

struct CaptureLanguagePicker: View {
    var itemID: UUID?
    @EnvironmentObject private var inbox: InboxStore
    @AppStorage("capture.language") private var defaultLanguage = Locale.current.identifier
    @State private var transcriber = CaptureTranscriber.shared

    private var languages: [String] { transcriber.supportedLanguages }

    private var selection: Binding<String> {
        Binding {
            inbox.items.first(where: { $0.id == itemID })?.transcriptionLanguage ?? defaultLanguage
        } set: { language in
            if let itemID { inbox.setTranscriptionLanguage(itemID, language: language) }
            else { defaultLanguage = language }
        }
    }

    var body: some View {
        Picker(itemID == nil ? "Default language" : "Spoken language", selection: selection) {
            if !languages.contains(selection.wrappedValue) {
                Text(Locale.current.localizedString(forIdentifier: selection.wrappedValue) ?? selection.wrappedValue)
                    .tag(selection.wrappedValue)
            }
            ForEach(languages, id: \.self) { identifier in
                Text(Locale.current.localizedString(forIdentifier: identifier) ?? identifier).tag(identifier)
            }
        }
        .pickerStyle(.menu)
        .task { await transcriber.loadLanguages() }
        .font(.caption)
        .disabled(itemID != nil && transcriber.activeID == itemID)
    }
}

private struct CaptureTranscriptionStatus: View {
    let item: InboxItem
    @State private var transcriber = CaptureTranscriber.shared
    @State private var confirmRetranscription = false
    @State private var showTranslation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if item.transcriptionState == "processing" {
                ProgressView(transcriber.activeID == item.id ? transcriber.progressMessage : "Transcribing…")
                Button("Cancel transcription") { transcriber.cancel(item.id) }
            } else if item.transcriptionState != "complete" {
                if let error = item.transcriptionError {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
                CaptureLanguagePicker(itemID: item.id)
                Button {
                    Task { await transcriber.retry(item) }
                } label: {
                    Label(item.transcriptionState == "failed" ? "Retry transcription" : "Convert to text",
                          systemImage: "waveform.badge.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .disabled(transcriber.activeID != nil)
                if transcriber.activeID != nil {
                    Text("Another recording is being transcribed. Try this one when it finishes.").font(.caption)
                }
            } else {
                Label("Transcript · editable", systemImage: "text.alignleft").font(.caption)
                Button("Translate", systemImage: "character.bubble") { showTranslation = true }
                CaptureLanguagePicker(itemID: item.id)
                Button("Transcribe again", systemImage: "arrow.clockwise") { confirmRetranscription = true }
                    .disabled(transcriber.activeID != nil)
            }
        }
        .sheet(isPresented: $showTranslation) { CaptureTranslationView(itemID: item.id) }
        .confirmationDialog("Replace the current text with a new transcript?",
                            isPresented: $confirmRetranscription, titleVisibility: .visible) {
            Button("Transcribe again") { Task { await transcriber.retry(item) } }
        } message: {
            Text("The selected language will be used. Your original recording is kept.")
        }
    }
}

#Preview {
    QuickCaptureView()
        .environmentObject(InboxStore.shared)
        .environmentObject(TodayStore())
        .environmentObject(ShutdownStore())
}
