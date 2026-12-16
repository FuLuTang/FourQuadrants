import Foundation
import SwiftData

/// Opt-in in-memory fixtures for visual acceptance. Never configures SyncService.
@MainActor
enum PreviewData {
    static func populate(_ context: ModelContext) throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let samples: [(String, ImportanceLevel, Bool, Int?, String)] = [
            ("提交产品设计方案", .high, true, 0, "确认主窗口与桌面便笺的使用体验。\n检查任务的完成、编辑与撤销路径。"),
            ("回复合作伙伴邮件", .high, true, 0, "整理反馈，并约定下次讨论时间。"),
            ("整理本周项目进度", .high, true, -1, "回顾本周已完成的工作。"),
            ("设计 macOS 工作空间", .high, false, 4, "用键盘、鼠标和多窗口提高日常效率。"),
            ("阅读与学习计划", .high, false, 7, "每天留一点时间给长期目标。"),
            ("准备下月旅行", .high, false, nil, "记录路线与想去的地方。"),
            ("确认明天的会议时间", .normal, true, 1, ""),
            ("领取快递", .normal, true, 0, ""),
            ("整理桌面文件", .normal, false, nil, ""),
            ("看看收藏的文章", .low, false, nil, ""),
            ("修复登录页面的崩溃问题", .high, true, 0, "复现路径已记录，等待测试机验证。"),
            ("准备周五的客户演示", .high, true, 1, "整理演示大纲与数据截图。"),
            ("确认供应商的报价单", .high, true, 2, ""),
            ("更新发布说明", .high, true, 0, ""),
            ("梳理知识库的目录结构", .high, false, 10, "把零散笔记归入统一分类。"),
            ("规划年度读书清单", .high, false, nil, "")
        ]
        var tasks: [QuadrantTask] = []
        for (index, sample) in samples.enumerated() {
            let id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index + 1))!
            let task = QuadrantTask(id: id, title: sample.0, notes: sample.4,
                dueAt: sample.3.flatMap { calendar.date(byAdding: .day, value: $0, to: today) },
                importance: sample.1, isUrgent: sample.2, isTop: index == 0)
            context.insert(task)
            tasks.append(task)
        }
        let finished = QuadrantTask(id: UUID(uuidString: "00000000-0000-4000-8000-000000000101")!, title: "完成第一轮需求讨论", importance: .high)
        finished.completedAt = today.addingTimeInterval(-3600)
        context.insert(finished)
        let blocks: [(String, Int, Int, String, Int?)] = [
            ("梳理今日任务", 9 * 60, 30, "#65A98D", nil),
            ("产品设计时间", 10 * 60, 90, "#5E8DCA", 3),
            ("方案评审", 11 * 60, 45, "#D9A052", 0),
            ("处理邮件", 14 * 60, 45, "#B18BC4", 1),
            ("阅读与复盘", 16 * 60, 60, "#65A98D", 4)
        ]
        for block in blocks {
            let item = DailyTask(title: block.0, startAt: today.addingTimeInterval(Double(block.1 * 60)),
                duration: Double(block.2 * 60), colorHex: block.3,
                notes: "为这段时间保留专注的空间。", quadrantTask: block.4.map { tasks[$0] })
            context.insert(item)
        }
        for item in relativeBlocks(now: Date(), today: today, calendar: calendar) {
            context.insert(item)
        }
        try context.save()
    }

    /// 相对当前时间的两条日程：一条正在进行，一条即将开始。
    /// 临近零点时整体后移，保证开始时间不早于今天 0 点；即将开始的那条若跨入明天则不加入。
    private static func relativeBlocks(now: Date, today: Date, calendar: Calendar) -> [DailyTask] {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let ongoingLead: TimeInterval = 20 * 60
        let shift = max(0, today.timeIntervalSince(now.addingTimeInterval(-ongoingLead)))
        let ongoingStart = now.addingTimeInterval(-ongoingLead + shift)
        let upcomingStart = now.addingTimeInterval(60 * 60 + shift)
        let upcomingEnd = upcomingStart.addingTimeInterval(45 * 60)

        var items = [
            DailyTask(title: "写周报", startAt: ongoingStart, duration: 60 * 60,
                colorHex: "#5E8DCA", notes: "汇总本周进展与下周计划。")
        ]
        if upcomingEnd <= tomorrow {
            items.append(DailyTask(title: "团队站会", startAt: upcomingStart, duration: 45 * 60,
                colorHex: "#65A98D", notes: "同步进度与阻塞。"))
        }
        return items
    }
}
