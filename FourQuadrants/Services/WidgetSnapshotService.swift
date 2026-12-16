import Foundation
import SwiftData
#if os(iOS)
import WidgetKit
#endif

private struct WidgetSnapshotPayload: Codable {
    struct Task: Codable {
        let id: String
        let title: String
        let dueLabel: String
        let quadrant: String
        let colorHex: String
        let isOverdue: Bool
        let hasDueDate: Bool
        let dueDate: Date?
        let isCompleted: Bool
        let completedAt: Date?
    }

    struct Quadrant: Codable {
        let key: String
        let title: String
        let count: Int
        let colorHex: String
        let tasks: [Task]
    }

    struct ScheduleItem: Codable {
        let id: String
        let title: String
        let startAt: Date
        let endAt: Date
        let colorHex: String
    }

    let generatedAt: Date
    let openCount: Int
    let recommendedTasks: [Task]
    let quadrants: [Quadrant]
    let dailyTasks: [ScheduleItem]
}

enum WidgetSnapshotService {
    private static let filename = "widget-snapshot.json"
    private static let maxWidgetTasks = 8
    private static let maxScheduleItems = 6
    private static let defaultScheduleColorHex = "#5E81F4"
    private static let appGroup: String = {
        #if DEBUG
        "group.fulu.FourQuadrants.dev"
        #else
        "group.fulu.FourQuadrants"
        #endif
    }()

    @MainActor
    static func write(context: ModelContext) {
        #if os(iOS)
        guard let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return }
        let now = Date.now
        let tasks = (try? context.fetch(FetchDescriptor<QuadrantTask>())) ?? []
        let openTasks = tasks.filter { !$0.isCompleted }
        let visibleTasks = tasks.filter { task in
            !task.isCompleted || now.timeIntervalSince(task.completedAt ?? .distantPast) <= TaskStore.completionVisibilityDuration
        }
        let sorted = TaskOrdering.recommended(visibleTasks, limit: maxWidgetTasks)
        let counts = Dictionary(grouping: openTasks, by: { $0.category }).mapValues(\.count)
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none

        func taskSnapshot(_ task: QuadrantTask) -> WidgetSnapshotPayload.Task {
            WidgetSnapshotPayload.Task(
                id: task.id.uuidString,
                title: task.title,
                dueLabel: task.displayDueDate.map { formatter.string(from: $0) } ?? String(localized: "widget_no_due_date"),
                quadrant: quadrant(for: task).rawValue,
                colorHex: color(for: quadrant(for: task)),
                isOverdue: task.isOverdue,
                hasDueDate: task.displayDueDate != nil,
                dueDate: task.displayDueDate,
                isCompleted: task.isCompleted,
                completedAt: task.completedAt
            )
        }

        let quadrants = [
            makeQuadrant(.importantAndUrgent, title: "category_important_urgent", tasks: visibleTasks, counts: counts, transform: taskSnapshot),
            makeQuadrant(.importantButNotUrgent, title: "category_important_not_urgent", tasks: visibleTasks, counts: counts, transform: taskSnapshot),
            makeQuadrant(.urgentButNotImportant, title: "category_urgent_not_important", tasks: visibleTasks, counts: counts, transform: taskSnapshot),
            makeQuadrant(.notImportantAndNotUrgent, title: "category_not_important_not_urgent", tasks: visibleTasks, counts: counts, transform: taskSnapshot)
        ]
        let snapshot = WidgetSnapshotPayload(
            generatedAt: now,
            openCount: openTasks.count,
            recommendedTasks: sorted.map(taskSnapshot),
            quadrants: quadrants,
            dailyTasks: todaySchedule(context: context, now: now)
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: directory.appendingPathComponent(filename), options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static func sortTasksForWidget(_ tasks: [QuadrantTask]) -> [QuadrantTask] {
        TaskOrdering.sorted(tasks, by: .intelligence)
    }

    /// Today's unfinished schedule items that have not ended yet, earliest first.
    private static func todaySchedule(context: ModelContext, now: Date) -> [WidgetSnapshotPayload.ScheduleItem] {
        guard let today = Calendar.current.dateInterval(of: .day, for: now) else { return [] }
        let dayStart = today.start
        let dayEnd = today.end
        let descriptor = FetchDescriptor<DailyTask>(
            predicate: #Predicate { $0.completedAt == nil && $0.startAt >= dayStart && $0.startAt < dayEnd },
            sortBy: [SortDescriptor(\.startAt)]
        )
        let tasks = (try? context.fetch(descriptor)) ?? []
        return tasks
            .filter { $0.endAt > now }
            .prefix(maxScheduleItems)
            .map { task in
                WidgetSnapshotPayload.ScheduleItem(
                    id: task.id.uuidString,
                    title: task.title,
                    startAt: task.startAt,
                    endAt: task.endAt,
                    colorHex: task.colorHex ?? defaultScheduleColorHex
                )
            }
    }

    private static func makeQuadrant(
        _ category: TaskCategory,
        title: String,
        tasks: [QuadrantTask],
        counts: [TaskCategory: Int],
        transform: (QuadrantTask) -> WidgetSnapshotPayload.Task
    ) -> WidgetSnapshotPayload.Quadrant {
        let categoryTasks = TaskOrdering.sorted(tasks.filter { quadrant(for: $0) == category }, by: .intelligence).prefix(maxWidgetTasks).map(transform)
        return WidgetSnapshotPayload.Quadrant(
            key: category.rawValue,
            title: String(localized: String.LocalizationValue(title)),
            count: counts[category] ?? 0,
            colorHex: color(for: category),
            tasks: Array(categoryTasks)
        )
    }

    private static func color(for category: TaskCategory) -> String {
        switch category {
        case .importantAndUrgent: "#FF334D"
        case .importantButNotUrgent: "#3380FF"
        case .urgentButNotImportant: "#00E680"
        default: "#B3B3CC"
        }
    }

    private static func quadrant(for task: QuadrantTask) -> TaskCategory {
        switch (task.isImportantQuadrant, task.isUrgent) {
        case (true, true): .importantAndUrgent
        case (true, false): .importantButNotUrgent
        case (false, true): .urgentButNotImportant
        case (false, false): .notImportantAndNotUrgent
        }
    }
}
