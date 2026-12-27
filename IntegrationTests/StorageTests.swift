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

extension StorageTests {
    @MainActor func testTwoDatabasesRoundTripAndDeletion() throws {
        let first = try LocalStore.open(temporary: true)
        let second = try LocalStore.open(temporary: true)
        let a = first.mainContext
        let b = second.mainContext
        a.insert(ChatMemory(text: "private"))
        let item = Meal(date: .now, category: "早餐", name: "测试", total: Nutrition(kcal: 100))
        a.insert(item)
        let moves = [LiftingMove(name: "卧推", sets: [.init(kilograms: 35, reps: 8, reserve: 1)])]
        a.insert(try WorkoutSession(date: .now, title: "训练", durationMinutes: 10, moves: moves))
        try a.save()
        let payload = try Exchange(records: Journal.snapshot(a)).encode()
        XCTAssertFalse(String(decoding: payload, as: UTF8.self).contains("private"))
        let imported = try Exchange.read(payload)
        try Journal.apply(imported, to: b)
        try Journal.apply(imported, to: b)
        XCTAssertEqual(try b.fetchCount(FetchDescriptor<Meal>()), 1)
        XCTAssertEqual(try b.fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        XCTAssertTrue(try Exchange.changes(from: Journal.snapshot(b), to: Journal.snapshot(a)).isEmpty)
        let id = try XCTUnwrap(item.syncID)
        a.insert(RemovedRecord(key: id, revision: item.revision))
        a.delete(item)
        try a.save()
        try Journal.apply(Journal.snapshot(a), to: b)
        try Journal.apply(imported, to: b)
        XCTAssertEqual(try b.fetchCount(FetchDescriptor<Meal>()), 0)
        XCTAssertEqual(try b.fetchCount(FetchDescriptor<RemovedRecord>()), 1)
        try LocalStore.clear(b)
        XCTAssertEqual(try b.fetchCount(FetchDescriptor<RemovedRecord>()), 0)
    }

    @MainActor func testNotesPreserveMissingData() throws {
        let db = try LocalStore.open(temporary: true)
        let rows = [JournalRecord(kind: .workout, date: .now, title: "走路"),
                    JournalRecord(kind: .meal, date: .now, title: "水果", category: "加餐")]
        try Journal.apply(rows, to: db.mainContext)
        let saved = try Journal.snapshot(db.mainContext)
        XCTAssertEqual(saved.count, 2)
        XCTAssertTrue(saved.allSatisfy { $0.moves == nil && $0.minutes == nil && $0.nutrition == nil })
    }
}

extension StorageTests {
    func testCoordinatedFileRead() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let row = JournalRecord(kind: .workout, date: Date(timeIntervalSince1970: 1_700_000_000), title: "骑行")
        try Exchange(records: [row]).encode().write(to: url, options: .atomic)
        let io = FolderIO()
        let imported = try await io.readFile(url)
        XCTAssertEqual(imported, [row])
        try Data("{}".utf8).write(to: url, options: .atomic)
        do {
            _ = try await io.readFile(url)
            XCTFail("Invalid data accepted")
        } catch TransferError.invalid {}
    }
}

extension StorageTests {
    @MainActor func testRecordedSessionRestoresAfterSummaryUpgrade() throws {
        let db = try LocalStore.open(temporary: true)
        let when = Date(timeIntervalSince1970: 1_600_000_000)
        var row = JournalRecord(kind: .workout, date: when, title: "历史训练")
        try Journal.apply([row], to: db.mainContext)
        let hold = RecordedWorkout.Entry(kilograms: nil, reps: nil, seconds: 45, reserve: nil)
        let lift = RecordedWorkout.Entry(kilograms: 8, reps: 7, seconds: nil, reserve: nil)
        row.recorded = RecordedWorkout(exercises: [
            .init(name: "静蹲", basis: "自重", sets: [hold]),
            .init(name: "划船", basis: "单侧", sets: [lift])], dateOnly: true)
        try Journal.apply([row], to: db.mainContext)
        let reader = ModelContext(db)
        let saved = try XCTUnwrap(reader.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(saved.setCount, 2)
        XCTAssertEqual(saved.volume, 56)
        XCTAssertEqual(try Journal.snapshot(reader), [row])
    }
}

extension StorageTests {
    @MainActor func testMislabelledDownloadAndPasteUseSamePreview() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json.txt")
        defer { try? FileManager.default.removeItem(at: url) }
        let row = JournalRecord(kind: .meal, date: Date(timeIntervalSince1970: 1_600_000_000),
                                title: "示例", category: "午餐", nutrition: Nutrition(kcal: 150))
        let payload = try Exchange(records: [row]).encode()
        try payload.write(to: url)
        let reader = FolderIO()
        let file = try await reader.readFile(url)
        let pasted = try await reader.readText(String(decoding: payload, as: UTF8.self))
        let db = try LocalStore.open(temporary: true)
        let context = db.mainContext
        XCTAssertEqual(file, pasted)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meal>()), 0)
        try Journal.apply(file, to: context)
        try Journal.apply(pasted, to: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meal>()), 1)
    }
}
