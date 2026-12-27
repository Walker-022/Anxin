import Foundation
import SwiftData

@Model
final class WorkoutSession {
    var syncID: UUID?
    var revision: Int64?
    var date: Date
    var title: String
    var durationMinutes: Int
    var setCount: Int
    var volume: Double
    var details: Data

    // The previous format is an array. History is an object with its own validation.
    var isRecordedHistory: Bool { details.first == 0x7B }

    func recordedHistory() throws -> RecordedWorkout? {
        guard isRecordedHistory else { return nil }
        guard let value = try? JSONDecoder().decode(RecordedWorkout.self, from: details),
              value.valid, value.count == setCount else { throw WorkoutData.unreadable }
        return value
    }

    init(date: Date, title: String, durationMinutes: Int, moves: [LiftingMove],
         recorded: RecordedWorkout? = nil) throws {
        self.date = date
        self.title = title
        self.durationMinutes = durationMinutes
        if let recorded {
            guard recorded.valid, moves.isEmpty else { throw WorkoutData.invalid }
            self.setCount = recorded.count
            self.volume = recorded.volume
            self.details = try JSONEncoder().encode(recorded)
        } else {
            self.setCount = moves.reduce(0) { $0 + $1.sets.count }
            self.volume = moves.reduce(0) { $0 + $1.volume }
            self.details = moves.isEmpty ? Data() : try WorkoutData.encode(moves)
        }
    }
}

@Model
final class WorkoutDraft {
    var date: Date
    var title: String
    var details: Data
    var restUntil: Date?
    var restSetID: UUID?

    var activeRest: TrainingRest? {
        get { restUntil.map { TrainingRest(until: $0, setID: restSetID) } }
        set {
            restUntil = newValue?.until
            restSetID = newValue?.setID
        }
    }

    init(date: Date = .now, title: String, moves: [LiftingMove]) throws {
        self.date = date
        self.title = title
        self.details = try WorkoutData.encode(moves)
    }
}

@Model
final class WorkoutPlan {
    var title: String
    var details: Data

    init(title: String, moves: [LiftingMove]) throws {
        self.title = title
        self.details = try WorkoutData.encode(moves)
    }
}

enum WorkoutData: LocalizedError {
    case invalid, unreadable, saveFailed, duplicate

    var errorDescription: String? {
        switch self {
        case .invalid: "请检查动作名称、目标次数及重量。动作名称不能重复。"
        case .unreadable: "无法读取这条训练数据。请保留记录并尝试更新应用。"
        case .saveFailed: "保存训练失败，本次更改已撤销。请检查可用空间后重试。"
        case .duplicate: "这个动作已在计划里。若要区分不同器械，请在名称中注明。"
        }
    }

    static func encode(_ moves: [LiftingMove]) throws -> Data {
        guard TrainingMath.valid(moves) else { throw WorkoutData.invalid }
        return try JSONEncoder().encode(moves)
    }

    static func decode(_ data: Data) throws -> [LiftingMove] {
        guard let moves = try? JSONDecoder().decode([LiftingMove].self, from: data),
              TrainingMath.valid(moves) else { throw WorkoutData.unreadable }
        return moves
    }

    /// One transaction per confirmed change. A failed save leaves the previous draft resumable.
    @MainActor static func save(_ context: ModelContext) throws {
        do { try context.save() }
        catch {
            context.rollback()
            throw WorkoutData.saveFailed
        }
    }
}

struct WorkoutTemplate: Identifiable {
    let title: String
    let moves: [LiftingMove]
    var id: String { title }

    static let presets: [WorkoutTemplate] = [
        WorkoutTemplate(title: "推 · 胸肩与肱三头肌", moves: [
            LiftingMove(name: "哑铃卧推", rest: 120),
            LiftingMove(name: "坐姿推举", goal: 2, rest: 120),
            LiftingMove(name: "哑铃侧平举", lower: 12, upper: 15, rest: 60),
            LiftingMove(name: "绳索下压", goal: 2, lower: 10, upper: 15)
        ]),
        WorkoutTemplate(title: "拉 · 背与肱二头肌", moves: [
            LiftingMove(name: "高位下拉", rest: 120),
            LiftingMove(name: "坐姿划船", rest: 120),
            LiftingMove(name: "绳索面拉", goal: 2, lower: 12, upper: 15, rest: 60),
            LiftingMove(name: "哑铃弯举", goal: 2, lower: 10, upper: 15)
        ]),
        WorkoutTemplate(title: "腿 · 臀腿与小腿", moves: [
            LiftingMove(name: "高脚杯深蹲", rest: 120),
            LiftingMove(name: "罗马尼亚硬拉", rest: 150),
            LiftingMove(name: "坐姿腿弯举", goal: 2, lower: 10, upper: 15),
            LiftingMove(name: "站姿提踵", lower: 12, upper: 20, rest: 60)
        ])
    ]
}

extension LiftingMove {
    var target: String {
        let interval = lower == upper ? String(upper) : "\(lower)–\(upper)"
        return "\(goal) 组 × \(interval) 次" + (rest > 0 ? " · 休息 \(rest) 秒" : "")
    }

    var advice: String {
        switch nextStep {
        case .start: "先用轻重量熟悉动作，保留 2–3 次余力。"
        case .ease: "上次有组力竭或未达下限。可先减轻重量，保证动作稳定。"
        case .complete: "先用可控的重量，逐步完成目标组数。"
        case .addReps: "重量先不变，可在未达上限的组尝试多做 1 次。"
        case .addWeight: "每组都达上限且有余力。若恢复良好，可尝试最小幅度加重。"
        case .maintain: "先维持当前难度，专注动作质量和稳定节奏。"
        }
    }
}

func trainingNumber(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
}
