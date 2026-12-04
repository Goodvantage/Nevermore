import AppKit
import NevermoreCore
import RavenProtocol

/// Hidden-window checks that the outbox offers a way out of every send it
/// holds: Cancel Send for one never tried, Discard for one tried, parked for
/// review or refused, and neither while one is in flight. A demo session
/// never flushes, so the seeded states stay put. Nothing reaches a server.
@MainActor enum OutboxSelfChecks {
    static func run(app: AppDelegate) async throws -> [(String, Bool)] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NevermoreOutboxCheck-\(UUID())")
        let account = Account(origin: URL(string: "https://demo.invalid")!, user: "outbox-fixture@example.invalid", siteName: "Fixture", clientID: "demo")
        let session = try AccountSession(account: account, directory: directory, demo: true)
        let owner = ConversationWindow(app: app, session: session)
        defer { owner.close(); session.stop(); try? FileManager.default.removeItem(at: directory) }
        guard let outbox = OutboxWindow(owner: owner) else { return [("the outbox fixture has a window", false)] }
        defer { outbox.close() }

        let store = session.store
        func queue(_ text: String, then state: SendState? = nil, attempted: Bool = false) async throws -> UUID {
            try await store.saveDraft(Draft(channelID: "outbox-fixture", html: "<p>\(text)</p>"))
            var operation = try await store.acceptDraft(channelID: "outbox-fixture")
            if attempted, let claimed = try await store.beginAttempt(id: operation.id) { operation = claimed }
            if let state {
                operation.state = state
                try await store.updateOperation(operation)
            }
            return operation.id
        }
        let untried = try await queue("untried")
        let retried = try await queue("retried", then: .retryable, attempted: true)
        let parked = try await queue("parked", then: .needsReview)
        let refused = try await queue("refused", then: .rejected, attempted: true)
        let leaving = try await queue("leaving", attempted: true)

        outbox.reload()
        for _ in 0..<200 where outbox.operations.count < 5 { try await Task.sleep(for: .milliseconds(10)) }
        func button(for id: UUID) -> (title: String, enabled: Bool)? {
            guard let row = outbox.operations.firstIndex(where: { $0.id == id }) else { return nil }
            outbox.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            return (outbox.cancelButton.title, outbox.cancelButton.isEnabled)
        }

        var checks: [(String, Bool)] = []
        checks.append(("the outbox lists every seeded send", outbox.operations.count == 5))
        let untriedButton = button(for: untried)
        checks.append(("a send never tried offers Cancel Send", untriedButton?.title == "Cancel Send…" && untriedButton?.enabled == true))
        let discardable = [retried, parked, refused].map(button(for:))
        checks.append(("a send tried, parked for review or refused offers Discard", discardable.allSatisfy { $0?.title == "Discard…" && $0?.enabled == true }))
        checks.append(("a send in flight offers neither", button(for: leaving)?.enabled == false))
        return checks
    }
}
