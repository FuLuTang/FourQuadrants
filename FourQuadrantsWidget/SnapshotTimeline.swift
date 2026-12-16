import SwiftUI
import WidgetKit

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

/// Timeline policy shared by every widget in the extension.
enum SnapshotTimeline {
    private static let refreshInterval: TimeInterval = 15 * 60

    /// Builds entries at `now` and at every moment the displayed content can change.
    static func make<Entry: TimelineEntry>(
        for snapshot: WidgetSnapshot,
        now: Date = .now,
        makeEntry: (Date) -> Entry
    ) -> Timeline<Entry> {
        let dates = [now] + changeDates(for: snapshot, after: now)
        return Timeline(entries: dates.map(makeEntry), policy: .after(refreshDate(after: now)))
    }

    private static func changeDates(for snapshot: WidgetSnapshot, after now: Date) -> [Date] {
        let completionEnds = (snapshot.recommendedTasks + snapshot.quadrants.flatMap(\.tasks))
            .compactMap(\.completedAt)
            .map { $0.addingTimeInterval(TaskStore.completionVisibilityDuration) }
        let scheduleBounds = snapshot.dailyTasks.flatMap { [$0.startAt, $0.endAt] }
        let nextMidnight = Calendar.current.dateInterval(of: .day, for: now)?.end
        let candidates = completionEnds + scheduleBounds + [nextMidnight].compactMap { $0 }
        return Array(Set(candidates.filter { $0 > now })).sorted()
    }

    private static func refreshDate(after now: Date) -> Date {
        let nextHour = Calendar.current.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(refreshInterval)
        return min(now.addingTimeInterval(refreshInterval), nextHour)
    }
}

/// Serves the snapshot to widgets without a configuration.
struct SnapshotTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: .now, snapshot: WidgetSnapshotStore.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.read()
        completion(SnapshotTimeline.make(for: snapshot) { SnapshotEntry(date: $0, snapshot: snapshot) })
    }
}
