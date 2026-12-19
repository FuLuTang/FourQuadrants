import SwiftUI
import WidgetKit

struct LockScreenWidget: Widget {
    let kind = "FourQuadrantsLockScreenWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SnapshotTimelineProvider()) { entry in
            LockScreenWidgetView(entry: entry)
        }
        .configurationDisplayName("widget_lock_display_name")
        .description("widget_lock_description")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct LockScreenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    private static let scheduleLeadTime: TimeInterval = 2 * 60 * 60

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                circular
            case .accessoryRectangular:
                rectangular
            default:
                inline
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 2) {
                Image(systemName: "square.grid.2x2")
                    .font(.caption2)
                Text("\(entry.snapshot.openCount)")
                    .font(.system(.title3, design: .rounded).weight(.bold))
            }
            .widgetAccentable()
        }
    }

    @ViewBuilder
    private var rectangular: some View {
        if let schedule = nearSchedule {
            VStack(alignment: .leading, spacing: 2) {
                Text(schedule.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(schedule.startAt...schedule.endAt)
                    .font(.caption)
            }
            .widgetAccentable()
        } else if let task = nextRecommendedTask {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(task.dueLabel)
                    .font(.caption)
                    .lineLimit(1)
                if remainingCount > 0 {
                    Text(String.localizedStringWithFormat(String(localized: "widget_more_tasks"), remainingCount))
                        .font(.caption)
                }
            }
            .widgetAccentable()
        } else {
            Label("widget_no_open_tasks", systemImage: "checkmark.circle")
                .font(.caption)
        }
    }

    @ViewBuilder
    private var inline: some View {
        if let schedule = entry.snapshot.currentSchedule(at: entry.date) ?? entry.snapshot.upcomingSchedule(at: entry.date).first {
            Text("\(schedule.startAt, style: .time) \(schedule.title)")
        } else {
            Text(String.localizedStringWithFormat(NSLocalizedString("widget_todo_count", comment: ""), entry.snapshot.openCount))
        }
    }

    /// The schedule in progress, or the next one if it starts within the lead time.
    private var nearSchedule: WidgetSnapshot.ScheduleItem? {
        let date = entry.date
        guard let schedule = entry.snapshot.currentSchedule(at: date) ?? entry.snapshot.upcomingSchedule(at: date).first,
              schedule.startAt <= date.addingTimeInterval(Self.scheduleLeadTime) else { return nil }
        return schedule
    }

    private var nextRecommendedTask: WidgetSnapshot.Task? {
        entry.snapshot.recommendedTasks.first(where: \.isOpen)
    }

    private var remainingCount: Int {
        max(entry.snapshot.openCount - 1, 0)
    }
}

#Preview(as: .accessoryCircular) {
    LockScreenWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview(as: .accessoryRectangular) {
    LockScreenWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview(as: .accessoryInline) {
    LockScreenWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}
