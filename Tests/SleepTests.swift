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
