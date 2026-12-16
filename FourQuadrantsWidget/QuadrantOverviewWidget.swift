import SwiftUI
import WidgetKit

struct QuadrantOverviewWidget: Widget {
    let kind = "FourQuadrantsOverviewWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SnapshotTimelineProvider()) { entry in
            QuadrantOverviewView(entry: entry)
        }
        .configurationDisplayName("widget_overview_display_name")
        .description("widget_overview_description")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct QuadrantOverviewView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: SnapshotEntry

    private var taskLimit: Int { family == .systemLarge ? 6 : 1 }

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow {
                cell(.importantAndUrgent)
                cell(.importantButNotUrgent)
            }
            GridRow {
                cell(.urgentButNotImportant)
                cell(.notImportantAndNotUrgent)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private func cell(_ quadrant: FourQuadrantsWidgetQuadrant) -> some View {
        let snapshotQuadrant = entry.snapshot.quadrants.first { $0.key == quadrant.rawValue }
        let tasks = (snapshotQuadrant?.tasks ?? []).filter(\.isOpen).prefix(taskLimit)
        let tint = renderingMode == .accented ? Color.primary : (snapshotQuadrant?.color ?? .secondary)

        return Link(destination: FourQuadrantsWidgetDeepLink.quadrant(key: quadrant.rawValue)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(tint)
                        .frame(width: 8, height: 8)
                    Text(snapshotQuadrant?.title ?? "")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(snapshotQuadrant?.count ?? 0)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if tasks.isEmpty {
                    Text("widget_overview_empty")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    VStack(alignment: .leading, spacing: WidgetMetrics.rowSpacing) {
                        ForEach(tasks) { task in
                            Text(task.title)
                                .font(.caption)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(8)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

#Preview(as: .systemMedium) {
    QuadrantOverviewWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview(as: .systemLarge) {
    QuadrantOverviewWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}
