import Foundation
import Testing
import RavenProtocol
@testable import NevermoreCore

// Swift Testing's macros cannot call mutating methods, so each step runs
// on its own line and the macros check the results.

private let start = Date(timeIntervalSince1970: 1_000_000)

private func ticket(_ book: inout ThreadSummaryBook, _ threadID: String) throws -> ThreadSummaryBook.Ticket {
    let issued = book.begin(threadID, now: start)
    return try #require(issued)
}

@Test func threadSummaryTitlesCountReplies() {
    #expect(ThreadSummary.title(replyCount: 0) == "No replies yet")
    #expect(ThreadSummary.title(replyCount: 1) == "1 reply")
    #expect(ThreadSummary.title(replyCount: 3) == "3 replies")
    #expect(ThreadSummary(replyCount: -2, participants: []).replyCount == 0)
}

@Test func threadDetailsParseCountAndOrderMembersRootAuthorFirst() throws {
    let details: JSONValue = .object([
        "message_count": .number(3),
        "members": .object(["zed@x": .object([:]), "goodfred@x": .object([:]), "lukas@x": .object([:])]),
    ])
    let summary = try #require(ThreadSummary.parse(details: details, rootAuthor: "lukas@x"))
    #expect(summary.replyCount == 3)
    #expect(summary.participants == ["lukas@x", "goodfred@x", "zed@x"])
    // An author who is not a member does not appear.
    #expect(ThreadSummary.parse(details: details, rootAuthor: "gone@x")?.participants == ["goodfred@x", "lukas@x", "zed@x"])
}

@Test func malformedThreadDetailsAreNotReadAsAnEmptyThread() {
    #expect(ThreadSummary.parse(details: .object(["members": .object([:])]), rootAuthor: nil) == nil)
    #expect(ThreadSummary.parse(details: .object(["message_count": .string("three")]), rootAuthor: nil) == nil)
    #expect(ThreadSummary.parse(details: .object(["message_count": .number(-1)]), rootAuthor: nil) == nil)
    #expect(ThreadSummary.parse(details: .null, rootAuthor: nil) == nil)
}

@Test func aThreadIsAskedAboutOnceUntilItAnswers() throws {
    var book = ThreadSummaryBook()
    #expect(book.summary(for: "t") == nil)
    let first = try ticket(&book, "t")
    let duplicate = book.begin("t", now: start)
    #expect(duplicate == nil, "a second request for the same thread waits for the first")
    let changed = book.finish(first, with: ThreadSummary(replyCount: 2, participants: ["a"]))
    #expect(changed)
    #expect(book.summary(for: "t") == ThreadSummary(replyCount: 2, participants: ["a"]))
    #expect(!book.needsRequest("t", now: start), "a fresh answer is not asked for again")
}

@Test func liveRepliesPatchOnlyThreadsAlreadyAskedAbout() throws {
    var book = ThreadSummaryBook()
    let unseen = book.applyReply(threadID: "unseen", replyCount: 7)
    #expect(!unseen)
    #expect(book.summary(for: "unseen") == nil)

    let request = try ticket(&book, "t")
    book.finish(request, with: ThreadSummary(replyCount: 2, participants: ["a", "b"]))
    let patched = book.applyReply(threadID: "t", replyCount: 3)
    #expect(patched)
    #expect(book.summary(for: "t") == ThreadSummary(replyCount: 3, participants: ["a", "b"]))
    let repeated = book.applyReply(threadID: "t", replyCount: 3)
    #expect(!repeated, "an unchanged count changes nothing on screen")
}

@Test func anEventDuringARequestBeatsTheRequestsOlderCount() throws {
    var book = ThreadSummaryBook()
    let first = try ticket(&book, "t")
    book.finish(first, with: ThreadSummary(replyCount: 1, participants: ["a"]))
    book.connectionBroke()
    let refetch = try ticket(&book, "t")
    // A reply lands while the refetch is out; the server answered earlier.
    book.applyReply(threadID: "t", replyCount: 5)
    book.finish(refetch, with: ThreadSummary(replyCount: 4, participants: ["a", "b"]))
    #expect(book.summary(for: "t") == ThreadSummary(replyCount: 5, participants: ["a", "b"]))
}

@Test func anEventBeforeTheFirstAnswerShowsItsCountAndWaitsForMembers() throws {
    var book = ThreadSummaryBook()
    let request = try ticket(&book, "t")
    let early = book.applyReply(threadID: "t", replyCount: 2)
    #expect(early)
    #expect(book.summary(for: "t")?.replyCount == 2)
    book.finish(request, with: ThreadSummary(replyCount: 1, participants: ["a"]))
    #expect(book.summary(for: "t") == ThreadSummary(replyCount: 2, participants: ["a"]))
    #expect(!book.needsRequest("t", now: start))
}

