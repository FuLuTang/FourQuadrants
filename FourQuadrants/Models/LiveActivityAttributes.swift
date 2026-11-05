import ActivityKit
import Foundation

/// Live Activity 的数据结构定义
/// 需要被 Main App 和 Widget 共享
nonisolated struct FourQuadrantsWidgetAttributes: ActivityAttributes {
    nonisolated public struct ContentState: Codable, Hashable, Sendable {
        var taskId: String        // DailyTask.id.uuidString
        var title: String         // 当前日程标题（不含重叠标识）
        var startAt: Date
        var endAt: Date
        var colorHex: String?     // 日程颜色 (e.g., "#FF5733")
        var overlapCount: Int     // 同时进行的其他日程数
        var nextTitle: String?    // 下一个未开始日程
        var nextStartAt: Date?
        var nextEndAt: Date?
        var nextColorHex: String?
    }

    // 静态属性（留空，所有数据走 ContentState）
}
