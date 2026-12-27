import XCTest
import LinkCore

final class TransientNoticeTests: XCTestCase {
    func testDismissResetsAllObserversOnce() {
        let notice = TransientNotice()
        var messages = [String?]()
        notice.onChange = { [weak notice] in messages.append(notice?.text) }
        notice.show("错误")
        notice.clear()
        notice.clear()
        XCTAssertNil(notice.text)
        XCTAssertEqual(messages, ["错误", nil])
    }

    func testReplacementSurvivesOldDeadline() {
        let notice = TransientNotice()
        notice.show("旧消息", duration: 0.01)
        notice.show("新消息")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
        XCTAssertEqual(notice.text, "新消息")
    }

    func testExpiryUpdatesUIWithoutAnotherOperation() {
        let notice = TransientNotice()
        let expired = expectation(description: "Message expired")
        notice.onChange = { [weak notice] in if notice?.text == nil { expired.fulfill() } }
        notice.show("没有连接", duration: 0.02)
        XCTAssertEqual(notice.text, "没有连接")
        wait(for: [expired], timeout: 1)
        XCTAssertNil(notice.text)
    }
}