@Test func aConnectionBreakMakesCountsStaleButKeepsShowingThem() throws {
    var book = ThreadSummaryBook()
    let request = try ticket(&book, "t")
    book.finish(request, with: ThreadSummary(replyCount: 2, participants: ["a"]))
    book.connectionBroke()
    #expect(book.summary(for: "t")?.replyCount == 2)
    #expect(book.needsRequest("t", now: start))
    // A live event proves the connection again.
    book.applyReply(threadID: "t", replyCount: 3)
    #expect(!book.needsRequest("t", now: start))
}

@Test func anAnswerFromBeforeABreakStaysStale() throws {
    var book = ThreadSummaryBook()
    let request = try ticket(&book, "t")
    book.connectionBroke()
    book.finish(request, with: ThreadSummary(replyCount: 2, participants: ["a"]))
    #expect(book.summary(for: "t")?.replyCount == 2)
    #expect(book.needsRequest("t", now: start), "the answer may predate a missed event")
}

@Test func failuresDecideWhenToAskAgain() throws {
    var book = ThreadSummaryBook()
    let transient = try ticket(&book, "slow")
    book.fail(transient, .transient, now: start)
    #expect(!book.needsRequest("slow", now: start.addingTimeInterval(ThreadSummaryBook.retryDelay - 1)))
    #expect(book.needsRequest("slow", now: start.addingTimeInterval(ThreadSummaryBook.retryDelay)))

    let denied = try ticket(&book, "private")
    book.fail(denied, .denied, now: start)
    #expect(!book.needsRequest("private", now: start.addingTimeInterval(3600)))
    book.connectionBroke()
    #expect(book.needsRequest("private", now: start), "access is checked again after a reconnect")

    let missing = try ticket(&book, "any")
    book.fail(missing, .unsupported, now: start)
    #expect(book.isUnsupported)
    let afterUnsupported = book.begin("other", now: start)
    #expect(afterUnsupported == nil, "a site without the method is not asked again")
    book.connectionBroke()
    #expect(book.isUnsupported, "a break alone says nothing about the server")
    book.connectionReturned()
    #expect(!book.isUnsupported)
    #expect(book.needsRequest("other", now: start), "a server that comes back may have been updated")
}

@Test func failedDetailsRequestsAreReadAsFrappeAnswersThem() {
    // A deleted root: Raven's permission check loads it, and Frappe
    // answers a missing document with 404. Only that thread is affected.
    #expect(ThreadSummaryBook.Failure(RavenError.http(404, "DoesNotExistError")) == .denied)
    #expect(ThreadSummaryBook.Failure(RavenError.http(404, nil)) == .denied)
    // Raven 2.x has threads but not the method; Frappe answers a method it
    // cannot resolve with ValidationError ("Method not found").
    #expect(ThreadSummaryBook.Failure(RavenError.http(417, "ValidationError")) == .unsupported)
    #expect(ThreadSummaryBook.Failure(RavenError.http(403, "PermissionError")) == .denied)
    #expect(ThreadSummaryBook.Failure(RavenError.http(500, "AttributeError")) == .transient)
    #expect(ThreadSummaryBook.Failure(RavenError.http(502, nil)) == .transient)
    #expect(ThreadSummaryBook.Failure(RavenError.transport) == .transient)
    #expect(ThreadSummaryBook.Failure(CancellationError()) == .transient)
}

@Test func aSupersededTicketChangesNothing() throws {
    var book = ThreadSummaryBook()
    let stale = try ticket(&book, "t")
    book.forget(["t"])
    let superseded = book.finish(stale, with: ThreadSummary(replyCount: 9, participants: []))
    #expect(!superseded)
    #expect(book.summary(for: "t") == nil)
    let current = try ticket(&book, "t")
    book.fail(stale, .unsupported, now: start)
    #expect(!book.isUnsupported, "only the current request can report")
    let answered = book.finish(current, with: ThreadSummary(replyCount: 1, participants: []))
    #expect(answered)
    book.removeAll()
    #expect(book.summary(for: "t") == nil && book.epoch == 0)
}

@Test func unreadThreadRowsBecomeCountsPerThread() {
    let rows: JSONValue = .array([
        .object(["name": .string("a"), "workspace": .string("w"), "unread_count": .number(2)]),
        .object(["name": .string("b"), "unread_count": .number(0)]),
        .object(["name": .string("c"), "unread_count": .number(120_000)]),
        .object(["unread_count": .number(1)]),
        .object(["name": .string("d"), "unread_count": .string("x")]),
    ])
    #expect(ThreadSummary.unreadCounts(rows) == ["a": 2, "c": 9999])
    #expect(ThreadSummary.unreadCounts(.null).isEmpty)
}
