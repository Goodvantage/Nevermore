import AppKit
import NevermoreCore
import RavenProtocol

/// Hidden-window checks of the thread pill: it sits under a message
/// that started a thread and under no other, copies leave it out, and a
/// click opens that thread beside the conversation. A disposable demo
/// store; a thread root's channel is known locally, so nothing reaches a
/// server.
@MainActor enum ThreadLineSelfChecks {
    static func run(app: AppDelegate) async throws -> [(String, Bool)] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NevermoreThreadLineCheck-\(UUID())")
        // Cleanup is registered before any setup that can throw, so a
        // failed fixture still stops its session and removes its files.
        defer { try? FileManager.default.removeItem(at: directory) }
        let account = Account(origin: URL(string: "https://demo.invalid")!, user: "thread-line-fixture@example.invalid", siteName: "Fixture", clientID: "demo")
        let session = try AccountSession(account: account, directory: directory, demo: true)
        defer { session.stop() }
        let channel = RavenChannel(raw: .object(["name": .string("thread-line"), "channel_name": .string("Thread line")]))
        session.channels = [channel]
        func message(_ id: String, _ text: String, minute: Int, fields: [String: JSONValue] = [:]) -> RavenMessage {
            let base: [String: JSONValue] = ["name": .string(id), "channel_id": .string(channel.id), "owner": .string("other-fixture@example.invalid"), "creation": .string(String(format: "2026-11-08 12:%02d:00.000000", minute)), "text": .string("<p>\(text)</p>"), "message_type": .string("Text")]
            return RavenMessage(raw: .object(base.merging(fields) { _, new in new }))
        }
        try await session.store.cacheMessages([
            message("thread-root", "Started a thread.", minute: 1, fields: ["is_thread": .bool(true)]),
            message("thread-plain", "No thread here.", minute: 2),
            message("thread-known", "Thread started from this Mac.", minute: 3)
        ])
        // Created here a moment ago: the cached row does not say so yet.
        session.knownThreads.insert("thread-known")
        let controller = ConversationWindow(app: app, session: session)
        defer { controller.closeThreadInspector(); controller.close() }
        guard let window = controller.window, let storage = controller.transcript.textStorage else { return [("the thread line fixture has a window", false)] }
        // Wide enough for the thread to open beside the conversation.
        window.setFrame(NSRect(x: 0, y: 0, width: ThreadInspector.minimumWindowWidth + 200, height: 760), display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        controller.select(channel)
        await controller.loadTask?.value; await controller.renderTask?.value

        var checks: [(String, Bool)] = []
        func pill(in id: String) -> (index: Int, link: URL?, cell: ThreadPillCell)? {
            guard let range = controller.messageRanges.first(where: { $0.1.id == id })?.0 else { return nil }
            var found: (Int, URL?, ThreadPillCell)?
            storage.enumerateAttribute(.attachment, in: range) { value, at, stop in
                guard let cell = (value as? NSTextAttachment)?.attachmentCell as? ThreadPillCell else { return }
                found = (at.location, storage.attribute(.link, at: at.location, effectiveRange: nil) as? URL, cell); stop.pointee = true
            }
            return found
        }
        let root = pill(in: "thread-root")
        // The demo counts the replies a moment after the first render: the
        // pill says Replies until then, and "Thread, <count>…" after.
        let label = root?.cell.accessibilityLabel() ?? ""
        checks.append(("a message that started a thread shows a thread pill", root?.link == TranscriptStyle.threadLink(for: "thread-root")
            && label.hasPrefix("Thread, ") && root?.cell.accessibilityRole() == .link))
        checks.append(("a thread started from this Mac shows a thread pill before the server says so", pill(in: "thread-known") != nil))
        checks.append(("a message without a thread shows no thread pill", controller.messageRanges.contains { $0.1.id == "thread-plain" } && pill(in: "thread-plain") == nil))

        if let range = controller.messageRanges.first(where: { $0.1.id == "thread-root" })?.0 {
            let pasteboard = NSPasteboard(name: NSPasteboard.Name("NevermoreThreadLineCheck-\(UUID())"))
            defer { pasteboard.releaseGlobally() }
            controller.transcript.setSelectedRange(range)
            pasteboard.clearContents()
            _ = controller.transcript.writeSelection(to: pasteboard, type: .string)
            let copied = pasteboard.string(forType: .string) ?? ""
            checks.append(("a copied thread root leaves its thread pill out", copied.contains("Started a thread.") && !copied.localizedCaseInsensitiveContains("replies") && !copied.contains("\u{FFFC}")))
        } else {
            checks.append(("a copied thread root leaves its thread pill out", false))
        }

        // The caret is on another message when the pill is clicked.
        if let root, let link = root.link, let plain = controller.messageRanges.first(where: { $0.1.id == "thread-plain" })?.0 {
            controller.transcript.setSelectedRange(NSRange(location: plain.location, length: 0))
            _ = controller.textView(controller.transcript, clickedOnLink: link, at: root.index)
            for _ in 0..<100 where controller.threadInspector?.rootMessage.id != "thread-root" { try await Task.sleep(for: .milliseconds(20)) }
            checks.append(("a click on a thread pill opens that thread beside the conversation and selects its message",
                           controller.threadInspector?.rootMessage.id == "thread-root" && controller.selectedMessage?.id == "thread-root"))
        } else {
            checks.append(("a click on a thread pill opens that thread beside the conversation and selects its message", false))
        }

        // Before its count arrives a pill names what it will count, and the
        // count with its avatars does not make the pill taller, so the
        // messages under it stay where they are.
        func pillCell(_ summary: ThreadSummary?, avatars: [NSImage]) -> ThreadPillCell? {
            guard let link = TranscriptStyle.threadLink(for: "thread-root") else { return nil }
            let line = TranscriptMedia.threadPill(link: link, summary: summary, unread: nil, participantNames: [], avatars: avatars, isOpen: false, metrics: TranscriptMetrics(size: 14, compact: false), afterText: false)
            var cell: ThreadPillCell?
            line.enumerateAttribute(.attachment, in: NSRange(location: 0, length: line.length)) { value, _, stop in
                if let found = (value as? NSTextAttachment)?.attachmentCell as? ThreadPillCell { cell = found; stop.pointee = true }
            }
            return cell
        }
        let waiting = pillCell(nil, avatars: [])
        let counted = pillCell(ThreadSummary(replyCount: 5, participants: ["other-fixture@example.invalid"]), avatars: [RavenPortrait.image(named: "other-fixture@example.invalid")])
        checks.append(("a pill whose count has not arrived says Replies", waiting?.words.text.string == "Replies" && counted?.words.text.string == "5 replies"))
        checks.append(("a pill keeps its height when its count and avatars arrive", waiting != nil && waiting?.size.height == counted?.size.height))
        return checks
    }
}
