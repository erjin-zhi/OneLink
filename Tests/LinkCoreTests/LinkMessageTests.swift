import XCTest
@testable import LinkCore

final class LinkMessageTests: XCTestCase {
    func testFramesSurviveSegmentationAndCoalescing() throws {
        let reading = try XCTUnwrap(Observation(reading: [.init(id: UUID().uuidString, asleep: true)]))
        let id = UUID()
        let frames: [LinkMessage] = [.hello(name: "书房\nMac", pairing: true), .confirm, .screens(reading),
                                     .request(id: id, wake: false), .reply(id: id, reading: reading),
                                     .failure(id: id, reason: .denied), .forgotten]
        let bytes = try frames.map(LinkBuffer.encode).reduce(Data(), +)
        for step in [1, 3, 64, bytes.count] {
            var buffer = LinkBuffer(), output = [LinkMessage]()
            for start in stride(from: 0, to: bytes.count, by: step) {
                output += try buffer.receive(bytes[start..<min(start + step, bytes.count)])
            }
            XCTAssertEqual(output, frames)
        }
    }

    func testRejectOversizedOrUnknownOperations() throws {
        var buffer = LinkBuffer()
        XCTAssertTrue(try buffer.receive(Data(repeating: 1, count: LinkBuffer.limit)).isEmpty)
        XCTAssertThrowsError(try buffer.receive(Data([1])))
        buffer = LinkBuffer()
        XCTAssertThrowsError(try buffer.receive(Data("{\"exec\":{}}\n".utf8)))
    }

    func testBothSidesMustApproveSameConnection() {
        var a = PairApproval(), b = PairApproval()
        a.acceptRemote()
        a.acceptRemote()
        b.acceptLocal()
        b.acceptLocal()
        XCTAssertFalse(a.complete)
        XCTAssertFalse(b.complete)
        a.acceptLocal()
        b.acceptRemote()
        XCTAssertTrue(a.complete)
        XCTAssertTrue(b.complete)
        XCTAssertFalse(PairApproval().complete)
    }
}
