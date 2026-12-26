import XCTest
#if SWIFT_PACKAGE
@testable import AnxinCore
#else
@testable import Anxin
#endif

final class NutritionTests: XCTestCase {
    func testLabels() {
        XCTAssertEqual(Nutrition.parse(" 2,56 "), 2.56)
        XCTAssertEqual(Nutrition.parse(""), 0)
        for value in ["1.2.3", "-12", "inf", "1e9", "3克", "NaN"] {
            XCTAssertNil(Nutrition.parse(value))
        }
        XCTAssertFalse(Nutrition().valid)
        XCTAssertFalse(Nutrition(kcal: 20001).valid)
        XCTAssertFalse(Nutrition(kcal: 33, fat: .nan).valid)
        XCTAssertTrue(FoodPortion.examples.allSatisfy { $0.perHundred.valid })
        XCTAssertEqual(Nutrition(protein: 31).scaled(by: 1.5).protein, 46.5)
    }

    func testWeekAcrossSpringClockChange() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let end = try XCTUnwrap(cal.date(from: DateComponents(year: 2025, month: 3, day: 10)))
        let data = Nutrition.week(ending: end, entries: [
            (end, Nutrition(protein: 14)), (end.addingTimeInterval(-1), Nutrition(kcal: 4)),
            (end.addingTimeInterval(-3600), Nutrition(kcal: 3)), (end.addingTimeInterval(-86400), Nutrition(kcal: 99)),
            (end.addingTimeInterval(86400), Nutrition(kcal: 112))
        ], calendar: cal)
        XCTAssertEqual(data.map { $0.total.kcal }, [0, 0, 0, 0, 99, 7, 0])
        XCTAssertEqual(data.last?.total.protein, 14)
    }

    func testRoutesAndReport() throws {
        XCTAssertNil(Destination(link: try XCTUnwrap(URL(string: "https://settings"))))
        XCTAssertEqual(Destination(link: try XCTUnwrap(URL(string: "anxin://brief"))), .brief)
        let missing = DailyBrief(sleepHours: nil, yesterday: nil, workouts: 0, trainedYesterday: false)
        XCTAssertTrue(missing.details.first?.contains("暂无") == true)
        let tired = DailyBrief(sleepHours: 5.999, yesterday: Nutrition(protein: 42), workouts: 2, trainedYesterday: true)
        XCTAssertTrue(tired.details[0].contains("6 小时 0 分钟"))
        XCTAssertTrue(tired.details[2].contains("42"))
    }
}
