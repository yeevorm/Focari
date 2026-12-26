//
//  TopThreeWidget.swift
//  FocariWidgets
//

import WidgetKit
import SwiftUI

/// Today's unfinished Top 3, written by the app's TodayWidgetBridge into the shared App Group.
struct TopThreeEntry: TimelineEntry {
    let date: Date
    let open: [String]
    let doneCount: Int

    var hasPlan: Bool { !open.isEmpty || doneCount > 0 }

    static let sample = TopThreeEntry(date: .now,
                                      open: ["Draft the investor update", "Review the Watch build"],
                                      doneCount: 1)
}

struct TopThreeProvider: TimelineProvider {
    // Must match TodayWidgetBridge in the iOS app.
    private static let suiteName = "group.com.example.focari"

    func placeholder(in context: Context) -> TopThreeEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (TopThreeEntry) -> Void) {
        completion(context.isPreview ? .sample : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TopThreeEntry>) -> Void) {
        // The app reloads this timeline whenever Top 3 changes; midnight starts a new day.
        let midnight = Calendar.current.date(byAdding: .day, value: 1,
                                             to: Calendar.current.startOfDay(for: .now)) ?? .now.addingTimeInterval(3600)
        completion(Timeline(entries: [current()], policy: .after(midnight)))
    }

    private func current() -> TopThreeEntry {
        let defaults = UserDefaults(suiteName: Self.suiteName)
        let open = defaults?.stringArray(forKey: "widget.top3.open") ?? []
        // On a new day before the app is opened, unfinished tasks carry over but finished ones don't.
        let day = defaults?.double(forKey: "widget.top3.day") ?? 0
        let isToday = day == Calendar.current.startOfDay(for: .now).timeIntervalSince1970
        return TopThreeEntry(date: .now,
                             open: open,
                             doneCount: isToday ? (defaults?.integer(forKey: "widget.top3.doneCount") ?? 0) : 0)
    }
}

// Mirrors FC in the iOS app; the extension doesn't link the app's theme file.
// Dark mode swaps to an ink card so a bright paper card doesn't glare on a dark Home Screen.
private enum TopThreeStyle {
    static let paper = Color(red: 0.957, green: 0.945, blue: 0.910)
    static let ink   = Color(red: 0.086, green: 0.075, blue: 0.055)
    static let brass = Color(red: 0.60, green: 0.47, blue: 0.20)
    // Lifted brass keeps the header readable on the ink card.
    static let brassOnInk = Color(red: 0.80, green: 0.66, blue: 0.36)

    static func background(_ scheme: ColorScheme) -> Color { scheme == .dark ? ink : paper }
    static func text(_ scheme: ColorScheme) -> Color { scheme == .dark ? paper : ink }
    static func accent(_ scheme: ColorScheme) -> Color { scheme == .dark ? brassOnInk : brass }
}

private struct TopThreeBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View { TopThreeStyle.background(colorScheme) }
}

struct TopThreeWidgetView: View {
    let entry: TopThreeEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var colorScheme

    private var fullColor: Bool { renderingMode == .fullColor }
    private var ink: Color { fullColor ? TopThreeStyle.text(colorScheme) : .primary }
    private var brass: Color { fullColor ? TopThreeStyle.accent(colorScheme) : .primary }

    var body: some View {
        content
            .widgetURL(URL(string: "focari-dev://today"))
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryInline:
            if let first = entry.open.first {
                Label(first, systemImage: "circle")
            } else {
                Label(entry.hasPlan ? "Top 3 done" : "Set today's Top 3", systemImage: "checkmark.circle")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(header)
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                if entry.open.isEmpty {
                    Text(emptyMessage).font(.headline)
                } else {
                    ForEach(Array(entry.open.prefix(2).enumerated()), id: \.offset) { _, task in
                        Text("◦ " + task).font(.caption).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 8 : 10) {
            Text(header)
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(brass)
                .widgetAccentable()
            if entry.open.isEmpty {
                Spacer(minLength: 0)
                Text(emptyMessage)
                    .font(.system(size: 17, weight: .medium, design: .serif))
                    .foregroundStyle(ink)
                Spacer(minLength: 0)
            } else {
                ForEach(Array(entry.open.prefix(3).enumerated()), id: \.offset) { _, task in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "circle")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(brass)
                            .widgetAccentable()
                        Text(task)
                            .font(.system(size: family == .systemSmall ? 14 : 15, weight: .medium))
                            .foregroundStyle(ink)
                            .lineLimit(family == .systemSmall ? 2 : 1)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: String {
        guard !entry.open.isEmpty else { return "TOP 3" }
        return "TOP 3 · \(entry.open.count) LEFT"
    }

    private var emptyMessage: String {
        entry.hasPlan ? "All three done." : "Set today's Top 3."
    }
}

struct TopThreeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TopThree", provider: TopThreeProvider()) { entry in
            TopThreeWidgetView(entry: entry)
                .containerBackground(for: .widget) { TopThreeBackground() }
        }
        .configurationDisplayName("Top 3")
        .description("Today's unfinished Top 3 tasks.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

#Preview(as: .systemSmall) {
    TopThreeWidget()
} timeline: {
    TopThreeEntry.sample
    TopThreeEntry(date: .now, open: [], doneCount: 3)
}

#Preview(as: .systemMedium) {
    TopThreeWidget()
} timeline: {
    TopThreeEntry.sample
}

#Preview(as: .accessoryRectangular) {
    TopThreeWidget()
} timeline: {
    TopThreeEntry.sample
}
