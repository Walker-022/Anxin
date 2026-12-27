import XCTest
import SwiftData
@testable import Anxin

final class StorageTests: XCTestCase {
    @MainActor func testPersistenceAndErase() throws {
        let db = try LocalStore.open(temporary: true)
        let context = db.mainContext
        context.insert(Meal(date: .now, category: "早餐", name: "测试", total: Nutrition(kcal: 100)))
        context.insert(ChatMemory(text: "偏好早上训练"))
        context.insert(ChatMessage(question: "如何热身？", online: false))
        let moves = [LiftingMove(name: "卧推", sets: [.init(kilograms: 15, reps: 10, reserve: 2)])]
        context.insert(try WorkoutDraft(title: "草稿", moves: moves))
        context.insert(try WorkoutSession(date: .now, title: "历史", durationMinutes: 10, moves: moves))
        context.insert(try WorkoutPlan(title: "计划", moves: [LiftingMove(name: "划船")]))
        try context.save()
        XCTAssertEqual(try ModelContext(db).fetch(FetchDescriptor<Meal>()).first?.kcal, 100)
        try LocalStore.clear(context)
        let other = ModelContext(db)
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<Meal>()), 0)
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<ChatMemory>()), 0)
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<ChatMessage>()), 0)
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<WorkoutDraft>()), 0)
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<WorkoutSession>()), 0)
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<WorkoutPlan>()), 0)
        try LocalStore.clear(context) // Repeated erasure must also succeed.
    }
}

extension StorageTests {
    @MainActor func testRestOwnershipSurvivesDraftReload() throws {
        let db = try LocalStore.open(temporary: true)
        let entry = LiftingSet(kilograms: 20, reps: 10, reserve: 2)
        let moves = [LiftingMove(name: "卧推", sets: [entry])]
        let draft = try WorkoutDraft(title: "推", moves: moves)
        let rest = TrainingRest(until: Date(timeIntervalSinceReferenceDate: 12345), setID: entry.id)
        draft.activeRest = rest
        db.mainContext.insert(draft)
        try db.mainContext.save()
        let second = ModelContext(db)
        let restored = try XCTUnwrap(second.fetch(FetchDescriptor<WorkoutDraft>()).first)
        XCTAssertEqual(restored.activeRest, rest)
        XCTAssertEqual(try WorkoutData.decode(restored.details), moves)
        restored.activeRest = nil
        try second.save()
        let third = ModelContext(db)
        let cleared = try XCTUnwrap(third.fetch(FetchDescriptor<WorkoutDraft>()).first)
        XCTAssertNil(cleared.restUntil)
        XCTAssertNil(cleared.restSetID)
    }
}

extension StorageTests {
    @MainActor func testPortionRestoresFromDatabase() throws {
        let db = try LocalStore.open(temporary: true)
        let meal = Meal(date: .now, category: "午餐", name: "米饭",
                        total: Nutrition(kcal: 174), portionGrams: 150)
        db.mainContext.insert(meal)
        try db.mainContext.save()
        let reader = ModelContext(db)
        let row = try XCTUnwrap(reader.fetch(FetchDescriptor<Meal>()).first)
        let input = MealInput(total: row.total, weight: row.portionGrams)
        XCTAssertTrue(input.perHundred)
        XCTAssertEqual(input.grams, "150")
        XCTAssertEqual(input.values.first, "116")
    }
}
