import XCTest
@testable import NevermoreCore
import RavenProtocol
import GRDB

final class StoreTests: XCTestCase {
    private var tempPaths: [URL] = []

    override func tearDown() {
        for url in tempPaths { try? FileManager.default.removeItem(at: url) }
        tempPaths.removeAll()
        super.tearDown()
    }

    func testExactMessageLookupRespectsChannelAndDeletion() async throws {
        let store = try AccountStore(directory: track(makeStoreDirectory()))
        let row = makeMessage(id: "message", channel: "first", creation: creation(1), text: "<p>Cached</p>")
        try await store.cacheMessages([row])

        let found = try await store.message(id: row.id, channelID: "first")
        let otherChannel = try await store.message(id: row.id, channelID: "second")
        XCTAssertEqual(found?.raw, row.raw)
        XCTAssertNil(otherChannel)

        try await store.deleteMessages(ids: [row.id])
        let deleted = try await store.message(id: row.id, channelID: "first")
        XCTAssertNil(deleted)
    }

    func testPendingOperationsReadOnlyTheRequestedChannel() async throws {
        let directory = track(makeStoreDirectory())
        let store = try AccountStore(directory: directory)
        let channel = "caf\u{e9}"
        let equivalentChannel = "cafe\u{301}"

        func accept(in channelID: String) async throws -> SendOperation {
            try await store.saveDraft(Draft(channelID: channelID, html: "<p>Test</p>"))
            return try await store.acceptDraft(channelID: channelID)
        }

        let queued = try await accept(in: channel)
        let other = try await accept(in: "other")
        var retryable = try await accept(in: channel)
        retryable.state = .retryable
        _ = try await store.updateOperation(retryable)
        let cancelled = try await accept(in: channel)
        _ = try await store.takeBack(id: cancelled.id)

        let database = try openDB(directory)
        try await database.write { db in
            try db.execute(sql: "UPDATE operations SET payload = X'00' WHERE id = ?", arguments: [other.id.uuidString])
            XCTAssertEqual(db.changesCount, 1)
        }

        let operations = try await store.operations(channelID: equivalentChannel)
        let expected = [queued, retryable].sorted {
            ($0.createdAt.timeIntervalSince1970, $0.id.uuidString) < ($1.createdAt.timeIntervalSince1970, $1.id.uuidString)
        }
        XCTAssertEqual(operations, expected)
    }

    // MARK: Helpers

    private func makeStoreDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("NevermoreStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func track(_ url: URL) -> URL { tempPaths.append(url); return url }

    private func makeSourceFile(contents: String) throws -> URL {
        let url = track(FileManager.default.temporaryDirectory
            .appendingPathComponent("NevermoreStoreTests-src-\(UUID().uuidString)"))
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func makeMessage(id: String, channel: String, creation: String, text: String,
                             owner: String = "alex@example.com", batch: String? = nil) -> RavenMessage {
        var fields: [String: JSONValue] = [
            "name": .string(id),
            "channel_id": .string(channel),
            "creation": .string(creation),
            "text": .string(text),
            "owner": .string(owner),
            "message_type": .string("Text"),
        ]
        if let batch { fields["message_batch_id"] = .string(batch) }
        return RavenMessage(raw: .object(fields))
    }

    private func makeChannel(id: String, title: String) -> RavenChannel {
        RavenChannel(raw: .object(["name": .string(id), "channel_name": .string(title), "workspace": .string("ws")]))
    }

    private func creation(_ i: Int) -> String {
        "2026-01-01 00:00:\(String(format: "%06d", i)).000000"
    }

    /// Runs an async throwing expression and returns the error it threw, if any.
    private func captureError<T>(_ body: () async throws -> T) async -> Error? {
        do { _ = try await body(); return nil } catch { return error }
    }

    /// Simulates an app restart: the previous store must be released (its lock
    /// dropped) before the same directory can be opened again.
    private func reopen(directory: URL) throws -> AccountStore {
        var lastError: Error = StoreError.lockFailed(directory)
        for _ in 0..<100 {
            do { return try AccountStore(directory: directory) }
            catch let error as StoreError {
                if case .directoryInUse = error { lastError = error; Thread.sleep(forTimeInterval: 0.02); continue }
                throw error
            }
        }
        throw lastError
    }

    private func openDB(_ directory: URL) throws -> DatabaseQueue {
        try DatabaseQueue(path: directory.appendingPathComponent(AccountStore.databaseFileName).path)
    }

    private func fetchStrings(_ q: DatabaseQueue, _ sql: String) async throws -> [String] {
        try await q.read { db in try String.fetchAll(db, sql: sql) }
    }

    private func fetchString(_ q: DatabaseQueue, _ sql: String, _ arguments: StatementArguments = []) async throws -> String? {
        try await q.read { db in try String.fetchOne(db, sql: sql, arguments: arguments) }
    }

    private func fetchInt64(_ q: DatabaseQueue, _ sql: String) async throws -> Int64? {
        try await q.read { db in try Int64.fetchOne(db, sql: sql) }
    }

    private func posixPermissions(_ url: URL) throws -> Int {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? -1
    }

    // XCTest autoclosures cannot contain await, so async assertions go through
    // these helpers (a throwing expression simply compares as nil/false).
    private func XCTAssertEqualA<T: Equatable>(_ expression: @autoclosure () async throws -> T,
                                                _ expected: @autoclosure () throws -> T,
                                                file: StaticString = #filePath, line: UInt = #line) async {
        let value = try? await expression()
        XCTAssertEqual(value, try expected(), file: file, line: line)
    }

    private func XCTAssertTrueA(_ expression: @autoclosure () async throws -> Bool,
                                file: StaticString = #filePath, line: UInt = #line) async {
        let value = try? await expression()
        XCTAssertEqual(value, true, file: file, line: line)
    }

    private func XCTAssertNilA(_ expression: @autoclosure () async throws -> Any?,
                               file: StaticString = #filePath, line: UInt = #line) async {
        let value = try? await expression()
        XCTAssertNil(value, file: file, line: line)
    }

    // MARK: Migrations, locking, privacy permissions

    func testExplicitMigrationsAreAppliedAndIdempotentAcrossReopen() async throws {
        let dir = track(makeStoreDirectory())
        var store: AccountStore? = try AccountStore(directory: dir)
        try await store!.saveDraft(Draft(channelID: "c", html: "<p>keep</p>"))

        let q = try openDB(dir)
        let applied = try await fetchStrings(q, "SELECT identifier FROM grdb_migrations ORDER BY rowid")
        XCTAssertEqual(applied, ["v1", "v2", "v3_review_legacy_gif_retries"])
        let fts = try await fetchString(q, "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'messages_fts'")
        XCTAssertEqual(fts, "messages_fts")

        store = nil
        let reopened = try reopen(directory: dir)
        let draft = try await reopened.draft(channelID: "c")
        XCTAssertEqual(draft?.html, "<p>keep</p>")
        // Re-running migrations on an up-to-date store is a no-op, not an error.
        let appliedAgain = try await fetchStrings(q, "SELECT identifier FROM grdb_migrations ORDER BY rowid")
        XCTAssertEqual(appliedAgain, ["v1", "v2", "v3_review_legacy_gif_retries"])
    }

    func testUpgradeProtectsPreviouslyAttemptedGIFRetries() async throws {
        let directory = track(makeStoreDirectory())
        var store: AccountStore? = try AccountStore(directory: directory)
        let html = #"<p><img src="https://media.tenor.com/a/b.gif"></p>"#
        var previous = try await store!.acceptGIF(channelID: "c", html: html)
        previous.state = .retryable
        previous.attempts = 1
        try await store!.updateOperation(previous)
        var requeued = try await store!.acceptGIF(channelID: "c", html: html)
        // The previous Outbox's Retry action persisted queued and retained
        // the attempt count before starting the next flush.
        requeued.attempts = 1
        try await store!.updateOperation(requeued)
        let fresh = try await store!.acceptGIF(channelID: "c", html: html)
        let db = try openDB(directory)
        try await db.write { try $0.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = 'v3_review_legacy_gif_retries'") }
        store = nil

        let upgraded = try reopen(directory: directory)
        let rows = try await upgraded.operations()
        XCTAssertEqual(rows.first { $0.id == previous.id }?.state, .needsReview)
        XCTAssertEqual(rows.first { $0.id == requeued.id }?.state, .needsReview)
        XCTAssertEqual(rows.first { $0.id == fresh.id }?.state, .queued)
    }

    func testDirectoryIsExclusivelyAccountScopedWithUserOnlyPermissions() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        XCTAssertEqual(try posixPermissions(dir), 0o700)
        XCTAssertEqual(try posixPermissions(dir.appendingPathComponent(AccountStore.stagingDirectoryName)), 0o700)
        XCTAssertEqual(try posixPermissions(dir.appendingPathComponent(AccountStore.databaseFileName)), 0o600)
        let error = await captureError { try AccountStore(directory: dir) }
        XCTAssertEqual(error as? StoreError, .directoryInUse(dir))
        _ = store
    }

    func testExistingAccountDirectoryIsMadePrivateBeforeOpening() throws {
        let dir = track(makeStoreDirectory())
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)

        let store = try AccountStore(directory: dir)

        XCTAssertEqual(try posixPermissions(dir), 0o700)
        _ = store
    }

    // MARK: Drafts and transactional acceptance

    func testDraftRoundTrip() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        await XCTAssertNilA(try await store.draft(channelID: "c"))
        let draft = Draft(channelID: "c", html: "<p>hi</p>", replyTo: "m9", attachments: [], caret: 7)
        try await store.saveDraft(draft)
        await XCTAssertEqualA(try await store.draft(channelID: "c"), draft)
        try await store.saveDraft(Draft(channelID: "c", html: "<p>edited</p>", caret: 2))
        await XCTAssertEqualA(try await store.draft(channelID: "c"), Draft(channelID: "c", html: "<p>edited</p>", caret: 2))
    }

