import AppKit

@MainActor
final class RadialOverlayController {

    enum State {
        case idle
        case visible
        case dismissing
    }

    private(set) var state: State = .idle
    private let panel = RadialOverlayPanel()
    private let actionDispatcher: SystemActionDispatcher
    private var currentLabels: RadialLabels = .default

    init(actionDispatcher: SystemActionDispatcher) {
        self.actionDispatcher = actionDispatcher
    }

    func show(at screenPoint: NSPoint, labels: RadialLabels, size: CGFloat) {
        guard state == .idle else { return }
        currentLabels = labels
        panel.applySize(size)
        panel.overlayView.labels = labels
        panel.overlayView.highlightedDirection = nil

        let panelSize = panel.frame.size
        let origin = NSPoint(
            x: screenPoint.x - panelSize.width / 2,
            y: screenPoint.y - panelSize.height / 2
        )
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()

        state = .visible
        animateShow()

        AppLogger.shared.log(
            "overlay",
            "radial overlay shown",
            metadata: [
                "x": String(Int(screenPoint.x)),
                "y": String(Int(screenPoint.y)),
                "size": String(format: "%.0f", size)
            ]
        )
    }

    func selectDirection(_ button: RemoteButton) {
        guard state == .visible else { return }
        guard let entry = currentLabels.entry(for: button) else { return }

        state = .dismissing
        panel.overlayView.highlightedDirection = button

        let pressReturn = currentLabels.pressReturnAfterPaste
        AppLogger.shared.log(
            "overlay",
            "radial overlay selection",
            metadata: [
                "direction": button.rawValue,
                "shortLabel": entry.shortLabel,
                "contentChars": String(entry.content.count),
                "pressReturnAfterPaste": String(pressReturn)
            ]
        )

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            if !entry.content.isEmpty {
                self.actionDispatcher.pasteText(entry.content, thenPressReturn: pressReturn)
            }
            self.animateDismiss()
        }
    }

    func dismiss() {
        guard state == .visible else { return }
        state = .dismissing

        AppLogger.shared.log("overlay", "radial overlay dismissed without selection")
        animateDismissCancel()
    }

    // MARK: - Animations

    private func animateShow() {
        guard let layer = panel.contentView?.layer else { return }
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)

        layer.transform = CATransform3DMakeScale(0.3, 0.3, 1)
        layer.opacity = 0

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        layer.transform = CATransform3DIdentity
        layer.opacity = 1
        CATransaction.commit()
    }

    private func animateDismiss() {
        guard let layer = panel.contentView?.layer else {
            finishDismiss()
            return
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
        CATransaction.setCompletionBlock { [weak self] in
            self?.finishDismiss()
        }
        layer.transform = CATransform3DMakeScale(0.6, 0.6, 1)
        layer.opacity = 0
        CATransaction.commit()
    }

    private func animateDismissCancel() {
        guard let layer = panel.contentView?.layer else {
            finishDismiss()
            return
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
        CATransaction.setCompletionBlock { [weak self] in
            self?.finishDismiss()
        }
        layer.transform = CATransform3DMakeScale(0.85, 0.85, 1)
        layer.opacity = 0
        CATransaction.commit()
    }

    private func finishDismiss() {
        panel.orderOut(nil)
        panel.overlayView.highlightedDirection = nil

        if let layer = panel.contentView?.layer {
            layer.transform = CATransform3DIdentity
            layer.opacity = 1
        }

        state = .idle
        AppLogger.shared.log("overlay", "radial overlay hidden")
    }
}
