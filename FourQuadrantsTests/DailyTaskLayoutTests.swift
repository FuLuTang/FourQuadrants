import Testing
import CoreGraphics
import Foundation
@testable import FourQuadrants

struct DailyTaskLayoutTests {
    
    // Helper to create a dummy task
    private func createTask(id: UUID = UUID(), startHour: Int, durationHours: Double) -> DailyTask {
        let calendar = Calendar.current
        var components = DateComponents()
        components.year = 2024
        components.month = 1
        components.day = 1
        components.hour = startHour
        components.minute = 0
        
        let start = calendar.date(from: components)!
        
        return DailyTask(
            title: "Test Task",
            startAt: start,
            duration: durationHours * 3600,
            colorHex: "#000000"
        )
    }

    @Test func testNoOverlap() {
        // Task A: 9:00 - 10:00
        // Task B: 10:00 - 11:00
        let taskA = createTask(startHour: 9, durationHours: 1)
        let taskB = createTask(startHour: 10, durationHours: 1)
        
        let tasks = [taskA, taskB]
        let layout = DailyTaskLayout.calculateLayout(for: tasks, hourHeight: 60)
        
        // Both should check full width
        guard let layoutA = layout[taskA.id], let layoutB = layout[taskB.id] else {
            #expect(Bool(false), "Layout missing for tasks")
            return
        }
        
        #expect(layoutA.frame.width == 1.0)
        #expect(layoutA.frame.origin.x == 0.0)
        
        #expect(layoutB.frame.width == 1.0)
        #expect(layoutB.frame.origin.x == 0.0)
    }
    
    @Test func testSimpleOverlap() {
        // Task A: 9:00 - 10:00
        // Task B: 9:00 - 10:00
        // Should split width 50/50
        let taskA = createTask(startHour: 9, durationHours: 1)
        let taskB = createTask(startHour: 9, durationHours: 1)
        
        // Sort order might affect who is left/right, but widths should be 0.5
        let tasks = [taskA, taskB]
        let layout = DailyTaskLayout.calculateLayout(for: tasks, hourHeight: 60)
        
        guard let layoutA = layout[taskA.id], let layoutB = layout[taskB.id] else {
            #expect(Bool(false), "Layout missing for tasks")
            return
        }
        
        #expect(layoutA.frame.width == 0.5)
        #expect(layoutB.frame.width == 0.5)
        
        // One is at 0, one is at 0.5
        let xPositions = Set([layoutA.frame.origin.x, layoutB.frame.origin.x])
        #expect(xPositions.contains(0.0))
        #expect(xPositions.contains(0.5))
    }
    
    @Test func testTripleOverlap() {
        // Task A: 9:00 - 12:00
        // Task B: 9:30 - 10:30
        // Task C: 10:00 - 11:00
        // All three overlap at 10:00-10:30 window
        // Should share width (1/3 each roughly, or depending on column packing)
        
        let calendar = Calendar.current
        let baseDate = calendar.date(from: DateComponents(year: 2024, month: 1, day: 1, hour: 9, minute: 0))!
        
        let task1 = DailyTask(title: "1", startAt: baseDate, duration: 3600*3, colorHex: "") // 9-12
        let task2 = DailyTask(title: "2", startAt: baseDate.addingTimeInterval(1800), duration: 3600, colorHex: "") // 9:30-10:30
        let task3 = DailyTask(title: "3", startAt: baseDate.addingTimeInterval(3600), duration: 3600, colorHex: "") // 10:00-11:00
        
        let tasks = [task1, task2, task3]
        let layout = DailyTaskLayout.calculateLayout(for: tasks, hourHeight: 60)
        
        // Max overlap is 3 (at 10:00-10:30). So columns should be 3. width should be 1/3?
        // Standard algorithm:
        // A (9-12) -> Col 0
        // B (9:30-10:30) -> Col 1
        // C (10-11) -> Col 2 (overlaps A and B)
        // So max columns = 3. Width = 1/3.
        
        for task in tasks {
            guard let l = layout[task.id] else {
                #expect(Bool(false))
                continue
            }
            #expect(abs(l.frame.width - (1.0/3.0)) < 0.01, "Width should be approx 0.33")
        }
    }

    @Test func testCrossMidnightTaskIsClippedToVisibleDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2024, month: 1, day: 1, hour: 23))!
        let nextDay = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: start)!)
        let endOfNextDay = calendar.date(byAdding: .day, value: 1, to: nextDay)!
        let task = DailyTask(title: "Overnight", startAt: start, duration: 2 * 3600)

        let layout = DailyTaskLayout.calculateLayout(
            for: [task],
            hourHeight: 60,
            visibleStart: nextDay,
            visibleEnd: endOfNextDay,
            calendar: calendar
        )

        #expect(layout[task.id]?.startAt == nextDay)
        #expect(layout[task.id]?.duration == 3600)
        #expect(layout[task.id]?.frame.origin.y == 10)
        #expect(layout[task.id]?.frame.height == 60)
    }

    @Test func testNewDailyTaskUsesSelectedCivilDate() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let selectedDate = calendar.date(from: DateComponents(year: 2024, month: 2, day: 15, hour: 12))!
        let now = calendar.date(from: DateComponents(year: 2024, month: 2, day: 10, hour: 18, minute: 30))!

        let start = DailyTaskDateHelper.defaultStartTime(for: selectedDate, now: now, calendar: calendar)

        #expect(calendar.isDate(start, inSameDayAs: selectedDate))
        #expect(calendar.component(.hour, from: start) == 19)
        #expect(calendar.component(.minute, from: start) == 0)
    }
}
