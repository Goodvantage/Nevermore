import AppKit
import NevermoreCore
import RavenProtocol

/// Hidden-window checks of the thread pane's width (`ThreadPaneWidth`): it
/// opens at 400 points, a drag on its divider resizes it through AppKit's
/// own divider tracking, the next thread opens at the dragged width, and
/// neither a drag nor a narrow window takes width from the sidebar. A
/// disposable demo store; nothing reaches a server. The width the reader
/// last gave a pane is put back afterwards.
@MainActor enum ThreadPaneWidthSelfChecks {
    private static let widthKey = "threadPaneWidth"

    static func run(app: AppDelegate) async throws -> [(String, Bool)] {
        let readerWidth = UserDefaults.standard.object(forKey: widthKey)
        UserDefaults.standard.removeObject(forKey: widthKey)
        defer {
            if let readerWidth { UserDefaults.standard.set(readerWidth, forKey: widthKey) } else { UserDefaults.standard.removeObject(forKey: widthKey) }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NevermoreThreadPaneWidthCheck-\(UUID())")
        // Cleanup is registered before any setup that can throw.
        defer { try? FileManager.default.removeItem(at: directory) }
        let account = Account(origin: URL(string: "https://demo.invalid")!, user: "thread-width-fixture@example.invalid", siteName: "Fixture", clientID: "demo")
        let session = try AccountSession(account: account, directory: directory, demo: true)
        defer { session.stop() }
        let channel = RavenChannel(raw: .object(["name": .string("thread-width"), "channel_name": .string("Thread width")]))
        session.channels = [channel]
        func root(_ id: String, second: Int) -> RavenMessage {
            RavenMessage(raw: .object(["name": .string(id), "channel_id": .string(channel.id), "owner": .string("other-fixture@example.invalid"), "creation": .string(String(format: "2026-11-08 09:00:%02d.000000", second)), "text": .string("<p>A thread starts here.</p>"), "message_type": .string("Text"), "is_thread": .bool(true)]))
        }
        let firstRoot = root("width-root-1", second: 1), secondRoot = root("width-root-2", second: 2)
        try await session.store.cacheMessages([firstRoot, secondRoot])

        let controller = ConversationWindow(app: app, session: session)
        defer { controller.closeThreadInspector(); controller.close() }
        guard let window = controller.window else { return [("the thread width fixture has a window", false)] }
        func layOut() { window.contentView?.layoutSubtreeIfNeeded() }
        func resize(_ width: CGFloat) { window.setFrame(NSRect(x: 0, y: 0, width: width, height: 760), display: false); layOut() }
        resize(1200)
        controller.select(channel)
        await controller.loadTask?.value; await controller.renderTask?.value
        layOut()

        let split = controller.splitController.splitView
        let items = controller.splitController.splitViewItems
        guard items.count == 2 else { return [("the thread width fixture starts with a sidebar and a conversation", false)] }
        func sidebarWidth() -> CGFloat { split.arrangedSubviews.first?.frame.width ?? 0 }
        func conversationWidth() -> CGFloat { split.arrangedSubviews.count > 1 ? split.arrangedSubviews[1].frame.width : 0 }
        // The split view's column; the pane's view fills it once laid out.
        func paneWidth() -> CGFloat { split.arrangedSubviews.count > 2 ? split.arrangedSubviews[2].frame.width : 0 }
        func near(_ value: CGFloat, _ expected: CGFloat) -> Bool { abs(value - expected) <= 1.5 }
        func measure(_ step: String) { print("MEASURE thread pane width, \(step): sidebar \(sidebarWidth()), conversation \(conversationWidth()), pane \(paneWidth()), next thread \(ThreadPaneWidth.preferred)") }
        let sidebar = sidebarWidth()
        let conversationMinimum = items[1].minimumThickness
        var checks: [(String, Bool)] = []

        checks.append(("the thread pane gives way before the sidebar, after the conversation, and to a divider drag",
                       items[1].holdingPriority < ThreadPaneWidth.holdingPriority && ThreadPaneWidth.holdingPriority < ThreadPaneWidth.priority
                        && ThreadPaneWidth.priority < items[0].holdingPriority && ThreadPaneWidth.priority < .dragThatCannotResizeWindow))

        controller.showThreadInspector(root: firstRoot)
        layOut()
        print("MEASURE thread pane: \(paneWidth()) pt beside a \(conversationWidth()) pt conversation and a \(sidebar) pt sidebar; arranged \(split.arrangedSubviews.map(\.frame.width))")
        checks.append(("a thread opens 400 points wide when the window has room", controller.threadInspector != nil && near(paneWidth(), 400) && near(sidebarWidth(), sidebar)))
        checks.append(("the thread pane's view fills its column", near(controller.threadInspector?.view.frame.width ?? 0, paneWidth())))

        // A window that is not key takes a press only to become key.
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        func leftEdge(ofColumn index: Int) -> CGFloat? {
            guard split.arrangedSubviews.indices.contains(index) else { return nil }
            let column = split.arrangedSubviews[index]
            return column.convert(column.bounds, to: nil).minX
        }
        if let pane = controller.threadInspector {
            checks.append(("the pane's transcript leaves the cursor to views in front of it, such as the split view beside its divider",
                           leavesCursorToViewsInFront(pane.transcript, besideDividerAt: leftEdge(ofColumn: 2), in: controller)))
        }
        checks.append(("the conversation's transcript leaves the cursor to views in front of it, such as the split view beside the sidebar",
                       leavesCursorToViewsInFront(controller.transcript, besideDividerAt: leftEdge(ofColumn: 1), in: controller)))
        // AppKit's divider tracking may end a synthesized drag a few points
        // short of the mouse: 2 points on the macOS 26 CI runner. The pane
        // must keep whatever width the drag reached.
        func nearDrag(_ value: CGFloat, _ expected: CGFloat) -> Bool { abs(value - expected) <= 4 }
        let widened = await drag(controller, by: -80)
        let widenedWidth = paneWidth()
        measure("after a drag 80 points left")
        checks.append(("dragging the thread pane's divider widens the pane, and it keeps that width",
                       widened && nearDrag(widenedWidth, 480) && near(ThreadPaneWidth.preferred, widenedWidth)))
        let narrowed = await drag(controller, by: 120)
        let dragged = paneWidth()
        measure("after a drag 120 points right")
        checks.append(("dragging the divider back narrows the pane", narrowed && nearDrag(dragged, widenedWidth - 120)))

        controller.closeThreadInspector()
        controller.showThreadInspector(root: secondRoot)
        layOut()
        checks.append(("the next thread opens at the width the reader dragged the last one to", near(paneWidth(), dragged) && near(ThreadPaneWidth.preferred, dragged)))

        // AppKit would narrow the sidebar for good once the conversation is
        // at its minimum. The conversation's content may need more width
        // than its column's minimum.
        let narrowest = max(conversationMinimum, controller.contentController.view.fittingSize.width)
        let pushed = await drag(controller, by: -400)
        measure("after a drag 400 points left")
        checks.append(("a drag widens the pane only into the conversation's spare width, never the sidebar's",
                       pushed && near(sidebarWidth(), sidebar) && near(conversationWidth(), narrowest) && near(paneWidth(), 1200 - sidebar - narrowest)))
        let chosen = paneWidth()
        // The sidebar's own divider still moves once the pane's drag is over.
        let sidebarNarrowed = await drag(controller, by: -40, divider: .sidebar)
        checks.append(("the sidebar can be resized again after the pane's drag", sidebarNarrowed && sidebarWidth() < sidebar - 1 && near(paneWidth(), chosen)))
        split.setPosition(sidebar, ofDividerAt: 0); layOut()

        resize(1050)
        measure("in a 1050-point window")
        checks.append(("a narrower window takes width from the conversation, then the pane, and leaves the sidebar",
                       near(sidebarWidth(), sidebar) && near(conversationWidth(), narrowest) && near(paneWidth(), 1050 - sidebar - narrowest) && near(ThreadPaneWidth.preferred, chosen)))
        resize(1300)
        measure("in a 1300-point window")
        checks.append(("the pane grows back to its width when the window widens again", near(paneWidth(), chosen) && near(sidebarWidth(), sidebar)))
        resize(ThreadInspector.minimumWindowWidth - 10)
        resize(1300)
        checks.append(("a pane a narrow window hid comes back at its width", controller.threadInspector != nil && near(paneWidth(), chosen)))

        controller.toggleSidebar(nil); layOut()
        controller.toggleSidebar(nil); layOut()
        checks.append(("hiding and showing the sidebar keeps its width and the pane's", near(sidebarWidth(), sidebar) && near(paneWidth(), chosen) && near(ThreadPaneWidth.preferred, chosen)))

        return checks
    }

    /// Tracking areas ignore what lies in front of their view: at the edge
    /// of the column beside a divider, where the split view still takes the
    /// press, the pointer is inside the transcript's tracking areas too. The
    /// transcript must leave the cursor to the view in front and decide it
    /// only over its own text. A view laid over the transcript stands in for
    /// the divider's reach, which differs between AppKit versions (2.5
    /// points into the column on macOS 27); where the split view does take
    /// presses inside the column, that spot is checked too. A synthesized
    /// move over the text does not make NSTextView set its I-beam in this
    /// hidden window, so that side is checked through `cursorOwner`.
    private static func leavesCursorToViewsInFront(_ transcript: TranscriptView, besideDividerAt edge: CGFloat?, in controller: ConversationWindow) -> Bool {
        guard let edge, let window = controller.window, let frameView = window.contentView?.superview, let scroll = transcript.enclosingScrollView else { return false }
        let split = controller.splitController.splitView
        let y = transcript.convert(transcript.visibleRect, to: nil).midY
        let cover = NSView(frame: scroll.convert(NSRect(x: edge + 20, y: y - 10, width: 20, height: 20), from: nil))
        scroll.addSubview(cover)
        defer { cover.removeFromSuperview(); NSCursor.arrow.set() }
        // How far into the column AppKit's divider reaches.
        let reach = (0...8).map { CGFloat($0) + 0.5 }.last { frameView.hitTest(NSPoint(x: edge + $0, y: y)) === split }
        print("MEASURE divider beside the transcript at x \(edge): the split view takes presses \(reach.map { "\($0) points into the column" } ?? "nowhere in the column")")
        let spots = [NSPoint(x: edge + 30, y: y)] + (reach.map { [NSPoint(x: edge + $0, y: y)] } ?? [])
        var owners: [TranscriptView.CursorOwner] = [], kept = true
        for spot in spots {
            owners.append(transcript.cursorOwner(atWindowPoint: spot))
            let time = ProcessInfo.processInfo.systemUptime
            func crossing(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.enterExitEvent(with: type, location: spot, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)
            }
            guard let entered = crossing(.mouseEntered), let update = crossing(.cursorUpdate),
                  let moved = NSEvent.mouseEvent(with: .mouseMoved, location: spot, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return false }
            // What the split view's cursor rectangle sets on the way in,
            // which each event must leave in place.
            NSCursor.resizeLeftRight.set()
            transcript.mouseEntered(with: entered); kept = kept && NSCursor.current === NSCursor.resizeLeftRight
            transcript.cursorUpdate(with: update); kept = kept && NSCursor.current === NSCursor.resizeLeftRight
            transcript.mouseMoved(with: moved); kept = kept && NSCursor.current === NSCursor.resizeLeftRight
        }
        let overText = transcript.cursorOwner(atWindowPoint: NSPoint(x: edge + 60, y: y))
        let passed = owners.allSatisfy { $0 == .viewInFront } && overText == .text && kept
        if !passed { print("DIAGNOSTIC transcript cursor beside a divider: owners \(owners) in front, \(overText) over the text, kept the resize cursor \(kept)") }
        return passed
    }

    /// Drags the thread pane's divider `dx` points with the events a mouse
    /// sends, through the window's `sendEvent` as a real press is, so the
    /// window's drag handling and AppKit's own divider tracking run. A press is
    /// not always tracked: the first may only make the window key. Events
    /// the press leaves in the queue reach the window through the run loop,
    /// as a mouse's would, so AppKit always sees the button go up. Repeated,
    /// more than a double-click interval apart, until the pane changes.
    private enum Divider { case pane, sidebar }

    private static func drag(_ controller: ConversationWindow, by dx: CGFloat, divider: Divider = .pane) async -> Bool {
        guard let window = controller.window else { return false }
        let split = controller.splitController.splitView
        for _ in 0..<3 {
            guard let item = controller.inspectorSplitItem, let index = controller.splitController.splitViewItems.firstIndex(of: item),
                  split.arrangedSubviews.indices.contains(index) else { return false }
            let measured = divider == .pane ? split.arrangedSubviews[index] : split.arrangedSubviews[0]
            let before = measured.frame.width
            let x = divider == .pane ? measured.frame.minX - split.dividerThickness / 2 : measured.frame.maxX + split.dividerThickness / 2
            let start = split.convert(NSPoint(x: x, y: split.bounds.midY), to: nil)
            let pressed = ProcessInfo.processInfo.systemUptime
            func event(_ type: NSEvent.EventType, _ x: CGFloat, step: Int) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: start.y), modifierFlags: [], timestamp: pressed + Double(step) * 0.02, windowNumber: window.windowNumber, context: nil, eventNumber: step, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            }
            let press = event(.leftMouseDown, start.x, step: 0)
            event(.leftMouseDragged, start.x + dx / 2, step: 1).map { NSApp.postEvent($0, atStart: false) }
            event(.leftMouseDragged, start.x + dx, step: 2).map { NSApp.postEvent($0, atStart: false) }
            event(.leftMouseUp, start.x + dx, step: 3).map { NSApp.postEvent($0, atStart: false) }
            press.map(window.sendEvent)
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.1))
            window.contentView?.layoutSubtreeIfNeeded()
            if abs(measured.frame.width - before) > 0.5 { return true }
        }
        return false
    }
}
