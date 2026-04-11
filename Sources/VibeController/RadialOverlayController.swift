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

    /// Invoked when the user clicks the inner (centre) circle of the overlay
    /// with the mouse. Wired by `RemoteAppDelegate` to the coordinator so the
    /// click behaves exactly like a physical Siri Remote Select press while
    /// the overlay is visible (left click + dismiss).
    var onCenterClicked: (() -> Void)?

    init(actionDispatcher: SystemActionDispatcher) {
        self.actionDispatcher = actionDispatcher
        // Enable cursor hover + click on the real overlay. The playground
        // preview leaves this off because it drives the highlight via its
        // own click handlers.
        panel.overlayView.tracksHoverHighlight = true
        panel.overlayView.onSectorClick = { [weak self] button in
            self?.selectDirection(button)
        }
        panel.overlayView.onCloseClick = { [weak self] in
            self?.dismiss()
        }
        panel.overlayView.onCenterClick = { [weak self] in
            self?.onCenterClicked?()
        }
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
        animateSelectionBump()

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

    // Spring tuning. These map to the same conceptual knobs as
    // CocoaSprings' SpringConfiguration (angularFrequency + dampingRatio)
    // but expressed as CASpringAnimation's mass/stiffness/damping.
    private enum Spring {
        // Show: lively, pronounced overshoot — the overlay "pops" in.
        static let showMass: CGFloat = 1.0
        static let showStiffness: CGFloat = 340
        static let showDamping: CGFloat = 18
        static let showInitialVelocity: CGFloat = 6

        // Selection bump: brief expand-then-settle to acknowledge the pick.
        static let bumpMass: CGFloat = 1.0
        static let bumpStiffness: CGFloat = 500
        static let bumpDamping: CGFloat = 22

        // Dismiss: very snappy, no overshoot. Tuned faster than show so the
        // overlay gets out of the way quickly after a selection.
        static let dismissMass: CGFloat = 1.0
        static let dismissStiffness: CGFloat = 520
        static let dismissDamping: CGFloat = 30
    }

    private func animateShow() {
        guard let layer = panel.contentView?.layer else { return }
        configureLayerForAnimation(layer)

        // Start collapsed + transparent and spring up to full scale.
        layer.transform = CATransform3DMakeScale(0.35, 0.35, 1)
        layer.opacity = 0

        let scale = CASpringAnimation(keyPath: "transform.scale.xy")
        scale.fromValue = 0.35
        scale.toValue = 1.0
        scale.mass = Spring.showMass
        scale.stiffness = Spring.showStiffness
        scale.damping = Spring.showDamping
        scale.initialVelocity = Spring.showInitialVelocity
        scale.duration = scale.settlingDuration
        scale.fillMode = .forwards
        scale.isRemovedOnCompletion = false

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0
        opacity.toValue = 1
        opacity.duration = 0.15
        opacity.timingFunction = CAMediaTimingFunction(name: .easeOut)
        opacity.fillMode = .forwards
        opacity.isRemovedOnCompletion = false

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.opacity = 1
        layer.add(scale, forKey: "springShow")
        layer.add(opacity, forKey: "fadeIn")
        CATransaction.commit()
    }

    private func animateSelectionBump() {
        guard let layer = panel.contentView?.layer else { return }
        // A quick spring up past 1.0 and back — acknowledges the selection
        // before we animate the dismiss shrink.
        let bump = CASpringAnimation(keyPath: "transform.scale.xy")
        bump.fromValue = 1.0
        bump.toValue = 1.08
        bump.mass = Spring.bumpMass
        bump.stiffness = Spring.bumpStiffness
        bump.damping = Spring.bumpDamping
        bump.duration = 0.12
        bump.autoreverses = true
        bump.isRemovedOnCompletion = true
        layer.add(bump, forKey: "springBump")
    }

    private func animateDismiss() {
        guard let layer = panel.contentView?.layer else {
            finishDismiss()
            return
        }

        let scale = CASpringAnimation(keyPath: "transform.scale.xy")
        scale.fromValue = 1.0
        scale.toValue = 0.55
        scale.mass = Spring.dismissMass
        scale.stiffness = Spring.dismissStiffness
        scale.damping = Spring.dismissDamping
        scale.duration = 0.12
        scale.fillMode = .forwards
        scale.isRemovedOnCompletion = false

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 1
        opacity.toValue = 0
        opacity.duration = 0.10
        opacity.timingFunction = CAMediaTimingFunction(name: .easeIn)
        opacity.fillMode = .forwards
        opacity.isRemovedOnCompletion = false

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            self?.finishDismiss()
        }
        layer.transform = CATransform3DMakeScale(0.55, 0.55, 1)
        layer.opacity = 0
        layer.add(scale, forKey: "springDismiss")
        layer.add(opacity, forKey: "fadeOut")
        CATransaction.commit()
    }

    private func animateDismissCancel() {
        guard let layer = panel.contentView?.layer else {
            finishDismiss()
            return
        }

        let scale = CASpringAnimation(keyPath: "transform.scale.xy")
        scale.fromValue = 1.0
        scale.toValue = 0.82
        scale.mass = Spring.dismissMass
        scale.stiffness = Spring.dismissStiffness
        scale.damping = Spring.dismissDamping
        scale.duration = 0.10
        scale.fillMode = .forwards
        scale.isRemovedOnCompletion = false

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 1
        opacity.toValue = 0
        opacity.duration = 0.08
        opacity.timingFunction = CAMediaTimingFunction(name: .easeIn)
        opacity.fillMode = .forwards
        opacity.isRemovedOnCompletion = false

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            self?.finishDismiss()
        }
        layer.transform = CATransform3DMakeScale(0.82, 0.82, 1)
        layer.opacity = 0
        layer.add(scale, forKey: "springDismissCancel")
        layer.add(opacity, forKey: "fadeOutCancel")
        CATransaction.commit()
    }

    private func configureLayerForAnimation(_ layer: CALayer) {
        // Anchor the transform around the centre of the bounds so scale
        // animations pivot in place instead of drifting toward the origin.
        let bounds = layer.bounds
        guard bounds.width > 0, bounds.height > 0 else {
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            return
        }
        if layer.anchorPoint != CGPoint(x: 0.5, y: 0.5) {
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    private func finishDismiss() {
        panel.orderOut(nil)
        panel.overlayView.highlightedDirection = nil

        if let layer = panel.contentView?.layer {
            layer.removeAllAnimations()
            layer.transform = CATransform3DIdentity
            layer.opacity = 1
        }

        state = .idle
        AppLogger.shared.log("overlay", "radial overlay hidden")
    }
}
