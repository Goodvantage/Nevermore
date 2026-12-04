import AppKit

/// The soft edge under the toolbar that macOS 26's scroll pocket gives a
/// scroll view: messages blur and fade as they pass beneath the title and
/// the toolbar's glass. AppKit installs a pocket on the transcript, but its
/// effect stays off once the bottom inset reserves the floating composer's
/// height, so without this view message text showed crisp under the title.
/// Purely visual: it takes no clicks and is not in the accessibility tree.
@MainActor final class TranscriptTopEdge: NSView {
    /// How far below the toolbar's edge the fade runs.
    static let fade: CGFloat = 18
    private let blur = NSVisualEffectView()
    private var maskedHeight: CGFloat = -1

    init() {
        super.init(frame: .zero)
        blur.material = .titlebar
        blur.blendingMode = .withinWindow
        blur.state = .active
        addSubview(blur)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        blur.frame = bounds
        guard bounds.height > 0, bounds.height != maskedHeight else { return }
        maskedHeight = bounds.height
        // Opaque across the toolbar, fading out over the last `fade` points.
        let height = bounds.height, edge = min(Self.fade, height) / height
        let mask = NSImage(size: NSSize(width: 1, height: height), flipped: false) { rect in
            NSGradient(colors: [.clear, .black, .black], atLocations: [0, edge, 1], colorSpace: .sRGB)?.draw(in: rect, angle: 90)
            return true
        }
        mask.resizingMode = .stretch
        blur.maskImage = mask
    }
}
