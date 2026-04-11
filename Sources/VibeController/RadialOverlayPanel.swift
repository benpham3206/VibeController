import AppKit

final class RadialOverlayPanel: NSPanel {

    let overlayView: RadialOverlayView

    init() {
        let initialSize = AppConfiguration.defaultRadialOverlaySize
        let panelSide = initialSize * 2 + 20
        let initialFrame = NSRect(x: 0, y: 0, width: panelSide, height: panelSide)
        self.overlayView = RadialOverlayView(frame: initialFrame)
        super.init(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false

        overlayView.overlaySize = initialSize
        contentView = overlayView
    }

    /// Resize the panel and its overlay view to match a new outer radius.
    /// The 20-point padding matches RadialOverlayView.intrinsicContentSize.
    func applySize(_ size: CGFloat) {
        let side = size * 2 + 20
        var frame = self.frame
        let center = NSPoint(x: frame.midX, y: frame.midY)
        frame.size = NSSize(width: side, height: side)
        frame.origin = NSPoint(x: center.x - side / 2, y: center.y - side / 2)
        setFrame(frame, display: false)
        overlayView.frame = NSRect(x: 0, y: 0, width: side, height: side)
        overlayView.overlaySize = size
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
