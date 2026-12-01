import AppKit
import SwiftUI
import MarkdownEngine

@MainActor final class MarkdownEditorState: ObservableObject {
    @Published var text = ""
    @Published var isEditable = true
    @Published var placeholder = ""
    @Published var documentID = UUID().uuidString
    weak var owner: (any MarkdownClipboardOwner)?
}

struct MarkdownEditorSurface: View {
    @ObservedObject var state: MarkdownEditorState
    var body: some View {
        var configuration = MarkdownEditorConfiguration.default
        // Source is literal, including the HTML islands which preserve Raven
        // mentions, emoji and formatting not expressible in CommonMark.
        configuration.rawSourceMode = true
        // No space below the last line: a zero percent still keeps the minimum
        // slack, which made a draft scroll before it filled its editor.
        configuration.overscroll.percent = 0
        configuration.overscroll.minPoints = 0
        configuration.textInsets = TextInsets(horizontal: 10, vertical: 10)
        configuration.spellChecking.automaticQuoteSubstitution = false
        configuration.spellChecking.automaticSpellingCorrection = false
        return NativeTextViewWrapper(text: $state.text, configuration: configuration,
                                     fontName: "Menlo", fontSize: 13, documentId: state.documentID, isEditable: state.isEditable,
                                     onBuildContextMenu: { menu, _ in ComposerClipboard.sourceMenu(menu, owner: state.owner) },
                                     placeholder: NSAttributedString(string: state.placeholder, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.placeholderTextColor]))
    }
}

/// Keeps a source surface's caret, or the end of a selection being extended,
/// on screen, as a native text view does.
/// The engine nests its text view inside a container document view, and
/// TextKit 2's `scrollRangeToVisible` does nothing for a text view that is
/// not its scroll view's document view, so neither typing nor moving the
/// caret past the last visible line scrolled.
@MainActor final class MarkdownCaretFollower {
    private weak var host: NSView?
    private var observers: [NSObjectProtocol] = []
    private var isRevealPending = false
    /// Where the next reveal looks; the latest change wins.
    private var pendingTarget: Target?
    /// The selection before the latest change, to tell which end moved.
    private var lastSelection: NSRange?
    private enum Change { case text, selection }
    private enum Target {
        /// The caret when the reveal runs: an edit can notify before the
        /// selection follows it.
        case caret
        case offset(Int)
    }

    init(host: NSView) {
        self.host = host
        for (name, change) in [(NSText.didChangeNotification, Change.text), (NSTextView.didChangeSelectionNotification, .selection)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let text = note.object as? NSTextView
                MainActor.assumeIsolated { self?.follow(text, after: change) }
            })
        }
    }

    func invalidate() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }

    private func follow(_ text: NSTextView?, after change: Change) {
        guard let text, let host, text.isDescendant(of: host) else { return }
        switch change {
        case .text:
            pendingTarget = .caret
        case .selection:
            let selection = text.selectedRange(), previous = lastSelection
            lastSelection = selection
            // AppKit reveals edits and selection changes from the keyboard. A
            // mouse selection is already where the reader looks, and revealing
            // it would fight drag autoscrolling.
            guard NSApp.currentEvent?.type == .keyDown, text.window?.firstResponder === text,
                  let end = Self.movedEnd(of: selection, from: previous, length: text.textStorage?.length ?? 0) else { return }
            pendingTarget = .offset(end)
        }
        guard !isRevealPending else { return }
        isRevealPending = true
        // The engine resizes its document for an edit in its own change
        // handler, which can run after this one.
        DispatchQueue.main.async { [weak self, weak text] in
            guard let self else { return }
            self.isRevealPending = false
            guard let text, let target = self.pendingTarget else { return }
            self.pendingTarget = nil
            switch target {
            case .caret: Self.reveal(text, at: text.selectedRange().location)
            case .offset(let offset): Self.reveal(text, at: offset)
            }
        }
    }

    /// The end of a keyboard selection change to keep in view: the caret, or
    /// the end that Shift-arrows extended or shrank. Select All, which jumps
    /// from a caret to the whole document, or a change that moved both ends,
    /// reveals nothing, as in AppKit.
    static func movedEnd(of selection: NSRange, from previous: NSRange?, length: Int) -> Int? {
        if selection.length == 0 { return selection.location }
        guard let previous, !(previous.length == 0 && selection == NSRange(location: 0, length: length)) else { return nil }
        if selection.location == previous.location, NSMaxRange(selection) != NSMaxRange(previous) { return NSMaxRange(selection) }
        if NSMaxRange(selection) == NSMaxRange(previous), selection.location != previous.location { return selection.location }
        return nil
    }

    /// Scrolls the line at `offset` into view with the editor's vertical
    /// padding, so text typed at the end does not sit against the bottom edge.
    private static func reveal(_ text: NSTextView, at offset: Int) {
        guard !text.isHiddenOrHasHiddenAncestor, let window = text.window,
              let layout = text.textLayoutManager, let content = layout.textContentManager else { return }
        // A host that grows with its text, like the inline composer, resizes
        // the viewport for the same edit.
        window.layoutIfNeeded()
        if resyncDocument(of: text) {
            // The corrected width re-wraps the text when the engine measures
            // it on its next turn, which can move this line; follow it there.
            RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak text] in
                MainActor.assumeIsolated { if let text { reveal(text, at: offset) } }
            }
        }
        let start = layout.documentRange.location
        guard let caret = content.location(start, offsetBy: offset) else { return }
        // A line's position is the height of everything above it, which
        // TextKit only estimates until that text is laid out.
        let end = content.location(start, offsetBy: offset + 1) ?? caret
        if let settled = NSTextRange(location: start, end: end) { layout.ensureLayout(for: settled) }
        var line: CGRect?
        layout.enumerateTextSegments(in: NSTextRange(location: caret), type: .standard, options: []) { _, frame, _, _ in
            line = frame
            return false
        }
        guard let line else { return }
        let padding = text.textContainerInset.height, origin = text.textContainerOrigin
        // Vertical only: the source wraps to the editor's width.
        text.scrollToVisible(NSRect(x: text.visibleRect.minX, y: origin.y + line.minY - padding, width: 0, height: line.height + padding * 2))
    }

    /// The engine's document view stacks the text view and sizes itself to
    /// it, but ignores a resize that arrives while it is doing so. A classic
    /// scroll bar that appears for the first overflowing paste does exactly
    /// that, leaving the document shorter than the text, so its end cannot
    /// scroll into view, and the text wider than the viewport, under the
    /// scroll bar. Setting the document's own size again re-stacks both.
    /// Returns whether the text's width changed.
    private static func resyncDocument(of text: NSTextView) -> Bool {
        guard let document = text.superview, document === text.enclosingScrollView?.documentView else { return false }
        let tooShort = document.frame.height + 0.5 < text.frame.maxY
        let mismatchedWidth = abs(text.frame.width - document.bounds.width) > 0.5
        guard tooShort || mismatchedWidth else { return false }
        document.setFrameSize(document.frame.size)
        return mismatchedWidth
    }
}
