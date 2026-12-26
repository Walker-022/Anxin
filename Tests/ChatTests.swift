import XCTest
#if SWIFT_PACKAGE
@testable import AnxinCore
#else
@testable import Anxin
#endif

final class ChatTests: XCTestCase {
    func testValidationCountsUserVisibleCharacters() {
        XCTAssertNil(ChatLogic.clean("  \n", limit: 10))
        XCTAssertEqual(ChatLogic.clean(" 👨‍👩‍👧‍👦 ", limit: 1), "👨‍👩‍👧‍👦")
        XCTAssertNil(ChatLogic.clean("你好", limit: 1))
    }

    func testDefaultRequestIncludesOnlyOneUserMessage() throws {
        let request = ChatLogic.request(question: "举个例子", history: [], memories: [])
        XCTAssertEqual(request.messages.map(\.role), ["system", "user"])
        XCTAssertEqual(request.messages.last?.content, "举个例子")
        let data = try JSONEncoder().encode(request)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["store"] as? Bool, false)
    }

    func testExplicitContextOrderAndPrivilege() {
        let history = (1...5).map { ChatLogic.Turn(question: "q\($0)", answer: "a\($0)") }
        let result = ChatLogic.request(question: "继续", history: history, memories: ["居家训练"])
        XCTAssertEqual(result.messages.count, 11)
        XCTAssertEqual(result.messages[1].content, "q2")
        XCTAssertEqual(result.messages[8].content, "a5")
        XCTAssertEqual(result.messages[9].role, "user")
        XCTAssertTrue(result.messages[9].content.contains("居家训练"))
        XCTAssertEqual(result.messages.last?.content, "继续")
    }

    func testResponseHandlesRefusalAndEmptyAnswer() throws {
        let refusal = #"{"choices":[{"message":{"refusal":" 无法回答 "}}]}"#
        XCTAssertEqual(try JSONDecoder().decode(ChatLogic.Response.self, from: Data(refusal.utf8)).text, "无法回答")
        let empty = #"{"choices":[{"message":{"content":"  "}}]}"#
        XCTAssertNil(try JSONDecoder().decode(ChatLogic.Response.self, from: Data(empty.utf8)).text)
    }

    func testOfflineMemoryDumpCannotEnterCloudHistory() {
        let secret = "只有本机能看到的备注"
        let answer = ChatLogic.offline(question: "你记得什么", memories: [secret])
        XCTAssertTrue(answer.contains(secret))
        XCTAssertNil(ChatLogic.historyTurn(online: false, date: .now, before: nil,
                                           question: "你记得什么", answer: answer))
    }

    func testRetryExcludesLaterAndIncompleteConversations() {
        let retry = Date(timeIntervalSinceReferenceDate: 10)
        func turn(_ delta: Double, _ answer: String?) -> ChatLogic.Turn? {
            ChatLogic.historyTurn(online: true, date: retry.addingTimeInterval(delta), before: retry,
                                  question: "问题", answer: answer)
        }
        XCTAssertNil(turn(1, "后来"))
        XCTAssertNil(turn(0, "同时"))
        XCTAssertNil(turn(-1, nil))
        XCTAssertEqual(turn(-1, "之前")?.answer, "之前")
    }

    func testOfflinePersonalizationAndSafety() {
        XCTAssertTrue(ChatLogic.offline(question: "如何增肌", memories: ["居家训练"]).contains("靠墙俯卧撑"))
        XCTAssertTrue(ChatLogic.offline(question: "推荐午餐", memories: ["素食"]).contains("鹰嘴豆"))
        XCTAssertTrue(ChatLogic.offline(question: "训练后胸痛", memories: []).contains("急救"))
        XCTAssertTrue(ChatLogic.offline(question: "你记得什么", memories: []).contains("还没有"))
    }
}
