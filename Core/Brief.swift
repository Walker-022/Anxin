import Foundation

struct DailyBrief {
    let sleepHours: Double?
    let yesterday: Nutrition?
    let workouts: Int
    let trainedYesterday: Bool

    var headline: String {
        if let hours = sleepHours, hours < 6 { return "今天，先给恢复留点时间" }
        if trainedYesterday { return "昨天练过了，今天听听身体的声音" }
        if workouts == 0 { return "选一个小目标，慢慢开始" }
        return "按自己的节奏，继续积累"
    }

    var details: [String] {
        var lines = [String]()
        if let hours = sleepHours {
            let minutes = Int((hours * 60).rounded())
            lines.append("本次统计睡眠（含小睡） \(minutes / 60) 小时 \(minutes % 60) 分钟。" +
                (hours < 6 ? "若感到疲惫，可以换成轻松散步。" : "留意起床后的精神状态。"))
        } else {
            lines.append("今天暂无睡眠记录。先感受一下今天的精力，再安排训练。")
        }
        lines.append("过去 7 天完成了 \(workouts) 次训练。" +
            (trainedYesterday ? "今天可选择休息，或练习不同肌群。" : "训练前，先用轻重量热身。"))
        if yesterday == Nutrition() {
            lines.append("昨天记下了餐点，尚未填写营养量。")
        } else if let yesterday {
            lines.append("昨天已记录 \(Int(yesterday.kcal.rounded())) 千卡，蛋白质 \(Int(yesterday.protein.rounded())) 克。数据只包含你填写的部分。")
        } else {
            lines.append("昨天没有饮食记录。今天可以从早餐开始，记下食物与份量。")
        }
        return lines
    }
}

enum Destination: String {
    case today, training, diet, sync, settings, health, brief

    init?(link: URL) {
        guard link.scheme == "anxin", let host = link.host else { return nil }
        self.init(rawValue: host)
    }
}

/// The editable time is distinct from the repeating request registered with iOS.
struct MorningSchedule {
    private(set) var scheduled: Int?
    var draft: Int
    private var saved: Int

    init(saved: Int?) {
        let minutes = saved.flatMap { (0..<1440).contains($0) ? $0 : nil } ?? 480
        self.saved = minutes
        draft = minutes
    }

    mutating func reconcile(hour: Int?, minute: Int?) {
        guard let hour, let minute, (0..<24).contains(hour), (0..<60).contains(minute) else {
            scheduled = nil
            return
        }
        let value = hour * 60 + minute
        if draft == saved { draft = value }
        saved = value
        scheduled = value
    }
}

/// A read may start and publish only within the same unlocked foreground session.
struct HealthReadSession {
    private(set) var token: UUID?

    mutating func resume(unlocked: Bool) {
        guard unlocked else { suspend(); return }
        if token == nil { token = UUID() }
    }

    mutating func suspend() { token = nil }

    mutating func invalidateReads() {
        if token != nil { token = UUID() }
    }

    func accepts(_ request: UUID) -> Bool { token == request }
}
