import Foundation
import WidgetKit

/// Publishes today's unfinished Top 3 to the Home/Lock Screen widget.
///
/// Only a small derived snapshot goes to the shared App Group; TodayStore keeps
/// its own storage, so no existing data has to migrate. The widget reads these
/// keys in FocariWidgets/TopThreeWidget.swift — keep both sides in sync.
enum TodayWidgetBridge {
    static let suiteName = "group.com.example.focari"
    static let kind = "TopThree"
    private static let kOpen = "widget.top3.open"
    private static let kDone = "widget.top3.doneCount"
    private static let kDay = "widget.top3.day"

    static func publish(_ top3: [TodoItem]) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        let planned = top3.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let open = planned.filter { !$0.done }.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let doneCount = planned.count - open.count
        // TodayStore saves on every edit (e.g. North Star typing); only reload when the widget's view changes.
        let day = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        if defaults.stringArray(forKey: kOpen) == open, defaults.object(forKey: kDone) as? Int == doneCount,
           defaults.double(forKey: kDay) == day { return }
        defaults.set(open, forKey: kOpen)
        defaults.set(doneCount, forKey: kDone)
        defaults.set(day, forKey: kDay)
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}
