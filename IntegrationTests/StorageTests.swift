import XCTest
import SwiftData
@testable import Anxin

final class StorageTests: XCTestCase {
    @MainActor func testPersistenceAndErase() throws {
        let db = try LocalStore.open(temporary: true)
        let context = db.mainContext
        context.insert(Meal(date: .now, category: "早餐", name: "测试", total: Nutrition(kcal: 100)))
        context.insert(ChatMemory(text: "偏好早上训练"))
        try context.save()
        XCTAssertEqual(try ModelContext(db).fetch(FetchDescriptor<Meal>()).first?.kcal, 100)
        try LocalStore.clear(context)
        let other = ModelContext(db)
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<Meal>()), 0)
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<ChatMemory>()), 0)
    }
}
