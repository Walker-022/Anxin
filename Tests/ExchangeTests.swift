import XCTest
#if SWIFT_PACKAGE
@testable import AnxinCore
#else
@testable import Anxin
#endif

final class ExchangeTests: XCTestCase {
    let meal = JournalRecord(modified: 5, kind: .meal, date: Date(timeIntervalSince1970: 1000000),
                             title: "早餐", category: "早餐", nutrition: Nutrition(kcal: 300), grams: 150)

    func testRoundTripAndRepeat() throws {
        let move = LiftingMove(name: "深蹲", sets: [.init(kilograms: 50, reps: 10, reserve: 2)])
        let workout = JournalRecord(kind: .workout, date: meal.date, title: "腿", minutes: 20, moves: [move])
        let sample = [meal, workout]
        let decoded = try Exchange.read(Exchange(records: sample).encode())
        XCTAssertEqual(sample, decoded)
        XCTAssertTrue(try Exchange.changes(from: decoded, to: sample).isEmpty)
    }

    func testLatestWinsRegardlessOfOrder() throws {
        var change = meal
        change.modified = 6
        change.grams = 200
        XCTAssertEqual(try Exchange.changes(from: [change, meal, change], to: [meal]), [change])
        XCTAssertEqual(try Exchange.changes(from: [meal], to: [change]), [])
    }

    func testDeletionIsStable() throws {
        let gone = JournalRecord(id: meal.id, modified: 7, kind: .deleted)
        XCTAssertEqual(try Exchange.changes(from: [gone], to: [meal]), [gone])
        XCTAssertEqual(try Exchange.changes(from: [meal], to: [gone]), [])
    }

    func testConflictsFailClosed() {
        var other = meal
        other.title = "晚餐"
        XCTAssertThrowsError(try Exchange.changes(from: [other], to: [meal]))
        let bad = JournalRecord(id: meal.id, modified: 10, kind: .workout, date: meal.date, title: "训练")
        XCTAssertThrowsError(try Exchange.changes(from: [bad], to: [meal]))
    }

    func testNoInventedSetsOrCalories() throws {
        let rows = [JournalRecord(kind: .workout, date: meal.date, title: "慢跑"),
                    JournalRecord(kind: .meal, date: meal.date, title: "沙拉", category: "未分餐")]
        XCTAssertEqual(try Exchange.read(Exchange(records: rows).encode()), rows)
    }

    func testBriefRespectsUnknownNutrition() {
        let brief = DailyBrief(sleepHours: nil, yesterday: Nutrition(), workouts: 0, trainedYesterday: false)
        XCTAssertTrue(brief.details.contains { $0.contains("尚未填写营养量") })
    }

    func testInvalidFields() {
        var bad = meal
        bad.grams = -1
        XCTAssertFalse(bad.valid)
        bad = meal
        bad.nutrition = Nutrition(kcal: .infinity)
        XCTAssertFalse(bad.valid)
        bad = meal
        bad.modified = Int64.max
        XCTAssertFalse(bad.valid)
        bad = meal
        bad.date = .distantFuture
        XCTAssertFalse(bad.valid)
        bad = meal
        bad.minutes = 2
        XCTAssertFalse(bad.valid)
        XCTAssertThrowsError(try Exchange.read(Data(#"{"version":3,"records":[]}"#.utf8)))
        XCTAssertThrowsError(try Exchange.read(Data(count: Exchange.byteLimit + 1)))
    }

    func testConversationOnlyUserTextAndActiveBranch() throws {
        let key = UUID()
        func node(_ role: String, _ id: UUID = UUID(), _ parent: String) -> [String: Any] {
            ["parent": parent, "message": ["id": id.uuidString, "author": ["role": role],
             "create_time": 1000, "content": ["parts": ["早餐吃了面包"]]] as [String: Any]]
        }
        let mapping = ["selected": node("assistant", UUID(), "user"), "user": node("user", key, "selected"),
                       "hidden": node("user", UUID(), "")]
        let chat: [String: Any] = ["current_node": "selected", "mapping": mapping]
        let data = try JSONSerialization.data(withJSONObject: [chat, chat])
        XCTAssertEqual(try HistoryCandidate.scan(data).map(\.id), [key])
    }

    func testCSVQuotesAndNeutralizesFormulas() {
        XCTAssertEqual(ReviewCSV.field(" =1+1"), "\"'=1+1\"")
        XCTAssertEqual(ReviewCSV.field("A,\"B\""), "\"A,\"\"B\"\"\"")
    }

    func testLegacyLinkIsRetired() throws {
        XCTAssertNil(Destination(link: try XCTUnwrap(URL(string: "anxin://chat"))))
        XCTAssertEqual(Destination(link: try XCTUnwrap(URL(string: "anxin://sync"))), .sync)
    }
}
