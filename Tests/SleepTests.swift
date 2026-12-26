import Foundation
import XCTest
#if SWIFT_PACKAGE
@testable import AnxinCore
#else
@testable import Anxin
#endif

final class SleepTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private var window: DateInterval { DateInterval(start: start, duration: 3600) }

    private func sample(_ a: TimeInterval, _ b: TimeInterval, _ phase: SleepPhase) -> SleepSample {
        SleepSample(start: start.addingTimeInterval(a), end: start.addingTimeInterval(b), phase: phase)
    }

    func testUnsortedDuplicateSourcesAndWakefulness() {
        let value = SleepAnalysis.summarize([
            sample(3000, 3600, .rem), sample(0, 1800, .core),
            sample(900, 1200, .awake), sample(0, 3600, .unspecified),
            sample(0, 1800, .core), sample(1800, 2400, .deep)
        ], in: window)
        XCTAssertEqual(value.asleepSeconds, 3300)
        XCTAssertEqual(value.seconds, [.awake: 300, .rem: 600, .deep: 600, .core: 1500, .unspecified: 600])
    }

    func testConflictingSpecificStagesLosePrecisionNotTime() {
        let value = SleepAnalysis.summarize([
            sample(0, 1800, .core), sample(1200, 2400, .deep)
        ], in: window)
        XCTAssertEqual(value.asleepSeconds, 2400)
        XCTAssertEqual(value.seconds, [.core: 1200, .deep: 600, .unspecified: 600])
    }

    func testClipsAcrossBoundariesAndIgnoresInvalidSamples() {
        let value = SleepAnalysis.summarize([
            sample(-100, 600, .core), sample(3300, 4000, .deep), sample(1000, 500, .rem),
            sample(0, 0, .rem), sample(3600, 5000, .core), sample(-200, -10, .awake)
        ], in: window)
        XCTAssertEqual(value.seconds, [.core: 600, .deep: 300])
        XCTAssertEqual(value.asleepSeconds, 900)
        XCTAssertEqual(SleepAnalysis.summarize([], in: window).asleepSeconds, 0)
        XCTAssertEqual(SleepAnalysis.summarize([sample(0, 120, .awake)], in: window).asleepSeconds, 0)
    }

    func testWeeklyComparisonKeepsGapsOnTheirOriginalDates() throws {
        let sleep = try XCTUnwrap(SleepWeek(dailySeconds: [
            7200, 3600, 7200, nil, nil, nil, 3600,
            3600, 7200, nil, nil, 7200, 10800, nil
        ]))
        XCTAssertEqual(sleep.count, 4)
        XCTAssertEqual(sleep.mean, 7200)
        XCTAssertEqual(sleep.change, 1800)
        XCTAssertEqual(sleep.spread, 7200)
    }

    func testWeeklyComparisonSuppressesSparseOrInvalidDurations() throws {
        XCTAssertNil(SleepWeek(dailySeconds: []))
        XCTAssertNil(SleepWeek(dailySeconds: Array(repeating: nil, count: 14)))
        let sleep = try XCTUnwrap(SleepWeek(dailySeconds: [
            3600, 3600, 3600, nil, nil, nil, 3600,
            .nan, .infinity, 0, nil, -60, 7200, 3600
        ]))
        XCTAssertEqual(sleep.mean, 5400)
        XCTAssertNil(sleep.change)
        XCTAssertNil(sleep.spread)
    }

    func testEveryCombinationOfSimultaneousStages() {
        let phases = SleepPhase.allCases
        for mask in 0..<(1 << phases.count) {
            let active = Set(phases.filter { mask & (1 << $0.rawValue) != 0 })
            let samples = active.map { sample(100, 200, $0) }
            let result = SleepAnalysis.summarize(samples + samples, in: window)
            let specific = active.intersection([.core, .deep, .rem])
            if active.isEmpty {
                XCTAssertTrue(result.seconds.isEmpty)
            } else if active.contains(.awake) {
                XCTAssertEqual(result.seconds, [.awake: 100])
            } else if specific.count == 1, let phase = specific.first {
                XCTAssertEqual(result.seconds, [phase: 100])
            } else {
                XCTAssertEqual(result.seconds, [.unspecified: 100])
            }
        }
    }

    func testBatchMatchesIndividualWindowsDuringClockChanges() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let anchor = try XCTUnwrap(cal.date(from: DateComponents(year: 2025, month: 3, day: 9)))
        let dates = try (-7...6).map { try XCTUnwrap(cal.date(byAdding: .day, value: $0, to: anchor)) }
        let boundary = try XCTUnwrap(SleepAnalysis.window(for: anchor, calendar: cal)).end
        func interval(_ a: Double, _ b: Double, _ phase: SleepPhase) -> SleepSample {
            SleepSample(start: boundary.addingTimeInterval(a), end: boundary.addingTimeInterval(b), phase: phase)
        }
        let samples = [interval(0, 3600, .deep), interval(-3600, 0, .rem),
                       interval(-90000, 96000, .unspecified), interval(-600, 120, .awake),
                       interval(100, 10, .core), interval(850000, 860000, .deep)]
        let results = try SleepAnalysis.daily(samples, dates: dates, calendar: cal)
        for day in dates {
            let window = try XCTUnwrap(SleepAnalysis.window(for: day, calendar: cal))
            let expected = SleepAnalysis.summarize(samples, in: window)
            XCTAssertEqual(results[day]?.seconds ?? [:], expected.seconds)
        }
        XCTAssertEqual(results[anchor]?.seconds[.rem], 3000)
        XCTAssertNil(results[anchor]?.seconds[.deep])
        XCTAssertTrue(try SleepAnalysis.daily(samples, dates: [], calendar: cal).isEmpty)
    }

    func testLocalEveningWindowsRespectDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, day, hours) in [(3, 9, 23), (11, 2, 25)] {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: month, day: day)))
            let window = try XCTUnwrap(SleepAnalysis.window(for: date, calendar: calendar))
            XCTAssertEqual(window.duration, TimeInterval(hours * 3600))
            let nextDate = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: date))
            let next = try XCTUnwrap(SleepAnalysis.window(for: nextDate, calendar: calendar))
            XCTAssertEqual(window.end, next.start)
            XCTAssertEqual(calendar.component(.hour, from: window.start), 18)
        }
    }
}
