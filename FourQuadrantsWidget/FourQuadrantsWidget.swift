import AppIntents
import SwiftUI
import WidgetKit

enum FourQuadrantsWidgetMode: String, AppEnum {
    case quadrantTasks
    case smartRecommendations
    // Values written by earlier builds. They still decode and show the closest current content.
    case todayFocus
    case quadrantOverview

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "widget_parameter_content"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .quadrantTasks: "widget_mode_quadrant_tasks",
        .smartRecommendations: "widget_smart_recommendations",
        .todayFocus: "widget_smart_recommendations",
        .quadrantOverview: "widget_mode_quadrant_tasks"
    ]

    // AppEnum builds the configuration picker from allCases, so legacy values stay decodable but are not offered.
    static var allCases: [Self] { [.quadrantTasks, .smartRecommendations] }

    var showsQuadrant: Bool {
        switch self {
        case .quadrantTasks, .quadrantOverview: true
        case .smartRecommendations, .todayFocus: false
        }
    }
}

enum FourQuadrantsWidgetQuadrant: String, AppEnum {
    case importantAndUrgent = "important_urgent"
    case importantButNotUrgent = "important_not_urgent"
    case urgentButNotImportant = "urgent_not_important"
    case notImportantAndNotUrgent = "not_important_not_urgent"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "widget_parameter_quadrant"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .importantAndUrgent: "widget_quadrant_important_urgent",
        .importantButNotUrgent: "widget_quadrant_important_not_urgent",
        .urgentButNotImportant: "widget_quadrant_urgent_not_important",
        .notImportantAndNotUrgent: "widget_quadrant_not_important_not_urgent"
    ]
}

struct FourQuadrantsWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "widget_configuration_title"
    static var description = IntentDescription("widget_configuration_description")

    @Parameter(title: "widget_parameter_content", default: .quadrantTasks)
    var mode: FourQuadrantsWidgetMode

    @Parameter(title: "widget_parameter_quadrant", default: .importantAndUrgent)
    var quadrant: FourQuadrantsWidgetQuadrant

    static var parameterSummary: some ParameterSummary {
        Switch(\.$mode) {
            Case(.quadrantTasks) {
                Summary("\(\.$mode), \(\.$quadrant)")
            }
            Case(.quadrantOverview) {
                Summary("\(\.$mode), \(\.$quadrant)")
            }
            DefaultCase() {
                Summary("\(\.$mode)")
            }
        }
    }
}

struct FourQuadrantsWidgetEntry: TimelineEntry {
    let date: Date
    let mode: FourQuadrantsWidgetMode
    let quadrant: FourQuadrantsWidgetQuadrant
    let snapshot: WidgetSnapshot
}

struct FourQuadrantsWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FourQuadrantsWidgetEntry {
        FourQuadrantsWidgetEntry(date: .now, mode: .quadrantTasks, quadrant: .importantAndUrgent, snapshot: .sample)
    }

    func snapshot(for configuration: FourQuadrantsWidgetConfiguration, in context: Context) async -> FourQuadrantsWidgetEntry {
        FourQuadrantsWidgetEntry(date: .now, mode: configuration.mode, quadrant: configuration.quadrant, snapshot: WidgetSnapshotStore.read())
    }

    func timeline(for configuration: FourQuadrantsWidgetConfiguration, in context: Context) async -> Timeline<FourQuadrantsWidgetEntry> {
        let snapshot = WidgetSnapshotStore.read()
        return SnapshotTimeline.make(for: snapshot) { date in
            FourQuadrantsWidgetEntry(date: date, mode: configuration.mode, quadrant: configuration.quadrant, snapshot: snapshot)
        }
    }
}

