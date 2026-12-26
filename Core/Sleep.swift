import Foundation

/// HealthKit samples from several devices can describe the same minute.
enum SleepPhase: Int, CaseIterable, Sendable {
    case core, deep, rem, unspecified, awake
}

struct SleepSample: Sendable {
    let start: Date
    let end: Date
    let phase: SleepPhase
}

struct SleepSummary: Sendable {
    private(set) var seconds: [SleepPhase: TimeInterval] = [:]

    var asleepSeconds: TimeInterval {
        seconds.reduce(0) { $0 + ($1.key == .awake ? 0 : $1.value) }
    }

    fileprivate mutating func add(_ phase: SleepPhase, duration: TimeInterval) {
        seconds[phase, default: 0] += duration
    }
}

enum SleepAnalysis {
    /// Attribute each night to the following day using local 18:00 boundaries.
    /// Calendar arithmetic keeps adjacent windows contiguous on DST changes.
    static func window(for day: Date, calendar: Calendar) -> DateInterval? {
        guard let previous = calendar.date(byAdding: .day, value: -1, to: day),
              let start = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: previous),
              let end = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day),
              start < end else { return nil }
        return DateInterval(start: start, end: end)
    }

    static func daily(_ samples: [SleepSample], dates: [Date], calendar: Calendar) throws -> [Date: SleepSummary] {
        var values: [Date: SleepSummary] = [:]
        for date in dates {
            try Task.checkCancellation()
            guard let interval = window(for: date, calendar: calendar) else { continue }
            let summary = summarize(samples, in: interval)
            if summary.asleepSeconds > 0 { values[date] = summary }
        }
        return values
    }

    /// Sweep ordered boundaries once. Explicit wakefulness overrides sleep.
    /// Specific stages refine generic asleep intervals. If sources disagree on
    /// a stage, count that minute once as asleep with an unspecified stage.
    static func summarize(_ samples: [SleepSample], in window: DateInterval) -> SleepSummary {
        var events: [(time: Date, phase: SleepPhase, delta: Int)] = []
        events.reserveCapacity(samples.count * 2)
        for sample in samples {
            let start = max(sample.start, window.start)
            let end = min(sample.end, window.end)
            guard start < end else { continue }
            events.append((start, sample.phase, 1))
            events.append((end, sample.phase, -1))
        }
        events.sort { $0.time < $1.time }

        // Fixed counters avoid hashing and filtering a dictionary at every boundary.
        var active = Array(repeating: 0, count: SleepPhase.allCases.count)
        var totals = Array(repeating: 0.0, count: active.count)
        var last = window.start
        for event in events {
            if last < event.time {
                let phase: SleepPhase?
                let core = active[SleepPhase.core.rawValue] > 0
                let deep = active[SleepPhase.deep.rawValue] > 0
                let rem = active[SleepPhase.rem.rawValue] > 0
                if active[SleepPhase.awake.rawValue] > 0 { phase = .awake }
                else if core { phase = deep || rem ? .unspecified : .core }
                else if deep { phase = rem ? .unspecified : .deep }
                else if rem { phase = .rem }
                else { phase = active[SleepPhase.unspecified.rawValue] > 0 ? .unspecified : nil }
                if let phase { totals[phase.rawValue] += event.time.timeIntervalSince(last) }
            }
            active[event.phase.rawValue] += event.delta
            last = event.time
        }
        var result = SleepSummary()
        for phase in SleepPhase.allCases where totals[phase.rawValue] > 0 {
            result.add(phase, duration: totals[phase.rawValue])
        }
        return result
    }
}

/// Daily durations in ascending date order, retaining gaps as nil.
/// Compare only when a majority of days have data in each seven-day window.
struct SleepWeek {
    let count: Int
    let mean: TimeInterval
    let spread: TimeInterval?
    let change: TimeInterval?

    init?(dailySeconds: [TimeInterval?]) {
        guard dailySeconds.count == 14 else { return nil }
        func available(_ days: ArraySlice<TimeInterval?>) -> [TimeInterval] {
            days.compactMap { $0 }.filter { $0.isFinite && $0 > 0 }
        }
        let current = available(dailySeconds.suffix(7))
        guard let low = current.min(), let high = current.max() else { return nil }
        let previous = available(dailySeconds.prefix(7))
        count = current.count
        mean = current.reduce(0, +) / Double(current.count)
        spread = count >= 4 ? high - low : nil
        if current.count >= 4 && previous.count >= 4 {
            change = mean - previous.reduce(0, +) / Double(previous.count)
        } else {
            change = nil
        }
    }
}
