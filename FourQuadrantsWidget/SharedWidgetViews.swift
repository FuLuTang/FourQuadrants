import AppIntents
import SwiftUI
import WidgetKit

enum FourQuadrantsWidgetDeepLink {
    static func task(id: String) -> URL { URL(string: "fourquadrants://task/\(id)")! }
    static func quadrant(key: String) -> URL { URL(string: "fourquadrants://quadrant/\(key)")! }
    static let today = URL(string: "fourquadrants://today")!
}

extension WidgetFamily {
    /// Task rows that fit in a quadrant or recommendation widget of this size.
    var taskRowLimit: Int {
        switch self {
        case .systemLarge: 8
        case .systemMedium: 4
        default: 3
        }
    }
}

struct WidgetTaskList: View {
    let tasks: [WidgetSnapshot.Task]
    let limit: Int
    let compact: Bool
    let accented: Bool
    let referenceDate: Date

    private var visibleTasks: [WidgetSnapshot.Task] {
        Array(tasks.filter { $0.isVisible(at: referenceDate) }.prefix(limit))
    }

    var body: some View {
        if visibleTasks.isEmpty {
            Label("widget_no_open_tasks", systemImage: "checkmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(visibleTasks) { task in
                    WidgetTaskRow(task: task, compact: compact, accented: accented, referenceDate: referenceDate)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct WidgetTaskRow: View {
    let task: WidgetSnapshot.Task
    let compact: Bool
    let accented: Bool
    let referenceDate: Date

    private var categoryColor: Color { Color(hex: task.colorHex) }

    var body: some View {
        HStack(spacing: 6) {
            Button(intent: CompleteWidgetTaskIntent(taskID: task.id)) {
                Image(systemName: task.isCompleted == true ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(task.isCompleted == true ? .green : (accented ? Color.primary : Color.gray.opacity(0.7)))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(task.isCompleted == true ? "widget_undo_completion" : "widget_complete_task"))
            .accessibilityValue(Text(task.title))

            Link(destination: FourQuadrantsWidgetDeepLink.task(id: task.id)) {
                HStack(spacing: 7) {
                    Text(task.title)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(accented ? Color.primary.opacity(0.08) : categoryColor.opacity(0.10))
                        }
                    dueIndicator
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var dueIndicator: some View {
        if let dueDate = task.dueDate, !compact {
            WidgetRelativeDueBadge(dueDate: dueDate, referenceDate: referenceDate, accented: accented, dueLabel: task.dueLabel)
        } else if task.hasDueDate == true {
            Image(systemName: task.isOverdue ? "bell.fill" : "clock")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accented ? Color.primary : (task.isOverdue ? .red : .blue))
                .widgetAccentable()
                .frame(width: 16)
                .accessibilityLabel(Text(task.dueLabel))
        }
    }
}

private struct WidgetRelativeDueBadge: View {
    @Environment(\.calendar) private var calendar

    let dueDate: Date
    let referenceDate: Date
    let accented: Bool
    let dueLabel: String

    private var dayOffset: Int {
        calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: referenceDate),
            to: calendar.startOfDay(for: dueDate)
        ).day ?? 0
    }

    private var label: String {
        switch dayOffset {
        case 0:
            String(localized: "widget_due_today")
        case 1:
            String(localized: "widget_due_in_one_day")
        case let days where days > 1:
            String.localizedStringWithFormat(String(localized: "widget_due_in_days"), days)
        case -1:
            String(localized: "widget_due_one_day_late")
        default:
            String.localizedStringWithFormat(String(localized: "widget_due_days_late"), -dayOffset)
        }
    }

    var body: some View {
        let tint: Color = accented ? .primary : (dayOffset < 0 ? .red : .blue)

        Text(label)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(tint)
            .widgetAccentable()
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(accented ? 0.12 : 0.14), in: Capsule())
            .accessibilityLabel(Text("\(label), \(dueLabel)"))
    }
}
