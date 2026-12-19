import Foundation
import SwiftUI

struct WidgetSnapshot: Decodable {
    struct Task: Codable, Identifiable {
        let id: String
        let title: String
        let dueLabel: String
        let quadrant: String
        let colorHex: String
        let isOverdue: Bool
        var hasDueDate: Bool? = nil
        var dueDate: Date? = nil
        var isCompleted: Bool? = nil
        var completedAt: Date? = nil

        var isOpen: Bool { isCompleted != true }

        /// Completed tasks stay visible for a short grace period so they can be undone.
        func isVisible(at date: Date) -> Bool {
            guard isCompleted == true, let completedAt else { return true }
            return date.timeIntervalSince(completedAt) < TaskStore.completionVisibilityDuration
        }
    }

    struct Quadrant: Codable, Identifiable {
        let key: String
        let title: String
        let count: Int
        let colorHex: String
        let tasks: [Task]

        var id: String { key }
        var color: Color { Color(hex: colorHex) }
    }

    struct ScheduleItem: Codable, Identifiable {
        let id: String
        let title: String
        let startAt: Date
        let endAt: Date
        let colorHex: String

        var color: Color { Color(hex: colorHex) }

        func isCurrent(at date: Date) -> Bool {
            startAt <= date && date < endAt
        }
    }

    let generatedAt: Date
    let openCount: Int
    let recommendedTasks: [Task]
    let quadrants: [Quadrant]
    let dailyTasks: [ScheduleItem]

    private enum CodingKeys: String, CodingKey {
        case generatedAt, openCount, focusTask, recommendedTasks, quadrants, dailyTasks
    }

    init(generatedAt: Date, openCount: Int, recommendedTasks: [Task], quadrants: [Quadrant], dailyTasks: [ScheduleItem]) {
        self.generatedAt = generatedAt
        self.openCount = openCount
        self.recommendedTasks = recommendedTasks
        self.quadrants = quadrants
        self.dailyTasks = dailyTasks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        openCount = try container.decode(Int.self, forKey: .openCount)
        quadrants = try container.decode([Quadrant].self, forKey: .quadrants)
        dailyTasks = try container.decodeIfPresent([ScheduleItem].self, forKey: .dailyTasks) ?? []
        if let tasks = try container.decodeIfPresent([Task].self, forKey: .recommendedTasks) {
            recommendedTasks = tasks
        } else {
            // Snapshots from builds before smart recommendations stored a single focus task.
            recommendedTasks = try container.decodeIfPresent(Task.self, forKey: .focusTask).map { [$0] } ?? []
        }
    }

    /// The schedule item in progress at `date`, preferring the one that ends first.
    func currentSchedule(at date: Date) -> ScheduleItem? {
        dailyTasks.filter { $0.isCurrent(at: date) }.min { $0.endAt < $1.endAt }
    }

    func upcomingSchedule(at date: Date) -> [ScheduleItem] {
        dailyTasks.filter { $0.startAt > date }
    }

