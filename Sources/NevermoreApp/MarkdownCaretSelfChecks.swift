import AppKit
import NevermoreCore

/// Real key events through NSApplication's event loop: the Markdown source
/// must keep the caret on screen as typing or the arrow keys move it past
/// the last visible line.
@MainActor enum MarkdownCaretSelfChecks {
    /// Whether the caret's whole line lies inside the editor's viewport.
    static func caretLineIsVisible(in text: NSTextView) -> Bool { lineIsVisible(in: text, at: text.selectedRange().location) }

    /// Whether the whole line at `offset` lies inside the editor's viewport.
    static func lineIsVisible(in text: NSTextView, at offset: Int) -> Bool {
        guard let scroll = text.enclosingScrollView, let layout = text.textLayoutManager,
              let caret = layout.textContentManager?.location(layout.documentRange.location, offsetBy: offset) else { return false }
        var line = CGRect.null
        layout.enumerateTextSegments(in: NSTextRange(location: caret), type: .standard, options: []) { _, frame, _, _ in
            line = frame
            return false
        }
        guard !line.isNull else { return false }
        let origin = text.textContainerOrigin
        let shown = scroll.contentView.convert(line.offsetBy(dx: origin.x, dy: origin.y), from: text), viewport = scroll.contentView.bounds
        return shown.minY >= viewport.minY - 0.5 && shown.maxY <= viewport.maxY + 0.5
    }

    /// What the caret and its notifications did, printed when a check fails
    /// on a macOS release other than the one it was written on.
    @MainActor private final class CaretTrace {
        private(set) var lines: [String] = []
        func selectionChanged(in text: NSTextView) {
            let responder = text.window?.firstResponder.map { $0 === text ? "source" : "\(type(of: $0))" } ?? "none"
            lines.append("selection \(text.selectedRange()) event=\(NSApp.currentEvent.map { "\($0.type.rawValue)" } ?? "none") responder=\(responder) key=\(text.window?.isKeyWindow == true) active=\(NSApp.isActive)")
        }
        func landed(_ key: String, in text: NSTextView, top: CGFloat, visible: Bool) {
            let name = ["\u{F700}": "up", "\u{F701}": "down", "\r": "return"][key] ?? key
            lines.append("after \(name): selection \(text.selectedRange()) top=\(top) visible=\(visible)")
        }
    }

    /// The engine resizes its document view while re-stacking its text view,
    /// and a classic scroll bar appearing for the first overflowing paste used
    /// to leave the document shorter and narrower than the text.
    static func runLargePaste(in owner: ConversationWindow) async -> [(String, Bool)] {
        guard let session = owner.session, let channel = owner.channel else { return [("Markdown paste fixture has a conversation", false)] }
        var results: [(String, Bool)] = []
        do {
            let original = try await session.store.draft(channelID: channel.id)
            try await Task.sleep(for: .milliseconds(150))
            owner.inlineComposer.switchMode(.markdown)
            try await Task.sleep(for: .milliseconds(50))
            guard owner.inlineComposer.mode == .markdown, let source = owner.inlineComposer.textView, let scroll = source.enclosingScrollView, let document = scroll.documentView else { return [("Markdown paste fixture mounts the source editor", false)] }
            let style = scroll.scrollerStyle
            defer { scroll.scrollerStyle = style }
            // Classic scroll bars take width from the viewport when they appear.
            scroll.scrollerStyle = .legacy
            source.insertText("", replacementRange: NSRange(location: 0, length: source.string.utf16.count))
            try await Task.sleep(for: .milliseconds(50))
            owner.window?.contentView?.layoutSubtreeIfNeeded()
            source.insertText(String(repeating: "pasted line\n", count: 60), replacementRange: NSRange(location: 0, length: 0))
            try await Task.sleep(for: .milliseconds(200))
            owner.window?.contentView?.layoutSubtreeIfNeeded()
            results.append(("a large first Markdown paste leaves the document as tall and wide as its text",
                            abs(document.frame.height - source.frame.maxY) < 0.5 && abs(source.frame.width - scroll.contentView.bounds.width) < 0.5))
            results.append(("a large first Markdown paste scrolls to its end", caretLineIsVisible(in: source) && scroll.contentView.bounds.minY > 0))
            await owner.saveTask?.value
            try await session.save(original ?? Draft(channelID: channel.id))
            owner.restoreDraft()
        } catch { results.append(("Markdown paste fixture: \(error.localizedDescription)", false)) }
        return results
    }

