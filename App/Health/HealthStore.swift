import Foundation
import Combine
import HealthKit

struct HealthDay: Identifiable, Sendable {
    let date: Date
    let steps: Int?
    let activeKcal: Double?
    let weightKg: Double?
    let sleep: SleepSummary?

    var id: Date { date }
    var sleepHours: Double? {
        guard let sleep, sleep.asleepSeconds > 0 else { return nil }
        return sleep.asleepSeconds / 3600
    }
    var hasValues: Bool {
        steps != nil || activeKcal != nil || weightKg != nil || sleepHours != nil
    }
}

@MainActor
final class HealthStore: ObservableObject {
    private static let preference = "health.read.enabled"
    private let reader = HealthReader()
    private var query: Task<HealthReport, Never>?
    private var revision = UUID()

    @Published private(set) var days: [HealthDay] = []
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: HealthStore.preference)
    @Published private(set) var loading = false
    @Published private(set) var message: String?

    var today: HealthDay? { days.last.flatMap { Calendar.current.isDateInToday($0.date) ? $0 : nil } }
    var available: Bool { HKHealthStore.isHealthDataAvailable() }

    func connect() async {
        guard available, !loading else { return }
        loading = true
        message = nil
        let token = revision
        do {
            try await reader.requestAccess()
            guard token == revision else { return }
            // HealthKit conceals read permissions. This flag means user intent only.
            enabled = true
            UserDefaults.standard.set(true, forKey: Self.preference)
            loading = false
            await refresh()
        } catch {
            guard token == revision else { return }
            loading = false
            message = "无法完成授权。请解锁设备，并在系统设置中检查「健康」访问权限。"
        }
    }

    func refresh() async {
        guard enabled, !loading else { return }
        guard available else {
            clearCache()
            message = "此设备无法使用 Apple 健康。"
            return
        }
        loading = true
        let token = revision
        let task = Task { [reader] in await reader.load() }
        query = task
        let report = await task.value
        guard token == revision, enabled else { return }
        query = nil
        days = report.days
        message = report.error
        loading = false
    }

    func clearCache() {
        revision = UUID()
        query?.cancel()
        query = nil
        days = []
        message = nil
        loading = false
    }

    func reset() {
        clearCache()
        enabled = false
        UserDefaults.standard.removeObject(forKey: Self.preference)
    }
}

private struct HealthReport: Sendable {
    let days: [HealthDay]
    let error: String?
}

private struct Readings<Value: Sendable>: Sendable {
    var values: [Date: Value] = [:]
    var failed = false

    init(values: [Date: Value]) { self.values = values }
    init(error: Error) {
        // Do not infer permission status from empty results.
        failed = (error as? HKError)?.code != .errorNoData
    }
}

private actor HealthReader {
    private lazy var store = HKHealthStore()
    private let stepType = HKQuantityType(.stepCount)
    private let energyType = HKQuantityType(.activeEnergyBurned)
    private let massType = HKQuantityType(.bodyMass)
    private let sleepType = HKCategoryType(.sleepAnalysis)

    func requestAccess() async throws {
        let types: Set<HKObjectType> = [stepType, energyType, massType, sleepType]
        try await store.requestAuthorization(toShare: [], read: types)
    }

    func load() async -> HealthReport {
        let now = Date()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let dates = (-13...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map { calendar.startOfDay(for: $0) }
        }
        guard dates.count == 14 else {
            return HealthReport(days: [], error: "无法计算本地日期。请检查设备日期和时区。")
        }
        async let steps = quantities(stepType, unit: .count(), dates: dates, now: now)
        async let energy = quantities(energyType, unit: .kilocalorie(), dates: dates, now: now)
        async let weight = quantities(massType, unit: .gramUnit(with: .kilo), dates: dates, now: now, latest: true)
        async let sleep = nights(dates: dates, now: now, calendar: calendar)
        let (s, e, w, n) = await (steps, energy, weight, sleep)
        let days = dates.map { date in
            HealthDay(
                date: date,
                steps: s.values[date].flatMap { Int(exactly: $0.rounded()) },
                activeKcal: e.values[date],
                weightKg: w.values[date],
                sleep: n.values[date]
            )
        }
        let failed = s.failed || e.failed || w.failed || n.failed
        return HealthReport(days: days, error: failed ? "部分记录读取失败。请解锁设备并下拉重试。" : nil)
    }

    // A daily statistics query lets HealthKit reconcile overlapping sources.
    private func quantities(
        _ type: HKQuantityType, unit: HKUnit, dates: [Date], now: Date, latest: Bool = false
    ) async -> Readings<Double> {
        guard let first = dates.first else { return Readings(values: [:]) }
        let range = HKQuery.predicateForSamples(withStart: first, end: now)
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: range),
            options: latest ? .discreteMostRecent : .cumulativeSum,
            anchorDate: first, intervalComponents: DateComponents(day: 1)
        )
        do {
            try Task.checkCancellation()
            let collection = try await query.result(for: store)
            var values: [Date: Double] = [:]
            for day in dates {
                let statistic = collection.statistics(for: day)
                let quantity = latest ? statistic?.mostRecentQuantity() : statistic?.sumQuantity()
                if let value = quantity?.doubleValue(for: unit), value.isFinite, value >= 0 {
                    values[day] = value
                }
            }
            return Readings(values: values)
        } catch {
            return Readings(error: error)
        }
    }

    private func nights(dates: [Date], now: Date, calendar: Calendar) async -> Readings<SleepSummary> {
        guard let first = dates.first, let window = SleepAnalysis.window(for: first, calendar: calendar)
        else { return Readings(values: [:]) }
        let range = HKQuery.predicateForSamples(withStart: window.start, end: now)
        let query = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: sleepType, predicate: range)], sortDescriptors: []
        )
        do {
            try Task.checkCancellation()
            let records = try await query.result(for: store)
            try Task.checkCancellation()
            let samples = records.compactMap { record -> SleepSample? in
                guard let stage = HKCategoryValueSleepAnalysis(rawValue: record.value) else { return nil }
                let phase: SleepPhase
                switch stage {
                case .asleepCore: phase = .core
                case .asleepDeep: phase = .deep
                case .asleepREM: phase = .rem
                case .asleepUnspecified: phase = .unspecified
                case .awake: phase = .awake
                default: return nil // In-bed time is not evidence of sleep.
                }
                return SleepSample(start: record.startDate, end: min(record.endDate, now), phase: phase)
            }
            var values: [Date: SleepSummary] = [:]
            for date in dates {
                try Task.checkCancellation()
                guard let interval = SleepAnalysis.window(for: date, calendar: calendar) else { continue }
                let summary = SleepAnalysis.summarize(samples, in: interval)
                if summary.asleepSeconds > 0 { values[date] = summary }
            }
            return Readings(values: values)
        } catch {
            return Readings(error: error)
        }
    }
}
