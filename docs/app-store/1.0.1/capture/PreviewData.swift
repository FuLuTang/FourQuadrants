import Foundation
import SwiftData

/// Opt-in in-memory fixtures for visual acceptance. Never configures SyncService.
@MainActor
enum PreviewData {
    static func populate(_ context: ModelContext, language overrideLanguage: String? = nil) throws {
        // This is only used with the isolated in-memory capture container.
        for item in try context.fetch(FetchDescriptor<DailyTask>()) {
            context.delete(item)
        }
        for item in try context.fetch(FetchDescriptor<QuadrantTask>()) {
            context.delete(item)
        }
        try context.save()

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let language = overrideLanguage ?? UserDefaults.standard.string(forKey: "SampleLang") ?? "zh-Hans"
        let col = language == "zh-Hans" ? 0 : ((language == "en-US" || language == "en") ? 1 : 2)
        let words = [
            "发送品牌提案|Send quote|Le devis",
            "确认印刷样稿|Check proofs|Épreuves",
            "预订周末车票|Book train tickets|Réserver le train",
            "提交本月报销|File expenses|Envoyer les frais",
            "更新作品集|Update portfolio|Revoir le portfolio",
            "规划春季旅行|Plan spring trip|Voyage",
            "准备周五分享|Outline Friday’s talk|Préparer l’exposé",
            "每周跑步计划|Plan weekly runs|Planifier mes runs",
            "回复场地邮件|Reply to venue|Confirmer la salle",
            "取快递|Pick up parcel|Retirer le colis",
            "预约洗牙|Call dentist|Appeler le dentiste",
            "整理旅行照片|Sort trip photos|Trier les photos",
            "收藏周末食谱|Save recipes|Choisir des recettes",
            "清理下载文件夹|Clear downloads|Ranger les fichiers",
            "晨跑 · 河边公园|Morning run by the river|Footing au bord de l’eau",
            "工作室早会|Studio check-in|Point avec l’équipe",
            "午餐 · 和小林见面|Lunch with Alex|Déjeuner avec Alex",
            "整理下周拍摄计划|Plan next week’s shoot|Organiser la séance photo",
            "去花店取花|Pick up flowers|Passer chez le fleuriste",
            "瑜伽课|Yoga class|Cours de yoga",
        ].map { String($0.split(separator: "|")[col]) }
        let samples: [(String, ImportanceLevel, Bool, Int?, String)] = [
            (words[0], .high, true, 0, ""),
            (words[1], .high, true, 0, ""),
            (words[4], .high, false, 4, ""),
            (words[5], .high, false, 12, ""),
            (words[8], .normal, true, 0, ""),
            (words[11], .normal, false, nil, ""),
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
        let blocks: [(String, Int, Int, String, Int?)] = [
            (words[14], 450, 60, "#52A88F", nil),
            (words[15], 525, 45, "#D9A052", nil),
            (words[0], 585, 90, "#5E8DCA", 0),
            (words[1], 690, 45, "#B18BC4", 1),
        ]
        for block in blocks {
            let item = DailyTask(title: block.0, startAt: today.addingTimeInterval(Double(block.1 * 60)),
                duration: Double(block.2 * 60), colorHex: block.3,
                notes: "", quadrantTask: block.4.map { tasks[$0] })
            context.insert(item)
        }
        try context.save()
    }
}
