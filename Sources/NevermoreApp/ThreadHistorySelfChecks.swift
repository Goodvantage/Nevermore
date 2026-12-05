import AppKit
import NevermoreCore
import RavenProtocol

/// Hidden-window checks of a long thread's history and of a thread's first
/// reply: the pane keeps offering older replies after new ones arrive, a
/// thread window keeps its root while the first reply is on its way, a send
/// waits while the pane composes the same draft, and the renderer keeps a
/// display-only root out of commands and asks for the photos on pills. A
/// disposable demo store; nothing reaches a server.
@MainActor enum ThreadHistorySelfChecks {
    static func run(app: AppDelegate) async throws -> [(String, Bool)] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NevermoreThreadHistoryCheck-\(UUID())")
        // Cleanup is registered before any setup that can throw.
        defer { try? FileManager.default.removeItem(at: directory) }
        let account = Account(origin: URL(string: "https://demo.invalid")!, user: "thread-history-fixture@example.invalid", siteName: "Fixture", clientID: "demo")
        let session = try AccountSession(account: account, directory: directory, demo: true)
        defer { session.stop() }
        let channel = RavenChannel(raw: .object(["name": .string("thread-history"), "channel_name": .string("Thread history")]))
        session.channels = [channel]
        func message(_ id: String, in channelID: String, _ text: String, second: Int, owner: String = "other-fixture@example.invalid", fields: [String: JSONValue] = [:]) -> RavenMessage {
            let creation = String(format: "2026-11-08 %02d:%02d:%02d.000000", 9 + second / 3600, (second / 60) % 60, second % 60)
            let base: [String: JSONValue] = ["name": .string(id), "channel_id": .string(channelID), "owner": .string(owner), "creation": .string(creation), "text": .string("<p>\(text)</p>"), "message_type": .string("Text")]
            return RavenMessage(raw: .object(base.merging(fields) { _, new in new }))
        }
        func reply(_ number: Int) -> RavenMessage {
            message(String(format: "long-reply-%04d", number), in: "long-root", "Long thread reply \(number).", second: 600 + number)
        }
        func partialReply(_ number: Int) -> RavenMessage {
            message("partial-reply-\(number)", in: "partial-root", "Partial thread reply \(number).", second: 3000 + number)
        }
        let longRoot = message("long-root", in: channel.id, "A long thread starts here.", second: 1, fields: ["is_thread": .bool(true)])
        let quietRoot = message("quiet-root", in: channel.id, "A quiet thread starts here.", second: 2, fields: ["is_thread": .bool(true)])
        let partialRoot = message("partial-root", in: channel.id, "A thread opened at a reply starts here.", second: 4, fields: ["is_thread": .bool(true)])
        try await session.store.cacheMessages([longRoot, quietRoot, partialRoot] + (1...650).map(reply) + (1...3).map(partialReply))

