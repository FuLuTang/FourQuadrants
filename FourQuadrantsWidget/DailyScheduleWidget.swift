import SwiftUI
import WidgetKit

struct DailyScheduleWidget: Widget {
    let kind = "FourQuadrantsScheduleWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SnapshotTimelineProvider()) { entry in
            DailyScheduleView(entry: entry)
        }
        .configurationDisplayName("widget_schedule_display_name")
        .description("widget_schedule_description")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct DailyScheduleView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: SnapshotEntry

    private var accented: Bool { renderingMode == .accented }
    private var current: WidgetSnapshot.ScheduleItem? { entry.snapshot.currentSchedule(at: entry.date) }
    private var upcoming: [WidgetSnapshot.ScheduleItem] {
        Array(entry.snapshot.upcomingSchedule(at: entry.date).prefix(family == .systemSmall ? 2 : 4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("widget_today_schedule")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if let current {
                CurrentScheduleRow(item: current, accented: accented)
            }

            if current == nil && upcoming.isEmpty {
                Label("widget_schedule_empty", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(upcoming) { item in
                UpcomingScheduleRow(item: item, accented: accented)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(FourQuadrantsWidgetDeepLink.today)
    }
}

private struct CurrentScheduleRow: View {
    let item: WidgetSnapshot.ScheduleItem
    let accented: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accented ? Color.primary : item.color)
                .frame(width: 3)
                .widgetAccentable()

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(item.startAt...item.endAt)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ProgressView(timerInterval: item.startAt...item.endAt, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .tint(accented ? Color.primary : item.color)
            }
        }
    }
}

private struct UpcomingScheduleRow: View {
    let item: WidgetSnapshot.ScheduleItem
    let accented: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(item.startAt, style: .time)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Circle()
                .fill(accented ? Color.primary : item.color)
                .frame(width: 6, height: 6)
            Text(item.title)
                .font(.caption)
                .lineLimit(1)
        }
    }
}

#Preview(as: .systemSmall) {
    DailyScheduleWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview(as: .systemMedium) {
    DailyScheduleWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}
