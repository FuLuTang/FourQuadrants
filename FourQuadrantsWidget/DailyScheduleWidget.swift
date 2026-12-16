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
    private var upcoming: [WidgetSnapshot.ScheduleItem] { entry.snapshot.upcomingSchedule(at: entry.date) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("widget_today_schedule")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if current == nil && upcoming.isEmpty {
                Label("widget_schedule_empty", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if family == .systemSmall {
                smallContent
            } else {
                mediumContent
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(FourQuadrantsWidgetDeepLink.today)
    }

    private var smallContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let current {
                FocusScheduleRow(item: current, isInProgress: true, accented: accented)
            }
            ForEach(upcoming.prefix(2)) { item in
                UpcomingScheduleRow(item: item, accented: accented)
            }
        }
    }

    private var mediumContent: some View {
        HStack(alignment: .top, spacing: 12) {
            focusColumn
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(remainingUpcoming.prefix(3)) { item in
                    UpcomingScheduleRow(item: item, accented: accented)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The schedule in progress, or the next one when nothing is in progress.
    @ViewBuilder
    private var focusColumn: some View {
        if let current {
            FocusScheduleRow(item: current, isInProgress: true, accented: accented)
        } else if let next = upcoming.first {
            FocusScheduleRow(item: next, isInProgress: false, accented: accented)
        }
    }

    private var remainingUpcoming: ArraySlice<WidgetSnapshot.ScheduleItem> {
        current == nil ? upcoming.dropFirst() : upcoming[...]
    }
}

private struct FocusScheduleRow: View {
    let item: WidgetSnapshot.ScheduleItem
    let isInProgress: Bool
    let accented: Bool

    private var tint: Color { accented ? .primary : item.color }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(tint)
                .frame(width: 3)
                .widgetAccentable()

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(item.startAt...item.endAt)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if isInProgress {
                    ProgressView(timerInterval: item.startAt...item.endAt, countsDown: false) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(tint)
                    .padding(.top, 2)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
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
