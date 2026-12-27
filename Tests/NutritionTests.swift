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

extension NutritionTests {
    func testMealDayFollowsTodayButRetainsPastSelection() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let before = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 23, minute: 59)))
        let after = before.addingTimeInterval(120)
        var day = MealDay(now: before)
        day.refresh(now: after, calendar: calendar)
        XCTAssertEqual(day.date, after)
        day.select(before, now: after, calendar: calendar)
        day.refresh(now: after.addingTimeInterval(86400), calendar: calendar)
        XCTAssertEqual(day.date, before)
    }

    func testMealDayClampsFutureAndResumesTracking() {
        var day = MealDay()
        let now = Date(timeIntervalSinceReferenceDate: 0)
        day.select(now.addingTimeInterval(86400), now: now)
        XCTAssertEqual(day.date, now)
        let later = now.addingTimeInterval(3 * 86400)
        day.refresh(now: later)
        XCTAssertEqual(day.date, later)
    }

    func testPendingReminderAndDraftStaySeparate() {
        var time = MorningSchedule(saved: 480)
        time.reconcile(hour: 9, minute: 15)
        XCTAssertEqual(time.draft, 555)
        time.draft = 690
        time.reconcile(hour: 9, minute: 15)
        XCTAssertEqual(time.scheduled, 555)
        XCTAssertEqual(time.draft, 690)
        time.reconcile(hour: 11, minute: 30)
        XCTAssertEqual(time.scheduled, 690)
        time.reconcile(hour: nil, minute: nil)
        XCTAssertNil(time.scheduled)
        XCTAssertEqual(time.draft, 690)
    }

    func testReminderRejectsCorruptTimesAndSupportsMidnight() {
        var time = MorningSchedule(saved: -1)
        XCTAssertEqual(time.draft, 480)
        time.reconcile(hour: 24, minute: 0)
        XCTAssertNil(time.scheduled)
        time.reconcile(hour: 0, minute: 60)
        XCTAssertNil(time.scheduled)
        time.reconcile(hour: 0, minute: 0)
        XCTAssertEqual(time.scheduled, 0)
        XCTAssertEqual(time.draft, 0)
    }
}

final class HealthReadSessionTests: XCTestCase {
    func testLockedLaunchAndBackgroundCannotStartReads() throws {
        var session = HealthReadSession()
        XCTAssertNil(session.token)
        session.resume(unlocked: false)
        XCTAssertNil(session.token)
        session.resume(unlocked: true)
        let first = try XCTUnwrap(session.token)
        session.suspend()
        XCTAssertNil(session.token)
        XCTAssertFalse(session.accepts(first))
        session.invalidateReads()
        XCTAssertNil(session.token)
    }

    func testReturnFromBackgroundDiscardsPriorResults() throws {
        var session = HealthReadSession()
        session.resume(unlocked: true)
        let old = try XCTUnwrap(session.token)
        session.suspend()
        session.resume(unlocked: true)
        let current = try XCTUnwrap(session.token)
        XCTAssertFalse(session.accepts(old))
        XCTAssertTrue(session.accepts(current))
        session.resume(unlocked: false)
        XCTAssertFalse(session.accepts(current))
    }

    func testAuthorizationSheetDoesNotInvalidateButDisconnectDoes() throws {
        var session = HealthReadSession()
        session.resume(unlocked: true)
        let request = try XCTUnwrap(session.token)
        session.resume(unlocked: true)
        XCTAssertTrue(session.accepts(request))
        session.invalidateReads()
        XCTAssertFalse(session.accepts(request))
        XCTAssertNotNil(session.token)
    }
}

final class MealInputTests: XCTestCase {
    func testLabelSurvivesReopeningAndResizing() throws {
        var input = MealInput(total: Nutrition(kcal: 165, protein: 31), weight: 100)
        input.grams = "150"
        let saved = try XCTUnwrap(input.total)
        XCTAssertEqual(saved, Nutrition(kcal: 247.5, protein: 46.5))
        var reopened = MealInput(total: saved, weight: input.weight)
        XCTAssertTrue(reopened.perHundred)
        XCTAssertEqual(reopened.values, ["165", "31", "0", "0"])
        reopened.grams = "50,5"
        XCTAssertEqual(try XCTUnwrap(reopened.total).protein, 15.655, accuracy: 0.000001)
    }

    func testChangingModesDoesNotChangeConsumption() {
        let saved = Nutrition(kcal: 123.4, protein: 17.522, carbs: 3.3, fat: 0.000001)
        var input = MealInput(total: saved, weight: 73)
        for _ in 0..<20 {
            XCTAssertTrue(input.switchMode(false))
            XCTAssertEqual(input.total, saved)
            XCTAssertTrue(input.switchMode(true))
            XCTAssertEqual(input.total, saved)
        }
        input.values[0] = "200"
        XCTAssertEqual(input.total?.kcal, 146)
    }

    func testInvalidPortionCannotBeSilentlyReinterpreted() {
        var input = MealInput(total: Nutrition(kcal: 100), weight: 100)
        for bad in ["", "0", "-3", "0.001", "1e3", "10001"] {
            input.grams = bad
            XCTAssertNil(input.total)
            XCTAssertFalse(input.switchMode(false))
            XCTAssertTrue(input.perHundred)
        }
        input.grams = "80"
        input.values[0] = "1.2.3"
        XCTAssertNil(input.total)
        XCTAssertFalse(input.switchMode(false))
    }

    func testLegacyMealAndBlankFields() {
        let legacy = MealInput(total: Nutrition(kcal: 20))
        XCTAssertFalse(legacy.perHundred)
        XCTAssertEqual(legacy.total?.kcal, 20)
        var input = MealInput()
        XCTAssertTrue(input.switchMode(true))
        input.grams = "200"
        input.values[0] = "125"
        XCTAssertTrue(input.switchMode(false))
        XCTAssertEqual(input.values, ["250", "", "", ""])
        XCTAssertEqual(input.total?.kcal, 250)
    }
}
