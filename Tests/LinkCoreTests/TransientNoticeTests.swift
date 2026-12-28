import XCTest
import LinkCore

final class TransientNoticeTests: XCTestCase {
    func testMenuSummaryTracksOnlyTheCurrentNotice() {
        let notice = TransientNotice()
        notice.show("请在两台 Mac 上核对配对码。", menuTitle: "需要重新配对…")
        XCTAssertEqual(notice.text, "请在两台 Mac 上核对配对码。")
        XCTAssertEqual(notice.menuTitle, "需要重新配对…")
        notice.show("连接失败")
        XCTAssertNil(notice.menuTitle)
        notice.show("收到新申请", menuTitle: "查看申请…")
        notice.clear()
        XCTAssertNil(notice.menuTitle)
    }

    func testSuccessAndInformationReplaceWarningArtwork() {
        let notice = TransientNotice()
        notice.show("连接失败", kind: .warning)
        XCTAssertEqual(notice.kind.symbol, "exclamationmark.triangle")
        notice.show("已自动解锁", kind: .success)
        XCTAssertEqual(notice.kind.symbol, "checkmark.circle")
        notice.show("等待审核")
        XCTAssertEqual(notice.kind.symbol, "info.circle")
        notice.show("未能解锁", kind: .warning)
        notice.clear()
        XCTAssertEqual(notice.kind, .information)
    }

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
