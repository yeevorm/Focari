//
//  QuickCaptureWidget.swift
//  FocariWatchWidgets
//

import WidgetKit
import SwiftUI

/// A static complication: it shows no data, it only takes the user to the Capture page.
/// Recording never starts from the tap itself — the Capture page asks for a second, deliberate action.
struct QuickCaptureProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickCaptureEntry { QuickCaptureEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (QuickCaptureEntry) -> Void) {
        completion(QuickCaptureEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickCaptureEntry>) -> Void) {
        completion(Timeline(entries: [QuickCaptureEntry(date: .now)], policy: .never))
    }
}

struct QuickCaptureEntry: TimelineEntry {
    let date: Date
}

// Keep the extension's palette independent of the iOS-only theme.
private enum CaptureWidgetStyle {
    static let paper = Color(red: 0.957, green: 0.945, blue: 0.910)
    static let brass = Color(red: 0.60, green: 0.47, blue: 0.20)
}

/// An outlined note card keeps the capture symbol recognizable even on tinted faces.
private struct CaptureCardMark: View {
    let accent: Color
    let ink: Color

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)

            ZStack {
                RoundedRectangle(cornerRadius: side * 0.19)
                    .strokeBorder(accent.opacity(0.75), lineWidth: 1.2)
                    .frame(width: side * 0.70, height: side * 0.82)
                    .rotationEffect(.degrees(-9))
                    .widgetAccentable()

                Image(systemName: "mic.fill")
                    .font(.system(size: side * 0.46, weight: .medium))
                    .foregroundStyle(ink)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityHidden(true)
    }
}

struct QuickCaptureWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var accent: Color {
        renderingMode == .fullColor ? CaptureWidgetStyle.brass : .primary
    }

    // The fixed paper white doesn't dim on its own, so step down to a system style in Always On.
    private var ink: Color {
        isLuminanceReduced ? .secondary : CaptureWidgetStyle.paper
    }

    var body: some View {
        content
            // Must match the URL handled in the Watch app's ContentView.
            .widgetURL(URL(string: "focari-dev://capture"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Focari, Quick Capture")
            .accessibilityHint("Opens the Capture page to record a thought.")
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCorner:
            // The corner slot is too small for the card outline; a bare glyph reads better at a glance.
            Image(systemName: "mic.fill")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(accent)
                .widgetAccentable()
                .widgetLabel {
                    Text("Focari")
                        .font(.system(.caption, design: .serif, weight: .semibold))
                }
        case .accessoryInline:
            Label("Focari · Capture", systemImage: "mic.fill")
        case .accessoryRectangular:
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(accent)
                    .frame(width: 2)
                    .padding(.vertical, 5)
                    .widgetAccentable()

                VStack(alignment: .leading, spacing: 2) {
                    Text("Focari")
                        .font(.system(.title2, design: .serif, weight: .medium))
                        .foregroundStyle(ink)
                    Text("Quick Capture")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)

                Spacer(minLength: 0)

                CaptureCardMark(accent: accent, ink: ink)
                    .frame(width: 34, height: 40)
            }
        default:
            ZStack {
                AccessoryWidgetBackground()
                CaptureCardMark(accent: accent, ink: ink)
                    .padding(5)
            }
        }
    }
}

struct QuickCaptureWidget: Widget {
    let kind = "QuickCapture"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: QuickCaptureProvider()) { _ in
            QuickCaptureWidgetView()
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Quick Capture")
        .description("Open Focari's Capture page to record a thought.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

#Preview(as: .accessoryCircular) {
    QuickCaptureWidget()
} timeline: {
    QuickCaptureEntry(date: .now)
}

#Preview(as: .accessoryRectangular) {
    QuickCaptureWidget()
} timeline: {
    QuickCaptureEntry(date: .now)
}

#Preview(as: .accessoryCorner) {
    QuickCaptureWidget()
} timeline: {
    QuickCaptureEntry(date: .now)
}

#Preview(as: .accessoryInline) {
    QuickCaptureWidget()
} timeline: {
    QuickCaptureEntry(date: .now)
}
