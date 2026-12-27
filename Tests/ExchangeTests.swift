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

extension ExchangeTests {
    private var recordedExample: RecordedWorkout {
        let strength = RecordedWorkout.Entry(kilograms: 6, reps: 9, seconds: nil, reserve: "约 2 次")
        let timed = RecordedWorkout.Entry(kilograms: nil, reps: nil, seconds: 42, reserve: nil)
        return RecordedWorkout(exercises: [
            .init(name: "划船", basis: "单侧", sets: [strength]),
            .init(name: "静蹲", basis: "自重", sets: [timed])], dateOnly: true)
    }

    func testRecordedDataSurvivesTransferWithoutPlanDefaults() throws {
        let record = JournalRecord(kind: .workout, date: meal.date, title: "历史", recorded: recordedExample)
        let data = try Exchange(records: [record]).encode()
        let restored = try XCTUnwrap(Exchange.read(data).first)
        XCTAssertEqual(restored, record)
        XCTAssertEqual(restored.recorded?.volume, 54)
        XCTAssertEqual(restored.recorded?.count, 2)
        XCTAssertEqual(restored.recorded?.exercises.last?.sets.first?.label, "42 秒")
        XCTAssertNil(restored.minutes)
        XCTAssertNil(restored.moves)
    }

    func testEnrichLegacySummaryOnce() throws {
        let record = JournalRecord(kind: .workout, date: meal.date, title: "历史", recorded: recordedExample)
        var legacy = record
        legacy.recorded = nil
        XCTAssertEqual(try Exchange.changes(from: [record], to: [legacy]), [record])
        XCTAssertEqual(try Exchange.changes(from: [legacy], to: [record]), [])
        XCTAssertEqual(try Exchange.changes(from: [record, legacy], to: [record]), [])
        legacy.title = "冲突"
        XCTAssertThrowsError(try Exchange.latest([legacy, record]))
    }

    func testMalformedRecordedSetsRejected() {
        XCTAssertFalse(RecordedWorkout.Entry(kilograms: 1, reps: 7, seconds: 30, reserve: nil).valid)
        XCTAssertFalse(RecordedWorkout.Entry(kilograms: nil, reps: nil, seconds: nil, reserve: nil).valid)
        XCTAssertFalse(RecordedWorkout.Entry(kilograms: -2, reps: 3, seconds: nil, reserve: nil).valid)
        var other = meal
        other.recorded = recordedExample
        XCTAssertFalse(other.valid)
        XCTAssertFalse(JournalRecord(kind: .deleted, recorded: recordedExample).valid)
    }
}

extension ExchangeTests {
    func testManualAndPastedPayloadShareValidation() throws {
        let data = try Exchange(records: [meal]).encode()
        let text = "\u{feff}  \n" + String(decoding: data, as: UTF8.self) + "\n"
        let file = try Exchange.manualFile(Data(text.utf8))
        let paste = try Exchange.pasted(text)
        XCTAssertEqual(file, [meal])
        XCTAssertEqual(file, paste)
        XCTAssertEqual(try Exchange.changes(from: paste, to: file), [])
    }

    func testManualImportExplainsWrongDocument() {
        let invalid: [(Data, TransferError)] = [
            (Data([0x50, 0x4b, 0x03, 0x04]), .archive),
            (Data("\n  []".utf8), .chatExport),
            (Data(" \r\n\t".utf8), .blank),
            (Data("https://example.com/download.json".utf8), .invalid),
            (Data(#"{"version":2,"records":[{"kind":"meal"}]}"#.utf8), .invalid)
        ]
        for (data, expected) in invalid {
            XCTAssertThrowsError(try Exchange.manualFile(data)) { XCTAssertEqual($0 as? TransferError, expected) }
        }
    }

    func testManualLimitsAndEmptyStarter() throws {
        XCTAssertThrowsError(try Exchange.pasted(String(repeating: "a", count: Exchange.pasteLimit + 1))) {
            XCTAssertEqual($0 as? TransferError, .pasteLimit)
        }
        XCTAssertThrowsError(try Exchange.manualFile(Data(count: Exchange.byteLimit + 1))) {
            XCTAssertEqual($0 as? TransferError, .size)
        }
        XCTAssertEqual(try Exchange.pasted(#"{"version":2,"records":[]}"#), [])
    }
}
