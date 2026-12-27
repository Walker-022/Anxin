import XCTest

final class SmokeTests: XCTestCase {
    func testMeal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertFalse(app.tabBars.buttons["对话"].exists)
        XCTAssertTrue(app.tabBars.buttons["同步"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.tabBars.buttons["饮食"].waitForExistence(timeout: 12))
        app.tabBars.buttons["饮食"].tap()
        app.buttons["diet.add"].tap()
        let field = app.textFields["meal.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["meal.save"].isEnabled)
        field.tap()
        field.typeText("Apple")
        let calories = app.textFields["meal.0"]
        calories.tap()
        calories.typeText("80")
        app.buttons["meal.save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 15))
        let row = app.buttons["diet.mealRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
        let savedName = app.textFields.matching(identifier: "meal.name")
            .matching(NSPredicate(format: "value == %@", "Apple")).firstMatch
        XCTAssertTrue(savedName.waitForExistence(timeout: 15))
        XCTAssertEqual(app.textFields["meal.0"].value as? String, "80")
        XCTAssertTrue(app.buttons["meal.save"].isEnabled)
    }
}

extension SmokeTests {
    func testLocalImportOptionsAndInvalidText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let sync = app.tabBars.buttons["同步"]
        XCTAssertTrue(sync.waitForExistence(timeout: 30))
        sync.tap()
        XCTAssertTrue(app.buttons["sync.import"].waitForExistence(timeout: 20))
        app.buttons["sync.paste"].tap()
        let field = app.textViews.firstMatch
        guard field.waitForExistence(timeout: 30) else {
            XCTFail("Paste editor missing. " + app.debugDescription)
            return
        }
        let review = app.buttons["sync.review"]
        XCTAssertFalse(review.isEnabled)
        field.tap()
        field.typeText("notjson")
        review.tap()
        let error = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "无法识别安心数据")).firstMatch
        guard error.waitForExistence(timeout: 20) else {
            XCTFail("Validation message missing. " + app.debugDescription)
            return
        }
        XCTAssertTrue(field.exists)
    }
}
