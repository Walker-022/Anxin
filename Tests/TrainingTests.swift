import XCTest
#if SWIFT_PACKAGE
@testable import AnxinCore
#else
@testable import Anxin
#endif

final class TrainingTests: XCTestCase {
    private let top = LiftingSet(kilograms: 32.5, reps: 12, reserve: 2)
    private let good = LiftingSet(kilograms: 32.5, reps: 13, reserve: 3)

    func testVolumeAndProgression() {
        var move = LiftingMove(name: "卧推", goal: 2)
        XCTAssertEqual(move.nextStep, .start)
        move.sets = [top]
        XCTAssertEqual(move.nextStep, .complete)
        move.sets.append(good)
        XCTAssertEqual(move.volume, 812.5)
        XCTAssertEqual(move.nextStep, .addWeight)
        move.sets[1] = LiftingSet(kilograms: 32.5, reps: 11, reserve: 2)
        XCTAssertEqual(move.nextStep, .addReps)
        move.sets[1] = LiftingSet(kilograms: 30, reps: 12, reserve: 3)
        XCTAssertEqual(move.nextStep, .maintain)
        move.sets[1] = LiftingSet(kilograms: 32.5, reps: 12, reserve: 0)
        XCTAssertEqual(move.nextStep, .ease)
    }

    func testBodyweightAndInvalidInputs() {
        let bodyweight = LiftingMove(name: "俯卧撑", goal: 1, sets: [.init(kilograms: 0, reps: 15, reserve: 4)])
        XCTAssertEqual(bodyweight.nextStep, .maintain)
        XCTAssertEqual(bodyweight.volume, 0)
        XCTAssertFalse(TrainingMath.valid([bodyweight, LiftingMove(name: " 俯卧撑 ")]))
        XCTAssertFalse(TrainingMath.valid([LiftingMove(name: "卧推", lower: 99)]))
        XCTAssertFalse(LiftingSet(kilograms: .nan, reps: 10, reserve: 2).valid)
        XCTAssertEqual(TrainingMath.load(" 12,25 "), 12.25)
        XCTAssertEqual(TrainingMath.load("0"), 0)
        for input in ["", "1e2", "∞", "-1", "1,2.5", "1000.01", "0.001"] {
            XCTAssertNil(TrainingMath.load(input))
        }
    }

    func testRoundTripAndDuplicateSet() throws {
        var move = LiftingMove(name: "划船", sets: [top, good])
        let data = try JSONEncoder().encode([move])
        XCTAssertEqual(try JSONDecoder().decode([LiftingMove].self, from: data), [move])
        move.sets.append(top)
        XCTAssertFalse(move.valid)
    }

    func testSevenLocalDaysAcrossSpringClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 3, day: 10, hour: 12)))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 3, day: 4)))
        let week = TrainingMath.week([(start.addingTimeInterval(-1), 12), (start, 3),
                                     (now, 5), (now, 100), (now.addingTimeInterval(1), 8)],
                                     through: now, calendar: calendar)
        XCTAssertEqual(week.map { $0.volume }, [3, 0, 0, 0, 0, 0, 105])
    }
}