        let controller = ConversationWindow(app: app, session: session)
        // Listed, as an open window is, so a send elsewhere sees its pane.
        app.windows.append(controller)
        defer { controller.closeThreadInspector(); controller.close() }
        guard let window = controller.window else { return [("the thread history fixture has a window", false)] }
        // Wide enough for the thread to open beside the conversation.
        window.setFrame(NSRect(x: 0, y: 0, width: ThreadInspector.minimumWindowWidth + 200, height: 760), display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        controller.select(channel)
        await controller.loadTask?.value; await controller.renderTask?.value

        var checks: [(String, Bool)] = []
        let earlier = NSMenuItem(title: "Load Earlier Messages", action: #selector(ThreadInspector.loadEarlier), keyEquivalent: "")

        // A long thread: the pane opens on its newest 500 replies.
        controller.showThreadInspector(root: longRoot)
        guard let pane = controller.threadInspector else { return checks + [("the thread history fixture opens its pane", false)] }
        await pane.waitUntilLoaded()
        func settled(_ condition: () -> Bool) async throws {
            for _ in 0..<250 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
            await pane.waitUntilLoaded()
        }
        checks.append(("a long thread's pane opens on its newest replies with older ones on offer",
                       pane.rows.first?.id == reply(151).id && pane.rows.count == 500 && pane.validateMenuItem(earlier)))
        // The pane sits beside the conversation its thread belongs to, so
        // its header offers no way back there: Open in New Window comes first.
        checks.append(("the thread pane's header has no Show in Channel link",
                       !pane.responds(to: NSSelectorFromString("showParent")) && !pane.responds(to: #selector(ConversationWindow.showInParentChannel(_:)))
                       && (pane.firstKeyView as? NSButton)?.toolTip == "Open in New Window"))
        pane.loadEarlier()
        try await settled { pane.rows.first?.id == reply(51).id }
        checks.append(("Load Earlier in the pane adds the page before the oldest reply", pane.rows.first?.id == reply(51).id && pane.rows.count == 600))
        // A new reply after paging back pushes the oldest paged reply out of
        // the window; the replies before it must stay reachable.
        try await session.store.cacheMessages([reply(651)])
        pane.render()
        try await settled { pane.rows.last?.id == reply(651).id }
        checks.append(("a new reply after paging back keeps older replies on offer", pane.rows.last?.id == reply(651).id && pane.validateMenuItem(earlier)))
        pane.loadEarlier()
        try await settled { pane.rows.first?.id == reply(1).id }
        checks.append(("paging back to a long thread's start counts every reply",
                       pane.rows.first?.id == reply(1).id && pane.rows.count == 651 && pane.transcript.string.contains("651 replies\n") && !pane.validateMenuItem(earlier)))
        controller.closeThreadInspector()

        // The divider never claims the cached replies are the whole thread.
        checks.append(("a thread's divider counts the cached replies only when they are the whole thread",
                       ThreadInspector.dividerTitle(counted: 100, known: nil, complete: false) == "Replies"
                       && ThreadInspector.dividerTitle(counted: 100, known: 300, complete: false) == "300 replies"
                       && ThreadInspector.dividerTitle(counted: 41, known: 40, complete: false) == "41 replies"
                       && ThreadInspector.dividerTitle(counted: 40, known: nil, complete: true) == "40 replies"))

        // A thread without replies, in its own window: its first reply on
        // its way keeps the root above it.
        app.open(session: session, channel: session.localThreadChannel(root: quietRoot))
        guard let threadWindow = app.windows.last, threadWindow !== controller else { return checks + [("the thread history fixture opens a thread window", false)] }
        defer { threadWindow.close() }
        await threadWindow.loadTask?.value; await threadWindow.threadContextTask?.value; await threadWindow.renderTask?.value
        let rootLine = "A quiet thread starts here."
        checks.append(("a thread window without replies shows its root and says so",
                       threadWindow.transcript.string.contains(rootLine) && threadWindow.transcript.string.contains("No replies yet")))
        try await session.store.saveDraft(Draft(channelID: quietRoot.id, html: "<p>First reply on its way</p>"))
        let first = try await session.store.acceptDraft(channelID: quietRoot.id)
        threadWindow.render(); await threadWindow.renderTask?.value
        let pendingText = threadWindow.transcript.string
        _ = try await session.store.discard(id: first.id)
        checks.append(("a thread window keeps its root while the first reply is on its way",
                       pendingText.contains("First reply on its way") && pendingText.contains(rootLine)))

        // Text being composed in the pane holds back a send of the same
        // draft from the thread window. A send that got past that check
        // would end in an alert, at once or when its task runs; any alert
        // is ended rather than left waiting for a click.
        let alertBreaker = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { if NSApp.modalWindow != nil { NSApp.abortModal() } } }
        RunLoop.main.add(alertBreaker, forMode: .modalPanel)
        defer { alertBreaker.invalidate() }
        threadWindow.render(); await threadWindow.renderTask?.value
        controller.showThreadInspector(root: quietRoot)
        if let quietPane = controller.threadInspector {
            await quietPane.waitUntilLoaded()
            let field = quietPane.replyField.textView
            field.setMarkedText("入力", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            threadWindow.status.stringValue = ""
            threadWindow.send(nil)
            let refused = threadWindow.status.stringValue == "Finish text composition in the other window before sending."
            // A send that got past the check runs its course first.
            try await Task.sleep(for: .milliseconds(500))
            field.unmarkText()
            field.string = ""
            let queued = try await session.store.operations(channelID: quietRoot.id)
            checks.append(("a thread window does not send while the pane composes the same reply", refused && queued.isEmpty))
            controller.closeThreadInspector()
        } else {
            checks.append(("a thread window does not send while the pane composes the same reply", false))
        }

        // Opened at a reply, as a search result or a link opens a thread, a
        // window has not seen the thread's newest replies: the cached ones
        // may be only a part, so the divider takes the server's count. The
        // demo counts its cache first; the server's count is set after that.
        let partialChannel = session.localThreadChannel(root: partialRoot)
        func showPartialThread(anchor: String?) async throws -> String {
            threadWindow.select(partialChannel, anchor: anchor)
            await threadWindow.loadTask?.value; await threadWindow.threadContextTask?.value; await threadWindow.renderTask?.value
            try await Task.sleep(for: .milliseconds(300))
            session.threadSummaries.record(partialRoot.id, ThreadSummary(replyCount: 7, participants: []))
            threadWindow.render(); await threadWindow.renderTask?.value
            return threadWindow.transcript.string
        }
        let anchored = try await showPartialThread(anchor: partialReply(2).id)
        checks.append(("a thread window opened at a reply takes the server's reply count", anchored.contains("7 replies\n") && !anchored.contains("3 replies\n")))
        let newest = try await showPartialThread(anchor: nil)
        checks.append(("a thread window that loaded a short thread's newest replies counts them itself", newest.contains("3 replies\n") && !newest.contains("7 replies\n")))

        // Next and Previous Message go on from a caret outside every
        // message, as in the conversation: from the divider under the root
        // to the first reply or back to the root, and from past the last
        // reply nowhere.
        controller.showThreadInspector(root: partialRoot)
        var steps: [Bool] = []
        if let short = controller.threadInspector {
            await short.waitUntilLoaded()
            let ranges = short.messageRanges.map(\.0), end = short.transcript.textStorage?.length ?? 0
            if ranges.count == 4 {
                let divider = NSRange(location: NSMaxRange(ranges[0]), length: 0)
                short.transcript.setSelectedRange(divider); short.nextMessage(nil)
                steps.append(short.transcript.selectedRange().location == ranges[1].location)
                short.transcript.setSelectedRange(divider); short.previousMessage(nil)
                steps.append(short.transcript.selectedRange().location == ranges[0].location)
                short.transcript.setSelectedRange(NSRange(location: end, length: 0)); short.nextMessage(nil)
                steps.append(short.transcript.selectedRange().location == end)
            }
        }
        checks.append(("Next and Previous Message in the thread pane go on from a caret between messages", steps == [true, true, true]))
        if let short = controller.threadInspector {
            checks.append(("the reply count under a thread's root is a label on a rule, without a pill around it", drawsLeadDividerWithoutPill(short.transcript)))
        }

        // The renderer: a display-only System root is no command target,
        // and every render asks for the photos on a pill.
        let metrics = TranscriptMetrics(size: 14, compact: false)
        let event = RavenMessage(raw: .object(["name": .string("event-root"), "channel_id": .string(channel.id), "creation": .string("2026-11-08 08:00:00.000000"), "content": .string("Fixture joined."), "message_type": .string("System")]))
        var leadContext = TranscriptRenderer.Context()
        leadContext.lead = TranscriptRenderer.Lead(message: event, divider: "No replies yet", selectable: false)
        let led = TranscriptRenderer.render([], session: session, metrics: metrics, context: leadContext)
        checks.append(("a display-only System root stays out of the messages commands act on", led.text.string.contains("Fixture joined.") && led.ranges.isEmpty))
        // Raven opens a thread with an event that names who started it; it
        // belongs with the root, above the count of the replies under it.
        func systemEvent(_ id: String, _ text: String, second: Int, kind: String) -> RavenMessage {
            RavenMessage(raw: .object(["name": .string(id), "channel_id": .string("opened-root"), "owner": .string("other-fixture@example.invalid"), "creation": .string(String(format: "2026-11-08 10:00:%02d.000000", second)),
                                       "content": .string(text), "message_type": .string("System"), "json": .string(#"{"event": "\#(kind)", "user": "other-fixture@example.invalid"}"#)]))
        }
        let openedRoot = message("opened-root", in: channel.id, "A thread someone opened starts here.", second: 5, fields: ["is_thread": .bool(true)])
        let created = systemEvent("opened-created", "Fixture created this thread.", second: 1, kind: "thread_created")
        let joined = systemEvent("opened-joined", "Fixture joined.", second: 3, kind: "user_joined")
        let answer = message("opened-answer", in: "opened-root", "The first answer.", second: 3604)
        var openedContext = TranscriptRenderer.Context()
        openedContext.lead = TranscriptRenderer.Lead(message: openedRoot, divider: "2 replies", selectable: true)
        func order(_ rows: [RavenMessage], _ parts: [String]) -> Bool {
            let text = TranscriptRenderer.render(rows, session: session, metrics: metrics, context: openedContext).text.string as NSString
            let locations = parts.map { text.range(of: $0).location }
            return !locations.contains(NSNotFound) && locations == locations.sorted()
        }
        checks.append(("the event that opened a thread sits above its reply count, other events below it",
                       order([created, joined, answer], ["A thread someone opened starts here.", "Fixture created this thread.", "2 replies", "Fixture joined.", "The first answer."])
                        && order([created], ["A thread someone opened starts here.", "Fixture created this thread.", "2 replies"])
                        && order([joined, answer], ["A thread someone opened starts here.", "2 replies", "Fixture joined.", "The first answer."])))
        let pillRoot = message("pill-root", in: channel.id, "A thread with a quiet replier.", second: 3, fields: ["is_thread": .bool(true)])
        session.threadSummaries.record(pillRoot.id, ThreadSummary(replyCount: 2, participants: ["other-fixture@example.invalid", "pill-replier@example.invalid"]))
        let pills = TranscriptRenderer.render([pillRoot], session: session, metrics: metrics, context: TranscriptRenderer.Context())
        checks.append(("every render asks for the photos of the people on a thread pill", pills.authors.contains("pill-replier@example.invalid")))

        // A photo that is not square shows its middle on a pill, as every
        // other avatar does: blue sides, a green middle, so a squeezed photo
        // shows blue at the circle's left edge.
        let wide = NSImage(size: NSSize(width: 40, height: 20), flipped: false) { rect in
            NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).setFill(); rect.fill()
            NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1).setFill(); NSRect(x: 10, y: 0, width: 20, height: 20).fill()
            return true
        }
        let pill = ThreadPillCell(title: "2 replies", newReplies: 0, quiet: false, avatars: [wide], isOpen: false, spokenLabel: "2 replies", metrics: metrics)
        var cropped = false
        if let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(pill.size.width)), pixelsHigh: Int(ceil(pill.size.height)), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
           let context = NSGraphicsContext(bitmapImageRep: bitmap) {
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
            pill.drawContent(in: NSRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
            NSGraphicsContext.restoreGraphicsState()
            // The avatar starts after the pill's 10-point padding.
            let edge = (11...14).map { x -> [Int] in var pixel = [Int](repeating: 0, count: 4); bitmap.getPixel(&pixel, atX: x, y: bitmap.pixelsHigh / 2); return pixel }
            cropped = edge.allSatisfy { $0[1] > 150 && $0[2] < 100 }
        }
        checks.append(("a thread pill shows the middle of a photo that is not square", cropped))
        return checks
    }

    /// Whether the transcript draws the divider under its lead as a rule
    /// beside its label, without the pill a day divider has. The pill's top
    /// edge ran 4 points above the label: with no pill that row matches the
    /// background above it, while the rule's row beside the label does not.
    private static func drawsLeadDividerWithoutPill(_ transcript: TranscriptView) -> Bool {
        guard let storage = transcript.textStorage, let layout = transcript.layoutManager, let container = transcript.textContainer else { return false }
        var label: NSRange?
        storage.enumerateAttribute(.nevermoreLeadDivider, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            guard value as? Bool == true else { return }
            label = NSRange(location: range.location, length: max(0, range.length - 1)); stop.pointee = true
        }
        guard let label, label.length > 0 else { return false }
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(forCharacterRange: label, actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: transcript.textContainerOrigin.x, dy: transcript.textContainerOrigin.y)
        // The transcript is flipped: the top is the smaller y. The rule runs
        // through the label's middle, up to 10 points from its side.
        let capture = NSRect(x: (rect.minX - 24).rounded(), y: (rect.minY - 12).rounded(), width: (rect.width + 24).rounded(), height: (rect.height + 12).rounded())
        guard transcript.visibleRect.contains(capture), let bitmap = transcript.bitmapImageRepForCachingDisplay(in: capture) else { return false }
        transcript.cacheDisplay(in: capture, to: bitmap)
        let scale = CGFloat(bitmap.pixelsHigh) / capture.height
        func color(at point: NSPoint) -> NSColor? {
            bitmap.colorAt(x: Int(((point.x - capture.minX) * scale).rounded(.down)), y: Int(((point.y - capture.minY) * scale).rounded(.down)))?.usingColorSpace(.sRGB)
        }
        func difference(_ one: NSPoint, _ other: NSPoint) -> CGFloat {
            guard let a = color(at: one), let b = color(at: other) else { return -1 }
            return [abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent), abs(a.alphaComponent - b.alphaComponent)].max() ?? -1
        }
        let pillEdge = difference(NSPoint(x: rect.midX, y: rect.minY - 4), NSPoint(x: rect.midX, y: rect.minY - 9))
        let ruleRow = rect.midY.rounded()
        let rule = difference(NSPoint(x: rect.minX - 20, y: ruleRow), NSPoint(x: rect.minX - 20, y: ruleRow - 5))
        print("MEASURE lead divider: the row of a pill's top edge differs from the background by \(pillEdge), the rule's row by \(rule)")
        return pillEdge >= 0 && pillEdge < 0.02 && rule > 0.03
    }
}
