import Foundation

/// Each set stores *external* load, including any bar, and estimated reps in reserve.
struct LiftingSet: Identifiable, Codable, Equatable {
    let id: UUID
    let kilograms: Double
    let reps: Int
    let reserve: Int

    init(id: UUID = UUID(), kilograms: Double, reps: Int, reserve: Int) {
        self.id = id
        self.kilograms = kilograms
        self.reps = reps
        self.reserve = reserve
    }

    var valid: Bool {
        kilograms.isFinite && (0...1000).contains(kilograms)
            && (1...100).contains(reps) && (0...5).contains(reserve)
    }
}

struct LiftingMove: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var goal = 3
    var lower = 8
    var upper = 12
    var rest = 90
    var sets: [LiftingSet] = []

    var valid: Bool {
        (1...30).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)
            && (1...10).contains(goal) && (1...30).contains(lower)
            && (lower...30).contains(upper) && (0...600).contains(rest)
            && sets.count <= 30 && sets.allSatisfy(\.valid)
            && Set(sets.map(\.id)).count == sets.count
    }

    var historyKey: String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// Re-evaluate previous performance against the current plan, not last session's targets.
    func comparedWith(_ prior: LiftingMove) -> LiftingMove? {
        guard historyKey == prior.historyKey, !prior.sets.isEmpty else { return nil }
        var comparison = self
        comparison.sets = prior.sets
        return comparison
    }

    var volume: Double { sets.reduce(0) { $0 + $1.kilograms * Double($1.reps) } }

    /// Compare completed work sets only. Mixed loads and failure sets never trigger a load increase.
    enum NextStep: Equatable { case start, complete, ease, addReps, addWeight, maintain }

    var nextStep: NextStep {
        guard valid, !sets.isEmpty else { return .start }
        if sets.contains(where: { $0.reserve == 0 || $0.reps < lower }) { return .ease }
        guard sets.count >= goal else { return .complete }
        guard let first = sets.first, sets.allSatisfy({ $0.kilograms == first.kilograms && $0.reserve >= 2 })
        else { return .maintain }
        if sets.contains(where: { $0.reps < upper }) { return .addReps }
        return first.kilograms > 0 ? .addWeight : .maintain
    }
}

enum TrainingMath {
    static func valid(_ moves: [LiftingMove]) -> Bool {
        (1...20).contains(moves.count) && moves.allSatisfy(\.valid)
            && Set(moves.map(\.id)).count == moves.count
            && Set(moves.map(\.historyKey)).count == moves.count
    }

    static func load(_ input: String) -> Double? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard text.range(of: #"^[0-9]{1,4}(?:\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let kg = Double(text), (0...1000).contains(kg) else { return nil }
        return kg
    }

    static func week(_ entries: [(date: Date, volume: Double)], through now: Date, calendar: Calendar = .current)
        -> [(date: Date, volume: Double)] {
        let today = calendar.startOfDay(for: now)
        let dates = (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        guard let start = dates.first else { return [] }
        var totals: [Date: Double] = [:]
        for entry in entries where entry.date >= start && entry.date <= now {
            totals[calendar.startOfDay(for: entry.date), default: 0] += entry.volume
        }
        return dates.map { (date: $0, volume: totals[$0, default: 0]) }
    }
}

/// Rest belongs to the set that started it, even after the draft is reloaded.
struct TrainingRest: Equatable {
    let until: Date
    let setID: UUID?

    func afterDeleting(_ removed: UUID, remaining: [LiftingMove]) -> TrainingRest? {
        guard setID != removed, remaining.contains(where: { !$0.sets.isEmpty }) else { return nil }
        return self
    }

    func extended(by seconds: Int, now: Date = .now) -> TrainingRest? {
        guard seconds > 0 else { return nil }
        return TrainingRest(until: max(now, until).addingTimeInterval(Double(seconds)), setID: setID)
    }
}

/// Past sessions need neither plan targets nor invented effort estimates.
/// Keep them separate from live sets so they cannot generate progression advice.
struct RecordedWorkout: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let kilograms: Double?
        let reps: Int?
        let seconds: Int?
        let reserve: String?

        var valid: Bool {
            guard kilograms.map({ (0...1000).contains($0) }) ?? true,
                  reserve.map({ !$0.isEmpty && $0.utf8.count <= 100 }) ?? true else { return false }
            switch (reps, seconds) {
            case (let n?, nil): return (1...10000).contains(n)
            case (nil, let s?): return (1...86400).contains(s)
            default: return false
            }
        }

        var label: String {
            let weight = kilograms.map { $0.formatted(.number.precision(.fractionLength(0...3))) + " kg × " } ?? ""
            let amount = reps.map { "\($0) 次" } ?? seconds.map { "\($0) 秒" } ?? ""
            return weight + amount + (reserve.map { " · 余力" + $0 } ?? "")
        }
    }

    struct Exercise: Codable, Equatable {
        let name: String
        let basis: String
        let sets: [Entry]
    }

    let exercises: [Exercise]
    let dateOnly: Bool

    var valid: Bool {
        (1...50).contains(exercises.count) && exercises.allSatisfy { move in
            !move.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            move.name.utf8.count <= 200 && move.basis.utf8.count <= 300 &&
            (1...100).contains(move.sets.count) && move.sets.allSatisfy(\.valid)
        }
    }

    var count: Int { exercises.reduce(0) { $0 + $1.sets.count } }

    var volume: Double {
        // Do not infer a multiplier for unilateral movements or paired equipment.
        exercises.reduce(0.0) { total, exercise in
            total + exercise.sets.reduce(0.0) { sum, entry in
                sum + (entry.kilograms ?? 0) * Double(entry.reps ?? 0)
            }
        }
    }
}
