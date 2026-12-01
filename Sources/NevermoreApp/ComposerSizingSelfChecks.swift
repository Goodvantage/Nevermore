import AppKit
import NevermoreCore

@MainActor enum ComposerSizingSelfChecks {
    static func run(app: AppDelegate) -> [(String, Bool)] {
        let controller = ConversationWindow(app: app, session: nil)
        defer { controller.close() }
        controller.showWindow(nil)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let composer = controller.composer
        guard let layout = composer.layoutManager, let container = composer.textContainer, let font = composer.font else { return [("composer sizing has native text layout", false)] }
        let threeLines = (layout.defaultLineHeight(for: font) * 3 + composer.textContainerInset.height * 2).rounded(.up)
        func height(_ text: String) -> CGFloat {
            composer.string = text
            controller.updateComposerHeight()
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            return controller.composerHeight.constant
        }
        var results: [(String, Bool)] = []
        results.append(("an empty composer reserves three lines", abs(height("") - threeLines) < 1))
        results.append(("one line keeps the three-line composer height", abs(height("One") - threeLines) < 1))
        let three = height("One\nTwo\nThree")
        layout.ensureLayout(for: container)
        results.append(("three composer lines fit without increasing the default height", abs(three - threeLines) < 1 && layout.usedRect(for: container).height + composer.textContainerInset.height * 2 <= three + 1))
        results.append(("a fourth composer line grows beyond the default", height("One\nTwo\nThree\nFour") > threeLines))
        results.append(("long drafts retain the composer height cap", height(Array(repeating: "Line", count: 40).joined(separator: "\n")) == ComposerMetrics.maximumHeight))
        results.append(("clearing a long draft returns to three lines", abs(height("") - threeLines) < 1))
        // Auto Layout constrains the alignment rect, not the larger frame
        // that AppKit reserves for a button's focus ring and image insets.
        results.append(("composer icon controls stay compact beside the taller editor", [controller.attachButton, controller.emojiButton, controller.sendButton].allSatisfy { abs($0.alignmentRect(forFrame: $0.frame).height - 32) < 1 }))
        controller.manualComposerHeight = 260
        let manual = height("One")
        results.append(("manual height exceeds the automatic cap", manual > ComposerMetrics.maximumHeight))
        results.append(("typing and clearing retain manual height", abs(height("") - manual) < 1 && abs(height("One\nTwo") - manual) < 1))
        controller.composerResizeHandle.onDrag?(-24)
        results.append(("dragging the top edge resizes the inline editor", abs(controller.composerHeight.constant - (manual - 24)) < 1))
        controller.manualComposerHeight = 10_000
        controller.updateComposerHeight(); controller.window?.contentView?.layoutSubtreeIfNeeded()
        results.append(("manual height is bounded by the conversation", controller.composerGlass.frame.height <= (controller.contentController?.view.bounds.height ?? 0) * 0.6 + 2))
        controller.composerResizeHandle.onReset?()
        results.append(("reset restores automatic sizing", controller.manualComposerHeight == nil && abs(height("") - threeLines) < 1))
        return results
    }

    /// Markdown source grows the composer by the engine's own line height,
    /// so a draft below the height cap never scrolls inside it.
    static func runMarkdown(in owner: ConversationWindow) async -> [(String, Bool)] {
        guard let session = owner.session, let channel = owner.channel else { return [("Markdown sizing fixture has a conversation", false)] }
        var results: [(String, Bool)] = []
        do {
            let original = try await session.store.draft(channelID: channel.id)
            // A previous fixture's draft restore loads asynchronously and
            // would switch the composer back to Visual mode.
            try await Task.sleep(for: .milliseconds(150))
            owner.inlineComposer.switchMode(.markdown)
            try await Task.sleep(for: .milliseconds(50))
            guard owner.inlineComposer.mode == .markdown, let source = owner.inlineComposer.textView, let scroll = source.enclosingScrollView, let document = scroll.documentView else { return [("Markdown sizing fixture mounts the source editor", false)] }
            func settle() async throws {
                try await Task.sleep(for: .milliseconds(40))
                owner.window?.contentView?.layoutSubtreeIfNeeded()
            }
            func fitsUnscrolled() -> Bool { scroll.contentView.bounds.minY == 0 && document.frame.height <= scroll.contentView.bounds.height + 0.5 }
            source.insertText("", replacementRange: NSRange(location: 0, length: source.string.utf16.count))
            try await settle()
            var fits = true
            for line in 0..<12 {
                source.insertText(line == 0 ? "line" : "\nline", replacementRange: NSRange(location: source.string.utf16.count, length: 0))
                try await settle()
                if owner.composerHeight.constant < ComposerMetrics.maximumHeight { fits = fits && fitsUnscrolled() }
            }
            results.append(("a Markdown draft below the height cap fits without scrolling", fits))
            results.append(("Markdown lines grow the composer to its height cap", owner.composerHeight.constant == ComposerMetrics.maximumHeight))
            // A window that opens on a saved Markdown draft measures it before
            // the engine has styled it.
            await owner.saveTask?.value
            let loaded = (1...6).map { "row \($0)" }.joined(separator: "\n")
            try await session.save(Draft(channelID: channel.id, editorState: DraftEditorState(mode: .markdown, source: loaded, selection: 0, selectionLength: 0)))
            let fresh = ConversationWindow(app: owner.app, session: session, lastFrameAutosaveName: nil)
            owner.app.windows.append(fresh)
            defer { fresh.close() }
            fresh.select(channel); fresh.showWindow(nil)
            await fresh.loadTask?.value; await fresh.renderTask?.value
            try await Task.sleep(for: .milliseconds(250))
            fresh.window?.contentView?.layoutSubtreeIfNeeded()
            if let freshSource = fresh.inlineComposer.textView, let freshScroll = freshSource.enclosingScrollView, let freshDocument = freshScroll.documentView {
                results.append(("a window opening on a Markdown draft sizes it to fit without scrolling",
                                fresh.inlineComposer.mode == .markdown && freshSource.string == loaded && freshScroll.contentView.bounds.minY == 0
                                && freshDocument.frame.height <= freshScroll.contentView.bounds.height + 0.5 && fresh.composerHeight.constant > ComposerMetrics.minimumHeight))
            } else { results.append(("a window opening on a Markdown draft mounts its source editor", false)) }
            await owner.saveTask?.value
            try await session.save(original ?? Draft(channelID: channel.id))
            owner.restoreDraft()
        } catch { results.append(("Markdown sizing fixture: \(error.localizedDescription)", false)) }
        return results
    }
}