    static let sample = WidgetSnapshot(
        generatedAt: .now,
        openCount: 5,
        recommendedTasks: [
            Task(id: "sample-1", title: String(localized: "widget_sample_task_project_review"), dueLabel: String(localized: "widget_sample_due_today"), quadrant: "important_urgent", colorHex: "#FF334D", isOverdue: false, hasDueDate: true, dueDate: .now),
            Task(id: "sample-2", title: String(localized: "widget_sample_task_proposal"), dueLabel: String(localized: "widget_sample_due_yesterday"), quadrant: "important_urgent", colorHex: "#FF334D", isOverdue: true, hasDueDate: true, dueDate: Calendar.current.date(byAdding: .day, value: -1, to: .now)),
            Task(id: "sample-4", title: String(localized: "widget_sample_task_book_room"), dueLabel: String(localized: "widget_sample_due_tomorrow"), quadrant: "urgent_not_important", colorHex: "#00E680", isOverdue: false, hasDueDate: true, dueDate: Calendar.current.date(byAdding: .day, value: 1, to: .now)),
            Task(id: "sample-3", title: String(localized: "widget_sample_task_next_quarter"), dueLabel: String(localized: "widget_sample_due_in_three_days"), quadrant: "important_not_urgent", colorHex: "#3380FF", isOverdue: false, hasDueDate: true, dueDate: Calendar.current.date(byAdding: .day, value: 3, to: .now)),
            Task(id: "sample-5", title: String(localized: "widget_sample_task_reading_list"), dueLabel: String(localized: "widget_no_due_date"), quadrant: "not_important_not_urgent", colorHex: "#B3B3CC", isOverdue: false)
        ],
        quadrants: [
            Quadrant(key: "important_urgent", title: String(localized: "category_important_urgent"), count: 2, colorHex: "#FF334D", tasks: [
                Task(id: "sample-1", title: String(localized: "widget_sample_task_project_review"), dueLabel: String(localized: "widget_sample_due_today"), quadrant: "important_urgent", colorHex: "#FF334D", isOverdue: false, hasDueDate: true, dueDate: .now),
                Task(id: "sample-2", title: String(localized: "widget_sample_task_proposal"), dueLabel: String(localized: "widget_sample_due_tomorrow"), quadrant: "important_urgent", colorHex: "#FF334D", isOverdue: false, hasDueDate: true, dueDate: Calendar.current.date(byAdding: .day, value: 1, to: .now))
            ]),
            Quadrant(key: "important_not_urgent", title: String(localized: "category_important_not_urgent"), count: 1, colorHex: "#3380FF", tasks: [
                Task(id: "sample-3", title: String(localized: "widget_sample_task_next_quarter"), dueLabel: String(localized: "widget_sample_due_in_three_days"), quadrant: "important_not_urgent", colorHex: "#3380FF", isOverdue: false, hasDueDate: true, dueDate: Calendar.current.date(byAdding: .day, value: 3, to: .now))
            ]),
            Quadrant(key: "urgent_not_important", title: String(localized: "category_urgent_not_important"), count: 1, colorHex: "#00E680", tasks: [
                Task(id: "sample-4", title: String(localized: "widget_sample_task_book_room"), dueLabel: String(localized: "widget_sample_due_tomorrow"), quadrant: "urgent_not_important", colorHex: "#00E680", isOverdue: false, hasDueDate: true, dueDate: Calendar.current.date(byAdding: .day, value: 1, to: .now))
            ]),
            Quadrant(key: "not_important_not_urgent", title: String(localized: "category_not_important_not_urgent"), count: 1, colorHex: "#B3B3CC", tasks: [
                Task(id: "sample-5", title: String(localized: "widget_sample_task_reading_list"), dueLabel: String(localized: "widget_no_due_date"), quadrant: "not_important_not_urgent", colorHex: "#B3B3CC", isOverdue: false)
            ])
        ],
        dailyTasks: [
            ScheduleItem(id: "schedule-1", title: String(localized: "widget_sample_schedule_standup"), startAt: Date.now.addingTimeInterval(-600), endAt: Date.now.addingTimeInterval(1200), colorHex: "#5E81F4"),
            ScheduleItem(id: "schedule-2", title: String(localized: "widget_sample_schedule_lunch"), startAt: Date.now.addingTimeInterval(7200), endAt: Date.now.addingTimeInterval(10800), colorHex: "#00E680"),
            ScheduleItem(id: "schedule-3", title: String(localized: "widget_sample_schedule_weekly_report"), startAt: Date.now.addingTimeInterval(14400), endAt: Date.now.addingTimeInterval(18000), colorHex: "#FF334D"),
            ScheduleItem(id: "schedule-4", title: String(localized: "widget_sample_schedule_design_review"), startAt: Date.now.addingTimeInterval(21600), endAt: Date.now.addingTimeInterval(25200), colorHex: "#3380FF"),
            ScheduleItem(id: "schedule-5", title: String(localized: "widget_sample_schedule_gym"), startAt: Date.now.addingTimeInterval(28800), endAt: Date.now.addingTimeInterval(31500), colorHex: "#B3B3CC")
        ]
    )
}

enum WidgetSnapshotStore {
    private static let filename = "widget-snapshot.json"
    private static let appGroup: String = {
        #if DEBUG
        "group.fulu.FourQuadrants.dev"
        #else
        "group.fulu.FourQuadrants"
        #endif
    }()

    static func read() -> WidgetSnapshot {
        guard let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup),
              let data = try? Data(contentsOf: directory.appendingPathComponent(filename)),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return .sample }
        return snapshot
    }
}
