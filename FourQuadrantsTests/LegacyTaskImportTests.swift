import Foundation
import SwiftData
import Testing
@testable import FourQuadrants

@MainActor
struct LegacyTaskImportTests {
    @Test func importsOldTasksOnceAndPreservesRelationships() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("default.store")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try autoreleasepool {
            let config = ModelConfiguration(url: source, cloudKitDatabase: .none)
            let db = try ModelContainer(for: LegacyTasks.QuadrantTask.self, LegacyTasks.DailyTask.self,
                                        configurations: config)
            let task = LegacyTasks.QuadrantTask()
            task.title = "Original"
            task.targetDate = start
            task.importance = .high
            task.isTop = true
            task.manualIsUrgent = true
            task.isCompleted = true
            task.completionDate = start
            let daily = LegacyTasks.DailyTask()
            daily.linkedQuadrantTaskID = task.id
            daily.startTime = start
            daily.duration = 900
            daily.notes = "Keep this"
            db.mainContext.insert(task)
            db.mainContext.insert(daily)
            try db.mainContext.save()
        }

        let destination = try PersistenceController.inMemoryContainer()
        try LegacyTaskImport.copyTasks(from: source, into: destination)
        let context = destination.mainContext
        let task = try #require(context.fetch(FetchDescriptor<QuadrantTask>()).first)
        #expect(task.title == "Original")
        #expect(task.isTop && task.manualIsUrgent && task.importance == .high)
        #expect(task.completedAt == start)
        #expect(task.dueDateKey == TaskDueDate.key(for: start))
        let daily = try #require(task.dailyTasks?.first)
        #expect(daily.startAt == start && daily.duration == 900)
        #expect(daily.notes == "Keep this")
        task.title = "Edited"
        try context.save()
        try LegacyTaskImport.copyTasks(from: source, into: destination)
        let fresh = ModelContext(destination)
        #expect(try fresh.fetch(FetchDescriptor<QuadrantTask>()).map(\.title) == ["Edited"])
        #expect(try fresh.fetchCount(FetchDescriptor<DailyTask>()) == 1)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }
}
