import XCTest

final class SmokeTests: XCTestCase {
    func testMeal() {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["饮食"].waitForExistence(timeout: 12))
        app.tabBars.buttons["饮食"].tap()
        app.buttons["diet.add"].tap()
        let field = app.textFields["meal.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["meal.save"].isEnabled)
        field.tap()
        field.typeText("Apple")
        let calories = app.textFields["meal.0"]
        calories.tap()
        calories.typeText("80")
        app.buttons["meal.save"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Apple'")).firstMatch.waitForExistence(timeout: 5))
    }
}