    static func run(in owner: ConversationWindow) async -> [(String, Bool)] {
        guard let window = owner.window, let session = owner.session, let channel = owner.channel else { return [("Markdown caret fixture has a conversation", false)] }
        var results: [(String, Bool)] = []
        do {
            let original = try await session.store.draft(channelID: channel.id)
            // A previous fixture's draft restore loads asynchronously and
            // would switch the composer back to Visual mode.
            try await Task.sleep(for: .milliseconds(150))
            owner.inlineComposer.switchMode(.markdown)
            try await Task.sleep(for: .milliseconds(50))
            guard owner.inlineComposer.mode == .markdown, let source = owner.inlineComposer.textView, let viewport = source.enclosingScrollView?.contentView else { return [("Markdown caret fixture mounts the source editor", false)] }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            owner.focusComposer()
            for _ in 0..<100 where !window.isKeyWindow { try await Task.sleep(for: .milliseconds(10)) }
            source.insertText("", replacementRange: NSRange(location: 0, length: source.string.utf16.count))
            let trace = CaretTrace()
            let watcher = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: source, queue: nil) { _ in
                MainActor.assumeIsolated { trace.selectionChanged(in: source) }
            }
            defer { NotificationCenter.default.removeObserver(watcher) }
            /// Posts a key, then waits for it to land and for the caret's line
            /// to come into view, so a slow runner cannot fail the check.
            func press(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [], showing shown: (() -> Int)? = nil, until landed: () -> Bool) async throws -> Bool {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return false }
                NSApp.postEvent(event, atStart: false)
                var visible = false
                for _ in 0..<50 {
                    try await Task.sleep(for: .milliseconds(20))
                    visible = landed() && lineIsVisible(in: source, at: shown?() ?? source.selectedRange().location)
                    if visible { break }
                }
                trace.landed(characters, in: source, top: viewport.bounds.minY, visible: visible)
                return visible
            }

            var typed = true
            for line in 0..<14 {
                let length = source.string.utf16.count
                typed = try await press("x", code: 7) { source.string.utf16.count == length + 1 } && typed
                if line == 0 { results.append(("a Markdown draft that fits the composer is not scrolled", typed && viewport.bounds.minY == 0)) }
                typed = try await press("\r", code: 36, modifiers: .shift) { source.string.utf16.count == length + 2 } && typed
            }
            typed = typed && viewport.bounds.minY > 0
            results.append(("typing past the visible Markdown lines scrolls to the caret", typed))
            // Every line is "x\n", so line n starts at 2n; the last is empty.
            var moved = try await press("\u{F700}", code: 126, modifiers: [.command, .numericPad, .function]) { source.selectedRange().location == 0 }
            for line in 1...14 {
                moved = try await press("\u{F701}", code: 125, modifiers: [.numericPad, .function]) { source.selectedRange().location == 2 * line } && moved
            }
            moved = moved && viewport.bounds.minY > 0
            results.append(("moving the Markdown caret past the visible lines scrolls to it", moved))
            // Shift-arrows extend from the top; the end they move stays in view.
            var extended = try await press("\u{F700}", code: 126, modifiers: [.command, .numericPad, .function]) { source.selectedRange().location == 0 }
            for line in 1...14 {
                extended = try await press("\u{F701}", code: 125, modifiers: [.shift, .numericPad, .function], showing: { NSMaxRange(source.selectedRange()) }) {
                    source.selectedRange() == NSRange(location: 0, length: 2 * line)
                } && extended
            }
            extended = extended && viewport.bounds.minY > 0
            results.append(("extending a Markdown selection past the visible lines scrolls to its moving end", extended))
            // Select All jumps from a caret to the whole document; extending a
            // selection to it moves one end. Only an end that moved is revealed.
            let length = 28
            let ends = [(NSRange(location: 0, length: length), NSRange(location: length, length: 0)),
                        (NSRange(location: 0, length: length), NSRange(location: 0, length: 0)),
                        (NSRange(location: 0, length: length), NSRange(location: 10, length: 0)),
                        (NSRange(location: 0, length: length), NSRange(location: 0, length: 26)),
                        (NSRange(location: 0, length: length), NSRange(location: 2, length: 26)),
                        (NSRange(location: 4, length: 6), NSRange(location: 2, length: 4)),
                        (NSRange(location: 6, length: 0), NSRange(location: 2, length: 4))]
                .map { MarkdownCaretFollower.movedEnd(of: $0.0, from: $0.1, length: length) }
            results.append(("keyboard selection changes reveal the end that moved, and Select All none", ends == [nil, nil, nil, 28, 0, nil, 6]))
            if !typed || !moved || !extended { print("DIAGNOSTIC Markdown caret: \(trace.lines.joined(separator: " | "))") }

            await owner.saveTask?.value
            try await session.save(original ?? Draft(channelID: channel.id))
            owner.restoreDraft()
        } catch { results.append(("Markdown caret fixture: \(error.localizedDescription)", false)) }
        return results
    }
}
