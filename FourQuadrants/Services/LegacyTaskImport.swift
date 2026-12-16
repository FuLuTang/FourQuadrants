#if os(iOS)
import Foundation
import SwiftData

// Frozen stored properties from the last pre-V1 SwiftData models.
// Never open the original database with the new schema.
enum LegacyTasks {
    @Model final class QuadrantTask {
        var id: UUID = UUID()
        var title: String = ""
        var date: Date = Date()
        var dateLatestModified: Date = Date()
        var targetDate: Date?
        var isCompleted: Bool = false
        var importance: ImportanceLevel = ImportanceLevel.normal
        var manualIsUrgent: Bool = false
        var urgentThresholdDays: Int?
        var originalUrgentThresholdDays: Int?
        var originalImportance: ImportanceLevel?
        var completionDate: Date?
        var isTop: Bool = false
        var linkedDailyTaskIDs: [UUID]? = []
        var embeddingData: Data?
        var msTodoId: String?
        var msLastModified: Date?
        init() {}
    }

    @Model final class DailyTask {
        var id: UUID = UUID()
        var title: String = ""
        var date: Date = Date()
        var scheduledDate: Date = Date()
        var startTime: Date = Date()
        var duration: TimeInterval = 3600
        var isCompleted: Bool = false
        var completedAt: Date?
        var linkedQuadrantTaskID: UUID?
        var embeddingData: Data?
        var colorHex: String?
        var notes: String?
        init() {}
    }
}

@MainActor
enum LegacyTaskImport {
    static let completedKey = "legacyTaskImport.v1.completed"

    static func runIfNeeded(into container: ModelContainer, group: String) throws {
        guard !UserDefaults.standard.bool(forKey: completedKey) else { return }
        let shared = ModelConfiguration(groupContainer: .identifier(group)).url
        let local = ModelConfiguration(groupContainer: .none).url
        if let source = [shared, local].first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            try copyTasks(from: source, into: container)
        }
        UserDefaults.standard.set(true, forKey: completedKey)
    }

    static func copyTasks(from source: URL, into container: ModelContainer) throws {
        let config = ModelConfiguration(url: source, allowsSave: false, cloudKitDatabase: .none)
        let legacy = try ModelContainer(for: LegacyTasks.QuadrantTask.self, LegacyTasks.DailyTask.self,
                                        configurations: config)
        let reader = ModelContext(legacy)
        let writer = ModelContext(container)
        writer.autosaveEnabled = false

        // Re-running after an interrupted launch must not duplicate or overwrite V1 edits.
        var byID = Dictionary(try writer.fetch(FetchDescriptor<QuadrantTask>()).map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        var dailyIDs = Set(try writer.fetch(FetchDescriptor<DailyTask>()).map(\.id))
        var reverseLinks: [UUID: UUID] = [:]
        for old in try reader.fetch(FetchDescriptor<LegacyTasks.QuadrantTask>()) {
            for id in old.linkedDailyTaskIDs ?? [] { reverseLinks[id] = old.id }
            guard byID[old.id] == nil else { continue }
            let task = QuadrantTask(
                id: old.id, title: old.title, createdAt: old.date, updatedAt: old.dateLatestModified,
                dueAt: old.targetDate, completedAt: old.isCompleted ? (old.completionDate ?? old.dateLatestModified) : nil,
                importance: old.importance, isUrgent: old.manualIsUrgent, urgentThresholdDays: old.urgentThresholdDays,
                originalUrgentThresholdDays: old.originalUrgentThresholdDays, originalImportance: old.originalImportance,
                isTop: old.isTop
            )
            writer.insert(task)
            byID[old.id] = task
        }
        for old in try reader.fetch(FetchDescriptor<LegacyTasks.DailyTask>()) {
            guard dailyIDs.insert(old.id).inserted else { continue }
            let parentID = old.linkedQuadrantTaskID ?? reverseLinks[old.id]
            let task = DailyTask(
                id: old.id, title: old.title, createdAt: old.date, updatedAt: old.completedAt ?? old.date,
                startAt: old.startTime, duration: old.duration,
                completedAt: old.isCompleted ? (old.completedAt ?? old.startTime) : nil,
                colorHex: old.colorHex, notes: old.notes, quadrantTask: parentID.flatMap { byID[$0] }
            )
            writer.insert(task)
        }
        try writer.save()
    }
}
#endif
