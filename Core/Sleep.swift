import Foundation

/// HealthKit samples from several devices can describe the same minute.
enum SleepPhase: CaseIterable, Sendable {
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

        var active: [SleepPhase: Int] = [:]
        var result = SleepSummary()
        var last = window.start
        for event in events {
            if last < event.time && !active.isEmpty {
                let phase: SleepPhase
                if active[.awake] != nil {
                    phase = .awake
                } else {
                    let stages = active.keys.filter { $0 != .unspecified }
                    phase = stages.count == 1 ? (stages.first ?? .unspecified) : .unspecified
                }
                result.add(phase, duration: event.time.timeIntervalSince(last))
            }
            active[event.phase, default: 0] += event.delta
            if active[event.phase] == 0 { active[event.phase] = nil }
            last = event.time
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