    func testAcceptDraftIsAtomicInsertPlusDelete() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        try await store.saveDraft(Draft(channelID: "c1", html: "one"))
        try await store.saveDraft(Draft(channelID: "c2", html: "two"))

        let op = try await store.acceptDraft(channelID: "c1")
        XCTAssertEqual(op.state, .queued)
        XCTAssertEqual(op.attempts, 0)
        XCTAssertNil(op.error)
        XCTAssertEqual(op.channelID, "c1")
        XCTAssertEqual(op.html, "one")

        // Both effects happened together: draft gone, operation queued.
        await XCTAssertNilA(try await store.draft(channelID: "c1"))
        let other = try await store.draft(channelID: "c2")
        XCTAssertEqual(other?.html, "two")
        let ops = try await store.operations()
        XCTAssertEqual(ops.map(\.id), [op.id])

        // Accepting again finds no draft and creates no second operation.
        let error = await captureError { try await store.acceptDraft(channelID: "c1") }
        XCTAssertEqual(error as? StoreError, .draftNotFound("c1"))
        await XCTAssertEqualA(try await store.operations().count, 1)
    }

    func testUpdateOperationForbidsPayloadAndIdChangesExceptStateAndUploadMetadata() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        let src = try makeSourceFile(contents: "attachment-bytes")
        let staged = try await store.stage(file: src)
        try await store.saveDraft(Draft(channelID: "c", html: "<p>a</p>", attachments: [staged]))
        let op = try await store.acceptDraft(channelID: "c")

        func tampered(_ mutate: (inout SendOperation) -> Void) async -> Error? {
            var copy = op
            mutate(&copy)
            return await captureError { try await store.updateOperation(copy) }
        }
        let err1 = await tampered { $0.html = "<p>b</p>" } as? StoreError
        XCTAssertEqual(err1, .immutableFieldChanged("payload"))
        let err2 = await tampered { $0.channelID = "other" } as? StoreError
        XCTAssertEqual(err2, .immutableFieldChanged("payload"))
        let err3 = await tampered { $0.replyTo = "m1" } as? StoreError
        XCTAssertEqual(err3, .immutableFieldChanged("payload"))
        let err4 = await tampered { $0.createdAt = $0.createdAt.addingTimeInterval(60) } as? StoreError
        XCTAssertEqual(err4, .immutableFieldChanged("payload"))
        let err5 = await tampered { $0.attachments = [] } as? StoreError
        XCTAssertEqual(err5, .immutableFieldChanged("attachments"))
        let err6 = await tampered { $0.attachments[0].id = UUID() } as? StoreError
        XCTAssertEqual(err6, .immutableFieldChanged("attachments"))
        let err7 = await tampered { $0.attachments[0].localPath = "/etc/passwd" } as? StoreError
        XCTAssertEqual(err7, .immutableFieldChanged("attachments"))
        let err8 = await tampered { $0.attachments[0].filename = "x" } as? StoreError
        XCTAssertEqual(err8, .immutableFieldChanged("attachments"))
        let ghostID = UUID()
        let err9 = await tampered { $0.id = ghostID } as? StoreError
        XCTAssertEqual(err9, .operationNotFound(ghostID))

        // The stored row survived every rejected mutation untouched.
        await XCTAssertEqualA(try await store.operations(), [op])

        // State, attempts, error and upload metadata are mutable.
        var allowed = op
        allowed.state = .uploading
        allowed.attempts = 3
        allowed.error = "network down"
        allowed.attachments[0].uploaded = .object(["file_url": .string("/private/files/x")])
        try await store.updateOperation(allowed)
        let fetched = try await store.operations()
        XCTAssertEqual(fetched, [allowed])
        XCTAssertEqual(fetched[0].html, "<p>a</p>")
        XCTAssertEqual(fetched[0].id, op.id)
    }

    // MARK: Acknowledgement atomicity

    func testUnreadableOperationHidesOnlyItselfAndPruningContinues() async throws {
        // A newer build's state after a downgrade, or corruption, can leave a
        // send this version cannot decode. It must not stop every other send
        // or keep staging cleanup from reclaiming files.
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        try await store.saveDraft(Draft(channelID: "c", html: "<p>healthy</p>"))
        let healthy = try await store.acceptDraft(channelID: "c")
        try await store.saveDraft(Draft(channelID: "c", html: "<p>unreadable</p>"))
        let unreadable = try await store.acceptDraft(channelID: "c")
        let staged = try await store.stage(file: try makeSourceFile(contents: "sent"))
        try await store.saveDraft(Draft(channelID: "c", html: "<p>sent</p>", attachments: [staged]))
        let sent = try await store.acceptDraft(channelID: "c")
        let db = try openDB(dir)
        try await db.write { try $0.execute(sql: "UPDATE operations SET payload = ? WHERE id = ?", arguments: [Data("not json".utf8), unreadable.id.uuidString]) }

        await XCTAssertEqualA(Set(try await store.operations().map(\.id)), [healthy.id, sent.id])
        await XCTAssertEqualA(try await store.operations(channelID: "c").count, 2)
        await XCTAssertEqualA(try await store.unreadableOperationCount(), 1)
        // Acknowledging a send still reclaims its staged copy.
        try await store.acknowledge(id: sent.id, messages: [makeMessage(id: "m1", channel: "c", creation: creation(1), text: "<p>sent</p>", owner: "me@example.com", batch: sent.id.uuidString)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.localPath))
        // The unreadable row stays stored as it was, for a build that reads it.
        let state = try await fetchStrings(db, "SELECT state FROM operations WHERE id = '\(unreadable.id)'")
        XCTAssertEqual(state, ["queued"])
        await XCTAssertEqualA(try await store.unreadableOperationCount(), 1)
    }

    func testStagingNamedByAnUnreadableSendIsKept() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        let staged = try await store.stage(file: try makeSourceFile(contents: "kept"))
        try await store.saveDraft(Draft(channelID: "c", html: "<p>with a file</p>", attachments: [staged]))
        let op = try await store.acceptDraft(channelID: "c")
        // The payload stops decoding but still names the staged file.
        let db = try openDB(dir)
        try await db.write { db in
            let payload = try Data.fetchOne(db, sql: "SELECT payload FROM operations WHERE id = ?", arguments: [op.id.uuidString]) ?? Data()
            try db.execute(sql: "UPDATE operations SET payload = ? WHERE id = ?", arguments: [Data("{".utf8) + payload, op.id.uuidString])
        }
        await XCTAssertEqualA(try await store.unreadableOperationCount(), 1)
        // Even an explicit discard keeps a file an unreadable send may still upload.
        try await store.pruneStaging(discarding: [staged.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.localPath))
        // A file no row names is still reclaimed.
        let loose = try await store.stage(file: try makeSourceFile(contents: "loose"))
        try await store.pruneStaging(discarding: [loose.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: loose.localPath))
    }

    func testStagingNamedOnlyByUnreadableFinishedSendsIsReclaimed() async throws {
        // A finished send never uploads again, so its unreadable row must not
        // keep the staged copy for good. An unfinished row or a draft that
        // names the same file still keeps it.
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        let db = try openDB(dir)
        func unreadableSend(_ file: StagedAttachment, state: SendState) async throws {
            try await store.saveDraft(Draft(channelID: "c", html: "<p>with a file</p>", attachments: [file]))
            let op = try await store.acceptDraft(channelID: "c")
            try await db.write { db in
                let payload = try Data.fetchOne(db, sql: "SELECT payload FROM operations WHERE id = ?", arguments: [op.id.uuidString]) ?? Data()
                try db.execute(sql: "UPDATE operations SET payload = ?, state = ? WHERE id = ?", arguments: [Data("{".utf8) + payload, state.rawValue, op.id.uuidString])
            }
        }
        let acknowledged = try await store.stage(file: try makeSourceFile(contents: "acknowledged"))
        try await unreadableSend(acknowledged, state: .acknowledged)
        let cancelled = try await store.stage(file: try makeSourceFile(contents: "cancelled"))
        try await unreadableSend(cancelled, state: .cancelled)
        let shared = try await store.stage(file: try makeSourceFile(contents: "shared"))
        try await unreadableSend(shared, state: .acknowledged)
        try await unreadableSend(shared, state: .retryable)
        let drafted = try await store.stage(file: try makeSourceFile(contents: "drafted"))
        try await unreadableSend(drafted, state: .cancelled)
        try await store.saveDraft(Draft(channelID: "d", html: "<p>still drafting</p>", attachments: [drafted]))

        try await store.pruneStaging()
        XCTAssertFalse(FileManager.default.fileExists(atPath: acknowledged.localPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cancelled.localPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.localPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: drafted.localPath))
        // The unreadable rows themselves stay stored, for a build that reads them.
        await XCTAssertEqualA(try await fetchInt64(db, "SELECT COUNT(*) FROM operations"), 5)
    }

    func testTriedAndRefusedSendsCanBeDiscardedAndFreeTheirFiles() async throws {
        // Cancel Send covers only untried sends. A refused one, or one parked
        // for review, used to stay in the outbox and keep its staged copy,
        // and with it a share of the staging budget, for good.
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        // Refused after an attempt, waiting to retry after one, and parked
        // for review: none can be taken back, each can be discarded, and
        // its staged file goes with it.
        for (state, attempted) in [(SendState.rejected, true), (.retryable, true), (.needsReview, false)] {
            let staged = try await store.stage(file: try makeSourceFile(contents: "\(state) upload"))
            try await store.saveDraft(Draft(channelID: "c", html: "<p>\(state)</p>", attachments: [staged]))
            var operation = try await store.acceptDraft(channelID: "c")
            if attempted {
                let claimed = try await store.beginAttempt(id: operation.id)
                operation = try XCTUnwrap(claimed)
            }
            operation.state = state
            try await store.updateOperation(operation)
            let notTakenBack = try await store.takeBack(id: operation.id)
            XCTAssertNil(notTakenBack, "\(state)")
            let discarded = try await store.discard(id: operation.id)
            XCTAssertEqual(discarded?.state, .cancelled, "\(state)")
            await XCTAssertTrueA(try await store.operations().isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: staged.localPath), "\(state)")
        }

        try await store.saveDraft(Draft(channelID: "c", html: "<p>leaving</p>"))
        let leaving = try await store.acceptDraft(channelID: "c")
        _ = try await store.beginAttempt(id: leaving.id)
        // A send in flight cannot be discarded under the flush.
        let inFlight = try await store.discard(id: leaving.id)
        XCTAssertNil(inFlight)
        await XCTAssertEqualA(try await store.operations().map(\.state), [.uploading])
    }

    func testDiscardRacingAFlushClaimHasOneWinner() async throws {
        // The flush claims a send while the reader discards it. Exactly one
        // may win: a send the flush is uploading must not end up cancelled
        // with its staged file gone. Repeated, since which call reaches the
        // store first is up to the scheduler; each call goes first in half
        // the rounds.
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        func race(_ id: UUID, discardFirst: Bool) async throws -> (claimed: SendOperation?, discarded: SendOperation?) {
            if discardFirst {
                async let removal = store.discard(id: id)
                async let claim = store.beginAttempt(id: id)
                return try await (claim, removal)
            }
            async let claim = store.beginAttempt(id: id)
            async let removal = store.discard(id: id)
            return try await (claim, removal)
        }
        for round in 0..<40 {
            let staged = try await store.stage(file: try makeSourceFile(contents: "race \(round)"))
            try await store.saveDraft(Draft(channelID: "c", html: "<p>race \(round)</p>", attachments: [staged]))
            let operation = try await store.acceptDraft(channelID: "c")
            let (claimed, discarded) = try await race(operation.id, discardFirst: round.isMultiple(of: 2))

            XCTAssertNotEqual(claimed == nil, discarded == nil, "round \(round)")
            let remaining = try await store.operations().filter { $0.id == operation.id }.map(\.state)
            if claimed != nil {
                XCTAssertEqual(remaining, [.uploading], "round \(round)")
                XCTAssertTrue(FileManager.default.fileExists(atPath: staged.localPath), "round \(round)")
                try await store.acknowledge(id: operation.id, messages: [makeMessage(id: "race-\(round)", channel: "c", creation: creation(round), text: "<p>race \(round)</p>", owner: "me@example.com", batch: operation.id.uuidString)])
            } else {
                XCTAssertEqual(remaining, [], "round \(round)")
                XCTAssertFalse(FileManager.default.fileExists(atPath: staged.localPath), "round \(round)")
            }
        }
    }

    func testAcknowledgeIsAtomicAndRetainsTerminalRow() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        try await store.saveDraft(Draft(channelID: "c", html: "send me"))
        let op = try await store.acceptDraft(channelID: "c")

        // Mismatched channel: nothing is written, the operation stays queued.
        let wrong = makeMessage(id: "w1", channel: "other", creation: creation(1), text: "<p>wrong-channel-word</p>", batch: op.id.uuidString)
        let wrongError = await captureError { try await store.acknowledge(id: op.id, messages: [wrong]) }
        guard case .invalidAcknowledgement = wrongError as? StoreError else { return XCTFail("unexpected error \(String(describing: wrongError))") }
        await XCTAssertEqualA(try await store.operations().map(\.id), [op.id])
        await XCTAssertTrueA((try await store.messages(channelID: "other")).isEmpty)
        await XCTAssertTrueA((try await store.search("wrong-channel-word")).isEmpty)

        // Empty acknowledgement is rejected.
        let emptyError = await captureError { try await store.acknowledge(id: op.id, messages: []) }
        XCTAssertNotNil(emptyError)

        // Batch mismatch is rejected.
        let badBatch = makeMessage(id: "b1", channel: "c", creation: creation(2), text: "<p>x</p>", batch: "not-the-op")
        let batchError = await captureError { try await store.acknowledge(id: op.id, messages: [badBatch]) }
        XCTAssertNotNil(batchError)
        await XCTAssertEqualA(try await store.operations().map(\.id), [op.id])

        // Valid acknowledgement: operation becomes terminal AND messages are cached.
        let rows = [
            makeMessage(id: "a1", channel: "c", creation: creation(3), text: "<p>ack-word here</p>", owner: "me@example.com", batch: op.id.uuidString),
            makeMessage(id: "a2", channel: "c", creation: creation(4), text: "<p>file caption</p>", owner: "me@example.com", batch: op.id.uuidString),
        ]
        try await store.acknowledge(id: op.id, messages: rows)
        await XCTAssertTrueA((try await store.operations()).isEmpty)
        await XCTAssertEqualA(try await store.messages(channelID: "c").map(\.id), ["a1", "a2"])
        await XCTAssertEqualA(try await store.search("ack-word").map(\.id), ["a1"])

        // Terminal operations are retained durably, not deleted.
        let q = try openDB(dir)
        let state = try await fetchString(q, "SELECT state FROM operations WHERE id = ?", [op.id.uuidString])
        XCTAssertEqual(state, "acknowledged")
    }

    // MARK: Interruption recovery and restart durability

    func testRecoverInterruptedOperationsAcrossRestart() async throws {
        let dir = track(makeStoreDirectory())
        let src = try makeSourceFile(contents: "payload")
        var store: AccountStore? = try AccountStore(directory: dir)
        let staged = try await store!.stage(file: src)
        try await store!.saveDraft(Draft(channelID: "c", html: "<p>one</p>", attachments: [staged]))
        let uploadingOp = try await store!.acceptDraft(channelID: "c")
        var uploading = uploadingOp
        uploading.state = .uploading
        uploading.attempts = 2
        uploading.attachments[0].uploaded = .string("/private/files/u")
        try await store!.updateOperation(uploading)

        try await store!.saveDraft(Draft(channelID: "c", html: "<p>two</p>"))
        let sendingOp = try await store!.acceptDraft(channelID: "c")
        var sending = sendingOp
        sending.state = .sending
        try await store!.updateOperation(sending)

        try await store!.saveDraft(Draft(channelID: "c", html: "<p>three</p>"))
        let queuedOp = try await store!.acceptDraft(channelID: "c")

        store = nil
        let reopened = try reopen(directory: dir)
        try await reopened.recoverInterruptedOperations()
        let ops = try await reopened.operations()
        XCTAssertEqual(ops.count, 3)
        let byID = Dictionary(uniqueKeysWithValues: ops.map { ($0.id, $0) })
        // Interrupted in-flight states resume as retryable with the original
        // immutable payload, id, attempts and upload metadata.
        var expected = uploading
        expected.state = .retryable
        XCTAssertEqual(byID[uploadingOp.id], expected)
        XCTAssertEqual(byID[uploadingOp.id]?.state, .retryable)
        XCTAssertEqual(byID[uploadingOp.id]?.attachments[0].uploaded, .string("/private/files/u"))
        XCTAssertEqual(byID[sendingOp.id]?.state, .retryable)
        XCTAssertEqual(byID[sendingOp.id]?.html, "<p>two</p>")
        // Never-interrupted queued work is untouched.
        XCTAssertEqual(byID[queuedOp.id]?.state, .queued)
        XCTAssertEqual(byID[queuedOp.id]?.attempts, 0)
    }

    func testRecoverInterruptedOperationsSkipsOneUndecodablePayload() async throws {
        let dir = track(makeStoreDirectory())
        var store: AccountStore? = try AccountStore(directory: dir)
        try await store!.saveDraft(Draft(channelID: "c", html: "<p>good</p>"))
        let goodOp = try await store!.acceptDraft(channelID: "c")
        var good = goodOp
        good.state = .uploading
        try await store!.updateOperation(good)
        try await store!.saveDraft(Draft(channelID: "c", html: "<p>bad</p>"))
        let badOp = try await store!.acceptDraft(channelID: "c")
        var bad = badOp
        bad.state = .sending
        try await store!.updateOperation(bad)

        // Corrupt one row's payload directly; recovery must not fail on it.
        let db = try openDB(dir)
        try await db.write { try $0.execute(sql: "UPDATE operations SET payload = ? WHERE id = ?", arguments: [Data("not json".utf8), badOp.id.uuidString]) }
        store = nil

        let reopened = try reopen(directory: dir)
        try await reopened.recoverInterruptedOperations()
        // Assert through SQL: operations() leaves the corrupt row out.
        let goodState = try await fetchStrings(db, "SELECT state FROM operations WHERE id = '\(goodOp.id)'")
        XCTAssertEqual(goodState, ["retryable"])
        // The undecodable row is left exactly as it was, not dropped or rewritten.
        let badState = try await fetchStrings(db, "SELECT state FROM operations WHERE id = '\(badOp.id)'")
        XCTAssertEqual(badState, ["sending"])
    }

    func testGIFRetryMigrationSkipsOneUndecodablePayload() async throws {
        let directory = track(makeStoreDirectory())
        var store: AccountStore? = try AccountStore(directory: directory)
        let html = #"<p><img src="https://media.tenor.com/a/b.gif"></p>"#
        var gif = try await store!.acceptGIF(channelID: "c", html: html)
        gif.state = .retryable
        gif.attempts = 1
        try await store!.updateOperation(gif)
        try await store!.saveDraft(Draft(channelID: "c", html: "<p>plain</p>"))
        let plainOp = try await store!.acceptDraft(channelID: "c")
        var plain = plainOp
        plain.state = .queued
        plain.attempts = 1
        try await store!.updateOperation(plain)

        let db = try openDB(directory)
        try await db.write { try $0.execute(sql: "UPDATE operations SET payload = ? WHERE id = ?", arguments: [Data("garbage".utf8), plainOp.id.uuidString]) }
        try await db.write { try $0.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = 'v3_review_legacy_gif_retries'") }
        store = nil

        // The migration must complete despite the corrupt row.
        _ = try reopen(directory: directory)
        // Assert through SQL: operations() leaves the corrupt row out.
        let gifState = try await fetchStrings(db, "SELECT state FROM operations WHERE id = '\(gif.id)'")
        XCTAssertEqual(gifState, ["needsReview"])
        // The undecodable row is left untouched (still queued, not needsReview).
        let plainState = try await fetchStrings(db, "SELECT state FROM operations WHERE id = '\(plainOp.id)'")
        XCTAssertEqual(plainState, ["queued"])
    }

    func testRestartPreservesAllDurableState() async throws {
        let dir = track(makeStoreDirectory())
        let src = try makeSourceFile(contents: "staged-payload")
        var store: AccountStore? = try AccountStore(directory: dir)
        let staged = try await store!.stage(file: src)
        try await store!.saveDraft(Draft(channelID: "c1", html: "<p>hello</p>", replyTo: "m0", attachments: [staged], caret: 4))
        let op = try await store!.acceptDraft(channelID: "c1")
        try await store!.saveDraft(Draft(channelID: "c2", html: "<p>second</p>"))
        var inFlight = op
        inFlight.state = .uploading
        inFlight.attempts = 1
        inFlight.attachments[0].uploaded = .object(["file_url": .string("/private/files/x.png")])
        try await store!.updateOperation(inFlight)
        try await store!.cacheMessages([
            makeMessage(id: "m1", channel: "c1", creation: creation(1), text: "<p>first</p>"),
            makeMessage(id: "m2", channel: "c1", creation: creation(2), text: "<p>second</p>"),
            makeMessage(id: "m3", channel: "c2", creation: creation(3), text: "<p>other</p>"),
        ])
        try await store!.cacheChannels([makeChannel(id: "ch1", title: "Beta"), makeChannel(id: "ch2", title: "Alpha")])
        try await store!.cacheProjection(key: "boot", value: .object(["read_only": .bool(false)]))
        try await store!.pendingVisit(channelID: "c1", timestamp: "2026-11-07 10:00:00.000000")
        store = nil

        let reopened = try reopen(directory: dir)
        await XCTAssertNilA(try await reopened.draft(channelID: "c1"))
        await XCTAssertEqualA(try await reopened.draft(channelID: "c2"), Draft(channelID: "c2", html: "<p>second</p>"))
        await XCTAssertEqualA(try await reopened.operations(), [inFlight])
        await XCTAssertEqualA(try await reopened.messages(channelID: "c1").map(\.id), ["m1", "m2"])
        await XCTAssertEqualA(try await reopened.channels().map(\.id), ["ch2", "ch1"]) // sorted by title
        await XCTAssertEqualA(try await reopened.projection(key: "boot"), .object(["read_only": .bool(false)]))
        await XCTAssertNilA(try await reopened.projection(key: "missing"))
        await XCTAssertEqualA(try await reopened.visits(), ["c1": "2026-11-07 10:00:00.000000"])
        await XCTAssertEqualA(try await reopened.search("first").map(\.id), ["m1"])
        // Staged copy is durable and private.
        XCTAssertEqual(try String(contentsOfFile: staged.localPath, encoding: .utf8), "staged-payload")
        XCTAssertEqual(try posixPermissions(URL(fileURLWithPath: staged.localPath)), 0o600)
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path))
    }

    // MARK: Bounded cache, deletion, FTS with spoiler masking

    func testMessagesCacheIsBoundedAndChronological() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        var batch: [RavenMessage] = []
        for i in 0..<1200 {
            batch.append(makeMessage(id: String(format: "m%04d", i), channel: "c", creation: creation(i), text: "<p>msg \(i)</p>"))
        }
        try await store.cacheMessages(batch)
        try await store.cacheMessages([makeMessage(id: "o1", channel: "other", creation: creation(0), text: "<p>other</p>")])

        let cached = try await store.messages(channelID: "c", limit: 5000)
        XCTAssertEqual(cached.count, AccountStore.maxMessagesPerChannel)
        XCTAssertEqual(cached.first?.id, "m0200")
        XCTAssertEqual(cached.last?.id, "m1199")
        XCTAssertEqual(cached.map(\.id), (200..<1200).map { String(format: "m%04d", $0) })
        // Default limit applies.
        await XCTAssertEqualA(try await store.messages(channelID: "c").count, 500)
        // Other channels are unaffected by the per-channel bound.
        await XCTAssertEqualA(try await store.messages(channelID: "other").map(\.id), ["o1"])
        // The index is bounded together with the cache.
        let results = try await store.search("msg")
        XCTAssertEqual(results.count, AccountStore.maxSearchResults)
        XCTAssertTrue(Set(results.map(\.id)).isSubset(of: Set(cached.map(\.id))))
    }

    func testMessagesBeforeBoundaryReadsTheOlderPage() async throws {
        let store = try AccountStore(directory: track(makeStoreDirectory()))
        var batch: [RavenMessage] = []
        for i in 0..<10 {
            batch.append(makeMessage(id: String(format: "b%02d", i), channel: "c", creation: creation(i), text: "<p>msg \(i)</p>"))
        }
        try await store.cacheMessages(batch)

        let newest = try await store.messages(channelID: "c", limit: 4)
        XCTAssertEqual(newest.map(\.id), ["b06", "b07", "b08", "b09"])
        let boundary = MessageBoundary(creation: newest.first!.creation, id: newest.first!.id)
        let older = try await store.messages(channelID: "c", limit: 4, before: boundary)
        XCTAssertEqual(older.map(\.id), ["b02", "b03", "b04", "b05"])

        // Equal creations order by ascending id, so the boundary excludes
        // the row itself without dropping its identical-timestamp sibling.
        try await store.cacheMessages([
            makeMessage(id: "same-a", channel: "tie", creation: "2026-11-07 10:00:00.000000", text: "<p>a</p>"),
            makeMessage(id: "same-b", channel: "tie", creation: "2026-11-07 10:00:00.000000", text: "<p>b</p>"),
        ])
        let tied = try await store.messages(channelID: "tie", limit: 1,
                                            before: MessageBoundary(creation: "2026-11-07 10:00:00.000000", id: "same-b"))
        XCTAssertEqual(tied.map(\.id), ["same-a"])
    }

    func testDeleteMessagesRemovesCacheAndIndexRows() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        try await store.cacheMessages([
            makeMessage(id: "d1", channel: "c", creation: creation(1), text: "<p>deletable-word</p>"),
            makeMessage(id: "d2", channel: "c", creation: creation(2), text: "<p>keep-word</p>"),
        ])
        await XCTAssertEqualA(try await store.search("deletable-word").map(\.id), ["d1"])
        try await store.deleteMessages(ids: ["d1", "missing"])
        await XCTAssertEqualA(try await store.messages(channelID: "c").map(\.id), ["d2"])
        await XCTAssertTrueA((try await store.search("deletable-word")).isEmpty)
        await XCTAssertEqualA(try await store.search("keep-word").map(\.id), ["d2"])
    }

    func testSearchMasksSpoilerBodies() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        try await store.cacheMessages([
            makeMessage(id: "s1", channel: "c", creation: creation(1),
                        text: "<p>ordinary hello</p><p><span data-spoiler=\"true\">the-eagle-lands-tonight</span></p>"),
            makeMessage(id: "s2", channel: "c", creation: creation(2), text: "<p>eagle outside</p>"),
        ])
        await XCTAssertEqualA(try await store.search("hello").map(\.id), ["s1"])
        // Spoiler-only tokens are not findable...
        await XCTAssertTrueA((try await store.search("the-eagle-lands-tonight")).isEmpty)
        await XCTAssertTrueA((try await store.search("lands")).isEmpty)
        await XCTAssertTrueA((try await store.search("tonight")).isEmpty)
        // ...while the same token outside a spoiler still matches.
        await XCTAssertEqualA(try await store.search("eagle").map(\.id), ["s2"])
        // Empty and oversized queries are bounded no-ops.
        await XCTAssertTrueA((try await store.search("   ")).isEmpty)
        await XCTAssertTrueA((try await store.search(String(repeating: "x", count: 1000))).isEmpty)
    }

    // MARK: Private bounded staging

    func testStageCopiesPrivatelyAndEnforcesBudget() async throws {
        let dir = track(makeStoreDirectory())
        let src = try makeSourceFile(contents: "staged-payload-bytes")
        let store = try AccountStore(directory: dir)

        let staged = try await store.stage(file: src)
        let stagingDir = dir.appendingPathComponent(AccountStore.stagingDirectoryName)
        XCTAssertTrue(staged.localPath.hasPrefix(stagingDir.path + "/"))
        XCTAssertEqual(staged.filename, src.lastPathComponent)
        XCTAssertNil(staged.uploaded)
        XCTAssertEqual(try String(contentsOfFile: staged.localPath, encoding: .utf8), "staged-payload-bytes")
        XCTAssertEqual(try posixPermissions(URL(fileURLWithPath: staged.localPath)), 0o600)
        XCTAssertEqual(try posixPermissions(stagingDir), 0o700)
        // The original stays where it was; only the private copy is referenced.
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path))

        let q = try openDB(dir)
        await XCTAssertEqualA(try await fetchInt64(q, "SELECT COUNT(*) FROM staging"), 1)

        // Budget: staging beyond maxStagingBytes throws and stages nothing.
        // The staging area already holds 20 bytes, so the applied limit is 0.
        await store.setMaxStagingBytes(10)
        let budgetError = await captureError { try await store.stage(file: src) }
        XCTAssertEqual(budgetError as? StoreError, .stagingBudgetExceeded(0))
        await XCTAssertEqualA(try await fetchInt64(q, "SELECT COUNT(*) FROM staging"), 1)

        // A file refused by the remaining room reports that room, not the
        // whole budget: 20 bytes are staged, 30 are allowed, 20 more arrive.
        await store.setMaxStagingBytes(30)
        let roomError = await captureError { try await store.stage(file: src) }
        XCTAssertEqual(roomError as? StoreError, .stagingBudgetExceeded(10))
        await XCTAssertEqualA(try await fetchInt64(q, "SELECT COUNT(*) FROM staging"), 1)

        // A file that exactly fills the remaining room is accepted: the
        // check is <=, not <. With 20 bytes staged and 40 allowed, the
        // 20-byte source fits precisely.
        await store.setMaxStagingBytes(40)
        try await store.stage(file: src)
        await XCTAssertEqualA(try await fetchInt64(q, "SELECT COUNT(*) FROM staging"), 2)

        // Missing sources are rejected.
        let missing = dir.appendingPathComponent("no-such-file")
        let missingError = await captureError { try await store.stage(file: missing) }
        XCTAssertEqual(missingError as? StoreError, .sourceNotReadable(missing))
    }

    func testRecachingAnUnchangedPageLeavesItsIndexRowsAlone() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        let q = try openDB(dir)
        func indexRowIDs() async throws -> [Int64] {
            try await q.read { db in try Int64.fetchAll(db, sql: "SELECT rowid FROM messages_fts WHERE id LIKE 'm%' ORDER BY id") }
        }
        let page = (0..<5).map { makeMessage(id: "m\($0)", channel: "c", creation: creation($0), text: "<p>Row \($0)</p>") }

        try await store.cacheMessages(page)
        let firstIndex = try await indexRowIDs()
        XCTAssertEqual(firstIndex.count, 5)

        // Reconciliation re-reads the newest page on every pass. An unchanged
        // row must not be re-encoded, re-parsed and re-indexed.
        try await store.cacheMessages(page)
        let secondIndex = try await indexRowIDs()
        XCTAssertEqual(secondIndex, firstIndex)

        // An edited message is re-indexed and searchable by its new text.
        var edited = page
        edited[2] = makeMessage(id: "m2", channel: "c", creation: creation(2), text: "<p>Row two changed</p>")
        try await store.cacheMessages(edited)
        let thirdIndex = try await indexRowIDs()
        XCTAssertEqual(thirdIndex.count, 5)
        let hits = try await store.search("changed")
        XCTAssertEqual(hits.map(\.id), ["m2"])
    }

    // MARK: Watermarks and mark-unread generation guard

    func testWatermarksAreMonotonicAndPersistedAcrossRestart() async throws {
        let dir = track(makeStoreDirectory())
        var store: AccountStore? = try AccountStore(directory: dir)
        try await store!.pendingVisit(channelID: "c", timestamp: "2026-11-07 10:02:00.000000")
        try await store!.pendingVisit(channelID: "c", timestamp: "2026-11-07 10:01:00.000000") // older: ignored
        try await store!.pendingVisit(channelID: "d", timestamp: "2026-11-07 09:00:00.000000")
        await XCTAssertEqualA(try await store!.visits(), ["c": "2026-11-07 10:02:00.000000", "d": "2026-11-07 09:00:00.000000"])
        store = nil

        let reopened = try reopen(directory: dir)
        await XCTAssertEqualA(try await reopened.visits(), ["c": "2026-11-07 10:02:00.000000", "d": "2026-11-07 09:00:00.000000"])

        // A stale (older) completion must not delete the newer watermark.
        try await reopened.pendingVisit(channelID: "c", timestamp: "2026-11-07 10:03:00.000000")
        try await reopened.completeVisit(channelID: "c", timestamp: "2026-11-07 10:02:00.000000")
        await XCTAssertEqualA(try await reopened.visits(), ["c": "2026-11-07 10:03:00.000000", "d": "2026-11-07 09:00:00.000000"])
        // The exact current watermark completes.
        try await reopened.completeVisit(channelID: "c", timestamp: "2026-11-07 10:03:00.000000")
        await XCTAssertEqualA(try await reopened.visits(), ["d": "2026-11-07 09:00:00.000000"])
    }

    func testMarkUnreadDeletesQueuedVisitAndBlocksStaleCompletion() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        let q = try openDB(dir)

        try await store.pendingVisit(channelID: "c", timestamp: "t1")
        await XCTAssertEqualA(try await store.visits(), ["c": "t1"])

        try await store.markUnread(channelID: "c")
        // The queued visit is deleted immediately...
        await XCTAssertTrueA((try await store.visits()).isEmpty)
        // ...and a new local unread generation is persisted.
        await XCTAssertEqualA(try await fetchInt64(q, "SELECT generation FROM unread_generations WHERE channelID = 'c'"), 1)

        // A stale completion of the pre-markUnread visit is a no-op.
        try await store.completeVisit(channelID: "c", timestamp: "t1")
        await XCTAssertTrueA((try await store.visits()).isEmpty)

        // A later watermark queued after the unread mark...
        try await store.pendingVisit(channelID: "c", timestamp: "t2")
        // ...is not deleted by the stale t1 completion...
        try await store.completeVisit(channelID: "c", timestamp: "t1")
        await XCTAssertEqualA(try await store.visits(), ["c": "t2"])
        // ...and is removed only by its own completion.
        try await store.completeVisit(channelID: "c", timestamp: "t2")
        await XCTAssertTrueA((try await store.visits()).isEmpty)

        try await store.markUnread(channelID: "c")
        await XCTAssertEqualA(try await fetchInt64(q, "SELECT generation FROM unread_generations WHERE channelID = 'c'"), 2)
    }

    func testWithdrawnChannelsDropTheirQueuedReadReceipts() async throws {
        let store = try AccountStore(directory: track(makeStoreDirectory()))
        try await store.pendingVisit(channelID: "kept", timestamp: "2026-11-07 10:01:00.000000")

        // A channel whose access is revoked and whose history is withdrawn.
        try await store.pendingVisit(channelID: "gone", timestamp: "2026-11-07 10:00:00.000000")
        try await store.withdrawHistory(channelIDs: ["gone"])
        var visits = try await store.visits()
        XCTAssertNil(visits["gone"])
        XCTAssertEqual(visits["kept"], "2026-11-07 10:01:00.000000")

        // A channel removed from the channel list is withdrawn the same way.
        try await store.pendingVisit(channelID: "revoked", timestamp: "2026-11-07 10:02:00.000000")
        try await store.cacheChannels([makeChannel(id: "revoked", title: "Revoked")])
        try await store.removeRevokedChannels(allowed: [])
        visits = try await store.visits()
        XCTAssertNil(visits["revoked"])
        XCTAssertEqual(visits["kept"], "2026-11-07 10:01:00.000000")
    }

    // MARK: Channels, revoked access, projections, clear history

    func testCollectionCacheEvictsOldSnapshotsWithoutTouchingDrafts() async throws {
        let store = try AccountStore(directory: track(makeStoreDirectory()))
        try await store.saveDraft(Draft(channelID: "c", html: "recover me"))
        for index in 0..<AccountStore.maxProjections {
            try await store.cacheProjection(key: "q\(index)", value: .string("snapshot \(index)"))
        }
        // Refreshing a snapshot makes it newer than the next evicted one.
        try await store.cacheProjection(key: "q0", value: .string("refreshed"))
        try await store.cacheProjection(key: "new", value: .string("latest"))
        await XCTAssertEqualA(try await store.projection(key: "q0"), .string("refreshed"))
        await XCTAssertEqualA(try await store.projection(key: "q1"), nil)
        await XCTAssertEqualA(try await store.draft(channelID: "c")?.html, "recover me")
        try await store.cacheProjection(key: "new", value: .string(String(repeating: "x", count: AccountStore.maxProjectionBytes)))
        await XCTAssertEqualA(try await store.projection(key: "new"), nil)
    }

    func testCollectionCacheHasAnAggregateByteBudget() async throws {
        let store = try AccountStore(directory: track(makeStoreDirectory()))
        let payload = JSONValue.string(String(repeating: "x", count: AccountStore.maxProjectionBytes - 16))
        for index in 0..<10 { try await store.cacheProjection(key: "large\(index)", value: payload) }
        await XCTAssertEqualA(try await store.projection(key: "large0"), nil)
        await XCTAssertEqualA(try await store.projection(key: "large9"), payload)
    }

    func testRemoveRevokedChannelsDeletesChannelAndHistoryButNotUnsentWork() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        try await store.cacheChannels([makeChannel(id: "c1", title: "Alpha"), makeChannel(id: "c2", title: "Beta")])
        try await store.cacheMessages([
            makeMessage(id: "r1", channel: "c1", creation: creation(1), text: "<p>revoked-secret-word</p>"),
            makeMessage(id: "k1", channel: "c2", creation: creation(2), text: "<p>kept-word</p>"),
        ])
        try await store.saveDraft(Draft(channelID: "c1", html: "unsent"))
        let op = try await store.acceptDraft(channelID: "c1")

        try await store.removeRevokedChannels(allowed: ["c2"])
        await XCTAssertEqualA(try await store.channels().map(\.id), ["c2"])
        await XCTAssertTrueA((try await store.messages(channelID: "c1")).isEmpty)
        await XCTAssertTrueA((try await store.search("revoked-secret-word")).isEmpty)
        await XCTAssertEqualA(try await store.search("kept-word").map(\.id), ["k1"])
        // Drafts and the outbox are durable unsent work: never revoked away.
        await XCTAssertEqualA(try await store.operations().map(\.id), [op.id])
    }

    func testClearHistoryPreservesUnsentWorkAndProjections() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        try await store.cacheChannels([makeChannel(id: "c1", title: "Alpha")])
        try await store.cacheMessages([makeMessage(id: "m1", channel: "c1", creation: creation(1), text: "<p>gone-word</p>")])
        try await store.saveDraft(Draft(channelID: "c1", html: "send"))
        let op = try await store.acceptDraft(channelID: "c1")
        try await store.saveDraft(Draft(channelID: "c2", html: "draft"))
        try await store.cacheProjection(key: "k", value: .string("v"))
        try await store.pendingVisit(channelID: "c1", timestamp: "t1")

        try await store.clearHistory()
        await XCTAssertTrueA((try await store.messages(channelID: "c1")).isEmpty)
        await XCTAssertTrueA((try await store.search("gone-word")).isEmpty)
        await XCTAssertEqualA(try await store.draft(channelID: "c2")?.html, "draft")
        await XCTAssertEqualA(try await store.operations().map(\.id), [op.id])
        await XCTAssertEqualA(try await store.visits(), ["c1": "t1"])
        await XCTAssertEqualA(try await store.channels().map(\.id), ["c1"])
        // The documented contract: projections survive clearing history.
        await XCTAssertEqualA(try await store.projection(key: "k"), .string("v"))
    }

    func testOutboxIsNeverAgeDeleted() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        try await store.saveDraft(Draft(channelID: "c", html: "old send"))
        let op = try await store.acceptDraft(channelID: "c")
        // Age the row artificially (the 24h pause-for-review policy lives in the
        // app layer; storage itself must never expire durable work).
        let q = try openDB(dir)
        try await q.write { db in
            try db.execute(sql: "UPDATE operations SET createdAt = 0 WHERE id = ?", arguments: [op.id.uuidString])
        }
        try await store.cacheMessages([makeMessage(id: "m1", channel: "c", creation: creation(1), text: "<p>x</p>")])
        try await store.cacheChannels([makeChannel(id: "c", title: "Alpha")])

        try await store.clearHistory()
        try await store.removeRevokedChannels(allowed: [])
        try await store.recoverInterruptedOperations()
        let ops = try await store.operations()
        XCTAssertEqual(ops.map(\.id), [op.id])
        XCTAssertEqual(ops[0].html, "old send")
    }

    func testProjectionsRoundTrip() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        await XCTAssertNilA(try await store.projection(key: "k"))
        try await store.cacheProjection(key: "k", value: .array([.number(1), .string("two"), .bool(true), .null]))
        await XCTAssertEqualA(try await store.projection(key: "k"), .array([.number(1), .string("two"), .bool(true), .null]))
        try await store.cacheProjection(key: "k", value: .object(["nested": .object(["a": .number(2)])]))
        await XCTAssertEqualA(try await store.projection(key: "k"), .object(["nested": .object(["a": .number(2)])]))
    }

    // MARK: Isolation

    func testStoresOnDifferentDirectoriesAreFullyIsolated() async throws {
        let dirA = track(makeStoreDirectory())
        let dirB = track(makeStoreDirectory())
        let a = try AccountStore(directory: dirA)
        let b = try AccountStore(directory: dirB)

        try await a.saveDraft(Draft(channelID: "cA", html: "A"))
        let opA = try await a.acceptDraft(channelID: "cA")
        try await a.cacheMessages([makeMessage(id: "mA", channel: "cA", creation: creation(1), text: "<p>alpha-word</p>")])
        try await a.cacheChannels([makeChannel(id: "chA", title: "A")])
        try await a.cacheProjection(key: "k", value: .string("A"))
        try await a.pendingVisit(channelID: "cA", timestamp: "tA")

        await XCTAssertNilA(try await b.draft(channelID: "cA"))
        await XCTAssertTrueA((try await b.operations()).isEmpty)
        await XCTAssertTrueA((try await b.messages(channelID: "cA")).isEmpty)
        await XCTAssertTrueA((try await b.channels()).isEmpty)
        await XCTAssertNilA(try await b.projection(key: "k"))
        await XCTAssertTrueA((try await b.visits()).isEmpty)
        await XCTAssertTrueA((try await b.search("alpha-word")).isEmpty)

        await XCTAssertEqualA(try await a.operations().map(\.id), [opA.id])
        await XCTAssertEqualA(try await a.search("alpha-word").map(\.id), ["mA"])
    }

    func testConcurrentAccessIsSerializedByTheActor() async throws {
        let dir = track(makeStoreDirectory())
        let store = try AccountStore(directory: dir)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<40 {
                group.addTask { try? await store.saveDraft(Draft(channelID: "c\(i % 4)", html: "html-\(i)", caret: i)) }
                group.addTask { try? await store.pendingVisit(channelID: "shared", timestamp: "2026-11-07 10:\(String(format: "%02d", i)):00.000000") }
                group.addTask { try? await store.cacheMessages([RavenMessage(raw: .object(["name": .string("m\(i)"), "channel_id": .string("c\(i % 4)"), "creation": .string("2026-01-01 00:00:00.00000\(i % 10)"), "text": .string("<p>concurrent \(i)</p>")]))]) }
            }
        }
        // Monotonic watermark: the highest timestamp wins under concurrency.
        await XCTAssertEqualA(try await store.visits(), ["shared": "2026-11-07 10:39:00.000000"])
        for c in 0..<4 {
            let html = try await store.draft(channelID: "c\(c)")?.html
            XCTAssertNotNil(html?.hasPrefix("html-"))
        }
        await XCTAssertEqualA(try await store.search("concurrent").count, 40)
    }
}
