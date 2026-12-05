import AppKit

/// How wide the thread pane beside a conversation is: where it opens, how
/// a divider drag changes it, and what gives way in a narrow window.
///
/// The window's split view holds the sidebar at AppKit's sidebar priority
/// (260) and the conversation at 250. The pane holds its width at
/// `holdingPriority`, between the two, so a narrowing window first takes
/// width from the conversation, down to its minimum, then from the pane,
/// and only then from the sidebar.
///
/// The pane's wanted width is a constraint at `priority`. That is above
/// its own holding priority, so the pane opens at that width and grows back
/// to it when the window has room again. It is below the sidebar's, so a
/// thread never narrows the sidebar, and well below the 490 at which
/// AppKit drags a divider (`dragThatCannotResizeWindow`), so the reader can
/// resize the pane. During a drag the wanted width follows the pane, and
/// afterwards it is the width the next thread opens at.
enum ThreadPaneWidth {
    /// The narrowest and widest the reader can make the pane.
    static let range: ClosedRange<CGFloat> = 280...640
    /// Where the pane opens until the reader resizes one.
    static let standard: CGFloat = 400
    static let holdingPriority = NSLayoutConstraint.Priority(255)
    static let priority = NSLayoutConstraint.Priority(258)
    /// Holds the sidebar while the pane's divider is dragged: above the
    /// drag, below the window's own size (500), so it never resizes a window.
    static let sidebarDuringDragPriority = NSLayoutConstraint.Priority(495)
    private static let key = "threadPaneWidth"

    /// The width the next thread opens at: the last one the reader gave a
    /// thread pane, in any window.
    static var preferred: CGFloat {
        get {
            let stored = UserDefaults.standard.double(forKey: key)
            return stored > 0 ? clamped(stored) : standard
        }
        set { UserDefaults.standard.set(Double(clamped(newValue).rounded()), forKey: key) }
    }

    private static func clamped(_ width: CGFloat) -> CGFloat { min(range.upperBound, max(range.lowerBound, width)) }
}