struct FourQuadrantsWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: FourQuadrantsWidgetEntry

    private var accented: Bool { renderingMode == .accented }

    private var selectedQuadrant: WidgetSnapshot.Quadrant? {
        entry.snapshot.quadrants.first { $0.key == entry.quadrant.rawValue }
    }

    var body: some View {
        Group {
            if entry.mode.showsQuadrant {
                QuadrantTasksView(quadrant: selectedQuadrant, family: family, accented: accented, referenceDate: entry.date)
            } else {
                RecommendedTasksView(tasks: entry.snapshot.recommendedTasks, totalCount: entry.snapshot.openCount, family: family, accented: accented, referenceDate: entry.date)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(entry.mode.showsQuadrant ? FourQuadrantsWidgetDeepLink.quadrant(key: entry.quadrant.rawValue) : FourQuadrantsWidgetDeepLink.today)
    }
}

private struct QuadrantTasksView: View {
    let quadrant: WidgetSnapshot.Quadrant?
    let family: WidgetFamily
    let accented: Bool
    let referenceDate: Date

    private var tint: Color { accented ? .primary : (quadrant?.color ?? .blue) }
    private var title: String { quadrant?.title ?? String(localized: "widget_parameter_quadrant") }
    private var count: String { "\(quadrant?.count ?? 0)" }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallLayout
            case .systemLarge:
                largeLayout
            default:
                mediumLayout
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var smallLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 8, height: 8)
                    .widgetAccentable()
                QuadrantWidgetTitle(title: title, key: quadrant?.key, font: .caption)
                    .lineLimit(1)
                    .widgetAccentable()
                Spacer(minLength: 0)
                Text(count)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            taskList(compact: true)
        }
    }

    private var mediumLayout: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                iconBadge(diameter: 30, symbolSize: 17)
                Spacer(minLength: 0)
                Text(count)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                QuadrantWidgetTitle(title: title, key: quadrant?.key, font: .caption2)
                    .foregroundStyle(tint)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .widgetAccentable()
            }
            .frame(width: 68)
            .frame(maxHeight: .infinity, alignment: .leading)

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1)
                .padding(.vertical, 2)

            taskList(compact: false)
        }
    }

    private var largeLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                iconBadge(diameter: 24, symbolSize: 13)
                QuadrantWidgetTitle(title: title, key: quadrant?.key, font: .subheadline)
                    .lineLimit(1)
                    .widgetAccentable()
                Spacer(minLength: 0)
                Text(count)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
            }
            taskList(compact: false)
        }
    }

    private func iconBadge(diameter: CGFloat, symbolSize: CGFloat) -> some View {
        Image(systemName: quadrantIcon)
            .font(.system(size: symbolSize, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: diameter, height: diameter)
            .background(tint.opacity(0.14), in: Circle())
            .widgetAccentable()
    }

    private func taskList(compact: Bool) -> some View {
        WidgetTaskList(
            tasks: quadrant?.tasks ?? [],
            limit: family.taskRowLimit,
            compact: compact,
            accented: accented,
            referenceDate: referenceDate
        )
    }

    private var quadrantIcon: String {
        switch quadrant?.key {
        case "important_urgent": "exclamationmark.triangle.fill"
        case "important_not_urgent": "clock.fill"
        case "urgent_not_important": "bolt.fill"
        default: "leaf.fill"
        }
    }
}

private struct RecommendedTasksView: View {
    let tasks: [WidgetSnapshot.Task]
    let totalCount: Int
    let family: WidgetFamily
    let accented: Bool
    let referenceDate: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("widget_smart_recommendations", systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .widgetAccentable()
                Spacer(minLength: 0)
                Text("\(totalCount)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            WidgetTaskList(
                tasks: tasks,
                limit: family.taskRowLimit,
                compact: family == .systemSmall,
                accented: accented,
                referenceDate: referenceDate
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct QuadrantWidgetTitle: View {
    let title: String
    let key: String?
    let font: Font

    var body: some View {
        Text(styledTitle)
            .font(font)
            .fontWeight(titleWeight)
    }

    private var titleWeight: Font.Weight? {
        switch key {
        case "important_not_urgent", "urgent_not_important": .bold
        case "not_important_not_urgent": .regular
        default: nil
        }
    }

    private var styledTitle: AttributedString {
        var result = AttributedString(title)

        if key == "important_urgent", let ampersand = result.range(of: "&") {
            let important = result.startIndex..<ampersand.lowerBound
            let urgent = ampersand.upperBound..<result.endIndex
            result[important].inlinePresentationIntent = .stronglyEmphasized
            result[urgent].inlinePresentationIntent = .stronglyEmphasized
        }

        guard key == "not_important_not_urgent",
              let firstMarker = result.range(of: "✗"),
              let secondMarker = result[firstMarker.upperBound...].range(of: "✗")
        else { return result }

        result[firstMarker.upperBound..<secondMarker.lowerBound].strikethroughStyle = .single
        result[secondMarker.upperBound..<result.endIndex].strikethroughStyle = .single
        return result
    }
}

struct FourQuadrantsWidget: Widget {
    let kind = "FourQuadrantsWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: FourQuadrantsWidgetConfiguration.self, provider: FourQuadrantsWidgetProvider()) { entry in
            FourQuadrantsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("widget_display_name")
        .description("widget_description")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#Preview(as: .systemSmall) {
    FourQuadrantsWidget()
} timeline: {
    FourQuadrantsWidgetEntry(date: .now, mode: .quadrantTasks, quadrant: .importantAndUrgent, snapshot: .sample)
}

#Preview(as: .systemMedium) {
    FourQuadrantsWidget()
} timeline: {
    FourQuadrantsWidgetEntry(date: .now, mode: .quadrantTasks, quadrant: .importantAndUrgent, snapshot: .sample)
}

#Preview(as: .systemLarge) {
    FourQuadrantsWidget()
} timeline: {
    FourQuadrantsWidgetEntry(date: .now, mode: .quadrantTasks, quadrant: .importantAndUrgent, snapshot: .sample)
}

#Preview("Recommended small", as: .systemSmall) {
    FourQuadrantsWidget()
} timeline: {
    FourQuadrantsWidgetEntry(date: .now, mode: .smartRecommendations, quadrant: .importantAndUrgent, snapshot: .sample)
}

#Preview("Recommended medium", as: .systemMedium) {
    FourQuadrantsWidget()
} timeline: {
    FourQuadrantsWidgetEntry(date: .now, mode: .smartRecommendations, quadrant: .importantAndUrgent, snapshot: .sample)
}
