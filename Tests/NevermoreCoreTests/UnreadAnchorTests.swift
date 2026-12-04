import XCTest
import RavenProtocol
@testable import NevermoreCore

final class UnreadAnchorTests: XCTestCase {
    private let reader = "me@example.com"

    private func message(_ id: String, owner: String, minute: Int, type: String = "Text") -> RavenMessage {
        RavenMessage(raw: .object(["name": .string(id), "channel_id": .string("dm"), "owner": .string(owner),
                                   "message_type": .string(type), "creation": .string("2026-12-04 09:0\(minute):00.000000")]))
    }

    func testSkipsTheReadersOwnNewerReplies() {
        // The reader answered last; Raven counts only the other person's
        // message, so the mark has to start there.
        let page = [message("reply", owner: reader, minute: 3), message("theirs", owner: "alex@example.com", minute: 2), message("older", owner: "alex@example.com", minute: 1)]
        XCTAssertEqual(UnreadAnchor.newest(in: page, user: reader)?.id, "theirs")
    }

    func testSkipsSystemEvents() {
        let page = [message("theirs", owner: "alex@example.com", minute: 1), message("joined", owner: "alex@example.com", minute: 2, type: "System")]
        XCTAssertEqual(UnreadAnchor.newest(in: page, user: reader)?.id, "theirs")
    }

    func testDoesNotTrustRowOrder() {
        let page = [message("older", owner: "alex@example.com", minute: 1), message("theirs", owner: "morgan@example.com", minute: 2), message("reply", owner: reader, minute: 3)]
        XCTAssertEqual(UnreadAnchor.newest(in: page, user: reader)?.id, "theirs")
    }

    func testBreaksCreationTiesByID() {
        let page = [message("b", owner: "alex@example.com", minute: 1), message("a", owner: "alex@example.com", minute: 1)]
        XCTAssertEqual(UnreadAnchor.newest(in: page, user: reader)?.id, "b")
    }

    func testFindsNothingWhenOnlyTheReaderWrote() {
        XCTAssertNil(UnreadAnchor.newest(in: [message("mine", owner: reader, minute: 1)], user: reader))
        XCTAssertNil(UnreadAnchor.newest(in: [], user: reader))
    }
}
