import AppKit
import NevermoreCore
import RavenProtocol

/// Hidden-window checks of Copy Message Text: the selected message reaches
/// a private pasteboard as plain text, with spoilers masked, without the
/// reader selecting its text. Uses a disposable store and the demo wire.
@MainActor enum MessageCopySelfChecks {
    static func run(app: AppDelegate) async throws -> [(String, Bool)] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NevermoreMessageCopyCheck-\(UUID())")
        let account = Account(origin: URL(string: "https://demo.invalid")!, user: "copy-fixture@example.invalid", siteName: "Fixture", clientID: "demo")
        let session = try AccountSession(account: account, directory: directory, demo: true)
        session.demoWire = DemoWire(session: session)
        let channel = RavenChannel(raw: .object(["name": .string("copying"), "channel_name": .string("copying")]))
        session.channels = [channel]
        func message(_ id: String, _ fields: [String: JSONValue]) -> RavenMessage {
            let base: [String: JSONValue] = ["name": .string(id), "channel_id": .string(channel.id), "owner": .string("other-fixture@example.invalid"), "creation": .string("2026-11-08 12:00:00.000000"), "message_type": .string("Text")]
            return RavenMessage(raw: .object(base.merging(fields) { _, new in new }))
        }
        try await session.store.cacheMessages([
            message("formatted", ["text": .string(#"<p>Ship <strong>today</strong>, the code is <span data-spoiler="true">hunter2</span>.</p>"#)]),
            message("file", ["text": .string(""), "message_type": .string("File"), "file": .string("/private/files/report%20final.pdf")]),
            message("captioned", ["text": .string("<p>Quarterly report attached.</p>"), "message_type": .string("File"), "file": .string("/private/files/quarterly.pdf")]),
            message("named", ["text": .string("<p>See quarterly.pdf.</p>"), "message_type": .string("File"), "file": .string("/private/files/quarterly.pdf")]),
            message("similar", ["text": .string("<p>See quarterly.pdf.bak for the previous version.</p>"), "message_type": .string("File"), "file": .string("/private/files/quarterly.pdf")]),
            message("linked", ["text": .string(#"<p>Read <a href="https://example.com/spec">the spec</a> first.</p>"#), "creation": .string("2026-11-08 12:01:00.000000")]),
            message("mailed", ["text": .string(#"<p>Write to <a href="mailto:ops%40example.com?subject=Hi">ops</a>.</p>"#), "creation": .string("2026-11-08 12:02:00.000000")])
        ])

        let controller = ConversationWindow(app: app, session: session)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("NevermoreMessageCopyCheck-\(UUID())"))
        defer { pasteboard.releaseGlobally(); controller.close(); session.stop(); try? FileManager.default.removeItem(at: directory) }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.select(channel)
        await controller.loadTask?.value; await controller.renderTask?.value
        var checks: [(String, Bool)] = []
        func check(_ label: String, _ value: Bool) { checks.append((label, value)) }
        func select(_ id: String) { if let range = controller.messageRanges.first(where: { $0.1.id == id })?.0 { controller.transcript.setSelectedRange(NSRange(location: range.location, length: 0)) } }

        select("formatted")
        let item = NSMenuItem(title: "Copy Message Text", action: #selector(ConversationWindow.copyMessageText(_:)), keyEquivalent: "")
        check("Copy Message Text is available with only a caret in the message", controller.transcript.selectedRange().length == 0 && controller.validateMenuItem(item))
        controller.copyMessageText(to: pasteboard)
        check("Copy Message Text copies the message as plain text with its spoiler masked", pasteboard.string(forType: .string) == "Ship today, the code is [Spoiler].")
        select("file")
        controller.copyMessageText(to: pasteboard)
        check("Copy Message Text names a file message's attachment", pasteboard.string(forType: .string) == "[Attachment: report final.pdf]")
        select("captioned")
        controller.copyMessageText(to: pasteboard)
        check("Copy Message Text keeps a captioned attachment's file name", pasteboard.string(forType: .string) == "Quarterly report attached.\n[Attachment: quarterly.pdf]")
        select("named")
        controller.copyMessageText(to: pasteboard)
        check("Copy Message Text does not repeat a caption that names the file", pasteboard.string(forType: .string) == "See quarterly.pdf.")
        select("similar")
        controller.copyMessageText(to: pasteboard)
        check("Copy Message Text keeps the attachment when a similar filename appears",
              pasteboard.string(forType: .string) == "See quarterly.pdf.bak for the previous version.\n[Attachment: quarterly.pdf]")
        check("the message's context menu offers Copy Text", controller.messageContextMenu()?.items.contains { $0.action == #selector(ConversationWindow.copyMessageText(_:)) && $0.title == "Copy Text" } == true)
        // A right-click on a link offers the link itself, not only the
        // message's permalink, which is titled Copy Message Link.
        /// Right-clicks `text` in message `id`. The selection is a caret there
        /// unless `selection` names text to select first, from the start of
        /// one message's text to the end of another's.
        func menu(at text: String, in id: String, selecting selection: (from: String, fromMessage: String, to: String, toMessage: String)? = nil) -> NSMenu? {
            guard let range = controller.messageRanges.first(where: { $0.1.id == id })?.0, let storage = controller.transcript.textStorage,
                  let layout = controller.transcript.layoutManager, let container = controller.transcript.textContainer, let window = controller.window else { return nil }
            let string = storage.string as NSString
            let found = string.range(of: text, options: [], range: range)
            guard found.location != NSNotFound else { return nil }
            controller.transcript.setSelectedRange(NSRange(location: found.location, length: 0))
            if let selection {
                guard let first = controller.messageRanges.first(where: { $0.1.id == selection.fromMessage })?.0,
                      let last = controller.messageRanges.first(where: { $0.1.id == selection.toMessage })?.0 else { return nil }
                let start = string.range(of: selection.from, options: [], range: first), end = string.range(of: selection.to, options: [], range: last)
                guard start.location != NSNotFound, end.location != NSNotFound else { return nil }
                controller.transcript.setSelectedRange(NSRange(location: start.location, length: NSMaxRange(end) - start.location))
            }
            let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: found.location + 1, length: 1), actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: controller.transcript.textContainerOrigin.x, dy: controller.transcript.textContainerOrigin.y)
            let point = controller.transcript.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return nil }
            return controller.transcript.menu(for: event)
        }
        let linkMenu = menu(at: "the spec", in: "linked")
        let linkItems = linkMenu?.items.prefix(2).map { ($0.title, ($0.representedObject as? URL)?.absoluteString) }
        check("a link's context menu opens and copies that link and keeps Copy Message Link",
              linkItems?.map(\.0) == ["Open Link", "Copy Link"] && linkItems?.allSatisfy { $0.1 == "https://example.com/spec" } == true
                  && linkMenu?.items.contains { $0.title == "Copy Message Link" && $0.action == #selector(ConversationWindow.copyMessageLink(_:)) } == true)
        // The items run the window's own link commands, enabled. Those write
        // to the general pasteboard, so the copies below go through the same
        // helper to a private one.
        func runsLinkCommand(_ item: NSMenuItem?, _ action: Selector) -> Bool {
            guard let item else { return false }
            return item.target === controller && item.action == action && controller.validateMenuItem(item)
        }
        let copyItem = linkMenu?.items.first { $0.title == "Copy Link" }
        check("Open Link and Copy Link run the window's enabled link commands",
              runsLinkCommand(linkMenu?.items.first { $0.title == "Open Link" }, #selector(ConversationWindow.openContextLink(_:)))
                  && runsLinkCommand(copyItem, #selector(ConversationWindow.copyContextLink(_:))))
        if let url = copyItem?.representedObject as? URL { controller.copyLink(url, to: pasteboard) }
        check("Copy Link puts the link on the pasteboard", pasteboard.string(forType: .string) == "https://example.com/spec" && NSURL(from: pasteboard)?.absoluteString == "https://example.com/spec")
        let mailMenu = menu(at: "ops", in: "mailed")
        let copyAddress = mailMenu?.items.first { $0.title == "Copy Email Address" }
        if let url = copyAddress?.representedObject as? URL { controller.copyLink(url, to: pasteboard) }
        check("a mail link's menu copies the bare address", runsLinkCommand(copyAddress, #selector(ConversationWindow.copyContextLink(_:))) && pasteboard.string(forType: .string) == "ops@example.com")
        let plainMenu = menu(at: "first", in: "linked")
        check("plain text in a linked message offers no link commands", plainMenu != nil && plainMenu?.items.contains { $0.title == "Open Link" } == false)
        // NSTextView keeps a selection on a right-click elsewhere; the menu
        // must not pair this link with the selected message's commands.
        let elsewhere = menu(at: "the spec", in: "linked", selecting: ("Ship", "formatted", "today", "formatted"))
        check("a right-click on a link outside a selection acts on the clicked message",
              elsewhere?.items.first?.title == "Open Link" && controller.selectedMessage?.id == "linked" && controller.transcript.selectedRange().length == 0)
        let inside = menu(at: "the spec", in: "linked", selecting: ("Read", "linked", "first", "linked"))
        check("a right-click inside a selection keeps it for Copy",
              inside?.items.first?.title == "Open Link" && inside?.items.contains { $0.action == #selector(NSText.copy(_:)) } == true
                  && controller.transcript.selectedRange().length > 0 && controller.selectedMessage?.id == "linked")
        let spanning = menu(at: "the spec", in: "linked", selecting: ("Ship", "formatted", "first", "linked"))
        check("a link inside a selection that starts in another message offers no link commands",
              spanning?.items.contains { $0.title == "Open Link" } == false && spanning?.items.contains { $0.action == #selector(NSText.copy(_:)) } == true
                  && controller.selectedMessage?.id == "formatted")
        // Blank space above or below the text is on no message, so a
        // right-click there keeps the selection rather than moving the menu
        // to whichever message is nearest.
        do {
            let transcript = controller.transcript, string = transcript.string as NSString
            let used = transcript.layoutManager.flatMap { layout in transcript.textContainer.map { layout.usedRect(for: $0) } }?
                .offsetBy(dx: transcript.textContainerOrigin.x, dy: transcript.textContainerOrigin.y)
            let blankY = used.flatMap { used -> CGFloat? in
                if transcript.bounds.maxY - used.maxY > 8 { return used.maxY + 4 }
                return used.minY - transcript.bounds.minY > 8 ? used.minY - 4 : nil
            }
            if let linked = controller.messageRanges.first(where: { $0.1.id == "linked" })?.0, let blankY, let window = controller.window {
                let start = string.range(of: "Read", options: [], range: linked), end = string.range(of: "first", options: [], range: linked)
                let selection = NSRange(location: start.location, length: NSMaxRange(end) - start.location)
                transcript.setSelectedRange(selection)
                let point = transcript.convert(NSPoint(x: transcript.bounds.midX, y: blankY), to: nil)
                let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                let blankMenu = event.flatMap { transcript.menu(for: $0) }
                check("a right-click in blank space keeps the selection and its message",
                      blankMenu?.items.contains { $0.action == #selector(NSText.copy(_:)) } == true && transcript.selectedRange() == selection && controller.selectedMessage?.id == "linked")
            } else { check("the transcript fixture has blank space above or below its text", false) }
            // Line fragments tile a message without gaps, so a right-click on
            // the seam between two of its lines is on that message.
            var lines: [NSRect] = []
            if let layout = transcript.layoutManager, let linked = controller.messageRanges.first(where: { $0.1.id == "linked" })?.0 {
                layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(forCharacterRange: linked, actualCharacterRange: nil)) { rect, _, _, _, _ in lines.append(rect) }
            }
            if lines.count >= 2, let window = controller.window,
               let formatted = controller.messageRanges.first(where: { $0.1.id == "formatted" })?.0 {
                let tiled = zip(lines, lines.dropFirst()).allSatisfy { abs($0.maxY - $1.minY) < 0.5 }
                let seam = NSPoint(x: transcript.textContainerOrigin.x + lines[0].midX, y: transcript.textContainerOrigin.y + lines[0].maxY)
                transcript.setSelectedRange(NSRange(location: formatted.location, length: 4))
                let event = NSEvent.mouseEvent(with: .rightMouseDown, location: transcript.convert(seam, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                _ = event.flatMap { transcript.menu(for: $0) }
                check("a right-click on the seam between a message's lines acts on that message",
                      tiled && transcript.selectedRange().length == 0 && controller.selectedMessage?.id == "linked")
            } else { check("the linked fixture message spans two lines", false) }
        }

        controller.transcript.setSelectedRange(NSRange(location: controller.transcript.string.utf16.count, length: 0))
        check("Copy Message Text is unavailable without a message under the caret", controller.selectedMessage == nil && !controller.validateMenuItem(item))
        select("file")
        let transcriptItem = NSMenuItem(title: "Copy Transcript", action: #selector(ConversationWindow.copyTranscript(_:)), keyEquivalent: "")
        func checkCopyBlocked(_ label: String) {
            pasteboard.clearContents()
            pasteboard.setString("unchanged", forType: .string)
            let revision = pasteboard.changeCount
            controller.copyMessageText(to: pasteboard)
            controller.copyFullTranscript(to: pasteboard)
            check(label, !controller.validateMenuItem(item) && !controller.validateMenuItem(transcriptItem) && pasteboard.changeCount == revision)
        }
        let parent = "parent"
        session.channels = [RavenChannel(raw: .object(["name": .string(channel.id), "channel_name": .string("copying"), "parent_channel_id": .string(parent)]))]
        controller.refreshSidebar()
        session.revokedChannels.insert(parent)
        checkCopyBlocked("copy commands respect parent access learned from the refreshed channel")
        session.revokedChannels.remove(parent)
        session.revokedChannels.insert(channel.id)
        check("a revoked message cannot be copied from the menu", !controller.validateMenuItem(item))
        let other = RavenChannel(raw: .object(["name": .string("other"), "channel_name": .string("other")]))
        controller.select(other)
        checkCopyBlocked("copy commands leave the pasteboard alone while the previous channel is still displayed")
        await controller.loadTask?.value; await controller.renderTask?.value
        return checks
    }
}
