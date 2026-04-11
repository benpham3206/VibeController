import AppKit

@MainActor
final class RadialOverlayView: NSView {

    var labels: RadialLabels = .default {
        didSet { needsDisplay = true }
    }

    var highlightedDirection: RemoteButton? {
        didSet { needsDisplay = true }
    }

    /// Set while the cursor is hovering over the overlay (tracksHoverHighlight
    /// must be on). Drives whether the close-X affordance is drawn.
    private var isCursorPresent: Bool = false {
        didSet {
            guard oldValue != isCursorPresent else { return }
            startCloseButtonFade(to: isCursorPresent ? 1.0 : 0.0)
        }
    }

    /// Alpha multiplier for the close button, animated between 0 and 1 when
    /// the cursor enters or exits the overlay. Drives a short fade-in/fade-out
    /// so the X doesn't pop in abruptly.
    private var closeButtonAlpha: CGFloat = 0 {
        didSet {
            if closeButtonAlpha <= 0.01 { closeButtonRect = .zero }
            needsDisplay = true
        }
    }

    private var closeFadeTimer: Timer?
    private let closeFadeDuration: TimeInterval = 0.18
    private var closeFadeStart: CGFloat = 0
    private var closeFadeTarget: CGFloat = 0
    private var closeFadeStartTime: CFTimeInterval = 0

    /// Fired when the user clicks inside one of the 4 ring sectors. Used by
    /// the settings playground so clicking a sector highlights it in-place.
    /// Clicks outside the ring (center circle, outside bounds) do not fire.
    var onSectorClick: ((RemoteButton) -> Void)?

    /// Fired when the user clicks inside the center (inner) circle of the
    /// overlay. On the real overlay this simulates a Siri Remote Select press
    /// (left-click + dismiss). Playground leaves this unwired.
    var onCenterClick: (() -> Void)?

    /// Fired when the user clicks the small close (X) affordance drawn on the
    /// currently highlighted sector. Used by the playground to clear the
    /// highlight with the mouse.
    var onCloseClick: (() -> Void)?

    /// When true, mouseMoved/mouseEntered events over a sector drive
    /// `highlightedDirection` so the cursor can hover-to-highlight on the real
    /// overlay. Playground preview leaves this off because it drives the
    /// highlight from explicit clicks instead.
    var tracksHoverHighlight: Bool = false {
        didSet { rebuildTrackingAreaIfNeeded() }
    }

    private var trackingArea: NSTrackingArea?

    /// Hit-test rect for the close button in view coordinates. Updated inside
    /// `draw(_:)` when a sector is highlighted; reset to `.zero` when the
    /// highlight clears.
    private var closeButtonRect: CGRect = .zero

    /// Outer radius in points. All other radii are computed proportionally so
    /// the overlay scales as a single unit.
    var overlaySize: CGFloat = AppConfiguration.defaultRadialOverlaySize {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    private var outerRadius: CGFloat { overlaySize }
    private var gapRadius: CGFloat { overlaySize * 0.42 }
    private var innerRadius: CGFloat { overlaySize * 0.38 }

    private struct Sector {
        let button: RemoteButton
        let startDeg: CGFloat
        let endDeg: CGFloat
    }

    private let sectors: [Sector] = [
        Sector(button: .ringUp,    startDeg: 45,  endDeg: 135),
        Sector(button: .ringLeft,  startDeg: 135, endDeg: 225),
        Sector(button: .ringDown,  startDeg: 225, endDeg: 315),
        Sector(button: .ringRight, startDeg: 315, endDeg: 405)
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: outerRadius * 2 + 20, height: outerRadius * 2 + 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let center = CGPoint(x: bounds.midX, y: bounds.midY)

        // Outer circle background
        let outerPath = NSBezierPath(ovalIn: NSRect(
            x: center.x - outerRadius,
            y: center.y - outerRadius,
            width: outerRadius * 2,
            height: outerRadius * 2
        ))
        NSColor(white: 0.1, alpha: 0.85).setFill()
        outerPath.fill()

        // Ring border
        NSColor(white: 0.3, alpha: 0.6).setStroke()
        outerPath.lineWidth = 1.5
        outerPath.stroke()

        // Draw sectors
        for sector in sectors {
            let path = annularSectorPath(
                center: center,
                innerR: gapRadius,
                outerR: outerRadius - 2,
                startDeg: sector.startDeg,
                endDeg: sector.endDeg
            )

            if highlightedDirection == sector.button {
                NSColor.controlAccentColor.withAlphaComponent(0.6).setFill()
                path.fill()
            }

            // Sector divider lines
            NSColor(white: 0.3, alpha: 0.4).setStroke()
            path.lineWidth = 0.5
            path.stroke()

            // Label text
            let labelText = labels.text(for: sector.button) ?? ""
            drawLabel(labelText, in: sector, center: center)
        }

        // Center circle
        let centerPath = NSBezierPath(ovalIn: NSRect(
            x: center.x - innerRadius,
            y: center.y - innerRadius,
            width: innerRadius * 2,
            height: innerRadius * 2
        ))
        NSColor(white: 0.15, alpha: 0.9).setFill()
        centerPath.fill()
        NSColor(white: 0.35, alpha: 0.5).setStroke()
        centerPath.lineWidth = 1
        centerPath.stroke()

        // Close affordance — fades in while the cursor hovers over the
        // overlay and fades out when it leaves. Drawn last so it sits on top
        // of the ring. Hit-test rect is still updated during fade so the X is
        // clickable as soon as it's visible.
        if closeButtonAlpha > 0.01 {
            drawCloseButton(center: center, alpha: closeButtonAlpha)
        } else {
            closeButtonRect = .zero
        }
    }

    private func drawCloseButton(center: CGPoint, alpha: CGFloat) {
        // Fixed position outside the outer ring, at upper-right (~45° above
        // horizontal). Sits in the transparent corner area of the panel so it
        // never overlaps a sector.
        let glyphRadius: CGFloat = 11
        let offsetAngle: CGFloat = 45 * .pi / 180
        // Distance from panel center: just past the outer rim, with a small
        // gap so the button is visually separated from the ring.
        let radius = outerRadius + glyphRadius - 2
        let glyphCenter = CGPoint(
            x: center.x + radius * cos(offsetAngle),
            y: center.y + radius * sin(offsetAngle)
        )

        // Filled disc with subtle white stroke
        let disc = NSBezierPath(ovalIn: NSRect(
            x: glyphCenter.x - glyphRadius,
            y: glyphCenter.y - glyphRadius,
            width: glyphRadius * 2,
            height: glyphRadius * 2
        ))
        NSColor(white: 0, alpha: 0.55 * alpha).setFill()
        disc.fill()
        NSColor.white.withAlphaComponent(0.8 * alpha).setStroke()
        disc.lineWidth = 1
        disc.stroke()

        // X glyph — two 1.8pt lines with 6pt arm length
        let arm: CGFloat = 6
        let x = NSBezierPath()
        x.lineWidth = 1.8
        x.lineCapStyle = .round
        x.move(to: CGPoint(x: glyphCenter.x - arm, y: glyphCenter.y - arm))
        x.line(to: CGPoint(x: glyphCenter.x + arm, y: glyphCenter.y + arm))
        x.move(to: CGPoint(x: glyphCenter.x - arm, y: glyphCenter.y + arm))
        x.line(to: CGPoint(x: glyphCenter.x + arm, y: glyphCenter.y - arm))
        NSColor.white.withAlphaComponent(0.95 * alpha).setStroke()
        x.stroke()

        // Cache a slightly enlarged hit-test rect so the click target is
        // forgiving even with small overlay sizes.
        let hitPadding: CGFloat = 3
        closeButtonRect = CGRect(
            x: glyphCenter.x - glyphRadius - hitPadding,
            y: glyphCenter.y - glyphRadius - hitPadding,
            width: (glyphRadius + hitPadding) * 2,
            height: (glyphRadius + hitPadding) * 2
        )
    }

    /// Step `closeButtonAlpha` toward `target` over `closeFadeDuration` using a
    /// simple 60Hz timer. Cheaper than spinning up a dedicated sublayer for one
    /// affordance and keeps all close-button rendering in `draw(_:)`.
    private func startCloseButtonFade(to target: CGFloat) {
        closeFadeTimer?.invalidate()
        closeFadeTimer = nil

        let start = closeButtonAlpha
        guard abs(start - target) > 0.001 else {
            closeButtonAlpha = target
            return
        }

        closeFadeStart = start
        closeFadeTarget = target
        closeFadeStartTime = CACurrentMediaTime()

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tickCloseButtonFade()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        closeFadeTimer = timer
    }

    private func tickCloseButtonFade() {
        let elapsed = CACurrentMediaTime() - closeFadeStartTime
        let t = max(0, min(1, elapsed / closeFadeDuration))
        // Ease-out cubic for a softer settle.
        let eased = 1 - pow(1 - t, 3)
        closeButtonAlpha = closeFadeStart + (closeFadeTarget - closeFadeStart) * CGFloat(eased)
        if t >= 1 {
            closeFadeTimer?.invalidate()
            closeFadeTimer = nil
        }
    }

    private func drawLabel(_ text: String, in sector: Sector, center: CGPoint) {
        guard !text.isEmpty else { return }

        let midDeg = midAngle(start: sector.startDeg, end: sector.endDeg)
        let midRad = midDeg * .pi / 180
        let labelRadius = (gapRadius + outerRadius - 2) / 2
        let labelCenter = CGPoint(
            x: center.x + labelRadius * cos(midRad),
            y: center.y + labelRadius * sin(midRad)
        )

        // Compute an inscribed axis-aligned rectangle inside the annular wedge
        // at the label centre. For an axis-aligned rect of height `h` centred
        // on the radial midline at distance `labelRadius` from centre, the
        // width is bounded by TWO constraints (both derived from sectors that
        // are either centred on a cardinal axis or symmetric by rotation):
        //
        //   angular: w ≤ 2 · (labelRadius − h/2) · tan(halfSweep)
        //   radial:  w ≤ 2 · √( (outerRadius−2)² − (labelRadius + h/2)² )
        //
        // The angular constraint keeps the rect's *near* corners inside the
        // wedge's two radial boundary lines (they get tighter as h grows and
        // the near edge moves inward). The radial constraint keeps the rect's
        // *far* corners inside the outer rim. The old code used the chord
        // length at `labelRadius`, which is neither bound — it over-counted
        // width at small h (understating the angular budget) and also failed
        // to clip the outer corners against the rim, so text leaked across
        // sector boundaries for any label tall enough to need two lines.
        let sweep = abs(sector.endDeg - sector.startDeg)
        let halfSweepRad = (sweep / 2) * .pi / 180
        let tanHalfSweep = tan(halfSweepRad)
        let outerR = outerRadius - 2

        let horizontalPadding: CGFloat = 8
        let verticalPadding: CGFloat = 6
        let maxHeight = max(12, (outerR - gapRadius) - verticalPadding)

        func widthBudget(forHeight h: CGFloat) -> CGFloat {
            let angular = 2 * (labelRadius - h / 2) * tanHalfSweep
            let outerCornerDy = labelRadius + h / 2
            let radialSquared = max(0, outerR * outerR - outerCornerDy * outerCornerDy)
            let radial = 2 * sqrt(radialSquared)
            return max(0, min(angular, radial) - horizontalPadding)
        }

        let isHighlighted = highlightedDirection == sector.button

        // Auto-shrink: try progressively smaller font sizes until the wrapped
        // text fits inside (width × maxHeight). Width is recomputed on every
        // measurement pass so the second pass (after we know the actual
        // bounding height) tightens the angular budget correctly.
        let fontSizes: [CGFloat] = [14, 13, 12, 11, 10, 9]
        var chosenFont: NSFont = .systemFont(ofSize: 9, weight: .medium)
        var chosenBounds = CGSize.zero
        var truncate = false

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping

        for size in fontSizes {
            let font = NSFont.systemFont(ofSize: size, weight: isHighlighted ? .bold : .medium)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white,
                .paragraphStyle: paragraph
            ]
            let attr = NSAttributedString(string: text, attributes: attrs)

            // First pass: measure with the widest possible budget (h=0) so we
            // learn the natural wrapped height.
            var budget = widthBudget(forHeight: 0)
            if budget < 8 { continue }
            var bounding = attr.boundingRect(
                with: CGSize(width: budget, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )

            // Second pass: tighten the budget to what's actually available at
            // that wrapped height, re-measure. If the tighter budget forced
            // another line, one more pass converges.
            for _ in 0..<2 {
                let tighter = widthBudget(forHeight: bounding.height)
                if tighter >= budget - 0.5 { break }
                budget = tighter
                if budget < 8 { break }
                bounding = attr.boundingRect(
                    with: CGSize(width: budget, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]
                )
            }

            if bounding.height <= maxHeight, bounding.width <= budget + 0.5 {
                chosenFont = font
                chosenBounds = bounding.size
                break
            }
            chosenFont = font
            chosenBounds = bounding.size
        }

        // Clamp to the final budget computed at the chosen height so the draw
        // rect is guaranteed to be inside the wedge.
        let finalBudget = widthBudget(forHeight: chosenBounds.height)
        if chosenBounds.width > finalBudget || chosenBounds.height > maxHeight {
            truncate = true
        }

        let finalParagraph = NSMutableParagraphStyle()
        finalParagraph.alignment = .center
        finalParagraph.lineBreakMode = truncate ? .byTruncatingTail : .byWordWrapping

        let finalAttrs: [NSAttributedString.Key: Any] = [
            .font: chosenFont,
            .foregroundColor: NSColor.white,
            .paragraphStyle: finalParagraph
        ]
        let finalAttr = NSAttributedString(string: text, attributes: finalAttrs)

        let drawWidth = min(chosenBounds.width, finalBudget)
        let drawHeight = min(chosenBounds.height, maxHeight)
        let drawRect = NSRect(
            x: labelCenter.x - drawWidth / 2,
            y: labelCenter.y - drawHeight / 2,
            width: drawWidth,
            height: drawHeight
        )
        finalAttr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    private func annularSectorPath(center: CGPoint, innerR: CGFloat, outerR: CGFloat,
                                    startDeg: CGFloat, endDeg: CGFloat) -> NSBezierPath {
        let endRad = endDeg * .pi / 180
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: outerR,
                        startAngle: startDeg, endAngle: endDeg, clockwise: false)
        let innerEndX = center.x + innerR * cos(endRad)
        let innerEndY = center.y + innerR * sin(endRad)
        path.line(to: CGPoint(x: innerEndX, y: innerEndY))
        path.appendArc(withCenter: center, radius: innerR,
                        startAngle: endDeg, endAngle: startDeg, clockwise: true)
        path.close()
        return path
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        rebuildTrackingAreaIfNeeded()
    }

    private func rebuildTrackingAreaIfNeeded() {
        if let trackingArea {
            removeTrackingArea(trackingArea)
            self.trackingArea = nil
        }
        guard tracksHoverHighlight else { return }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    /// Passthrough hit-test: the panel is square but the overlay artwork is a
    /// circle plus a small close-button disc sitting just outside the rim.
    /// Clicks anywhere else (the transparent corners) fall through to whatever
    /// is behind the overlay instead of being swallowed by the panel.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let dx = local.x - center.x
        let dy = local.y - center.y
        let insideCircle = (dx * dx + dy * dy) <= (outerRadius * outerRadius)
        let insideCloseButton = !closeButtonRect.isEmpty && closeButtonRect.contains(local)
        guard insideCircle || insideCloseButton else { return nil }
        return super.hitTest(point)
    }

    override func mouseMoved(with event: NSEvent) {
        guard tracksHoverHighlight else {
            super.mouseMoved(with: event)
            return
        }
        if !isCursorPresent { isCursorPresent = true }
        updateHoverHighlight(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        guard tracksHoverHighlight else {
            super.mouseEntered(with: event)
            return
        }
        isCursorPresent = true
        updateHoverHighlight(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        guard tracksHoverHighlight else {
            super.mouseExited(with: event)
            return
        }
        isCursorPresent = false
        if highlightedDirection != nil {
            highlightedDirection = nil
        }
    }

    private func updateHoverHighlight(at point: CGPoint) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = sqrt(dx * dx + dy * dy)

        // Inside the center circle or outside the outer radius → no highlight.
        guard distance >= gapRadius, distance <= outerRadius else {
            if highlightedDirection != nil {
                highlightedDirection = nil
            }
            return
        }

        var degrees = atan2(dy, dx) * 180 / .pi
        if degrees < 0 { degrees += 360 }

        for sector in sectors {
            if sectorContains(degrees: degrees, sector: sector) {
                if highlightedDirection != sector.button {
                    highlightedDirection = sector.button
                }
                return
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard onSectorClick != nil || onCloseClick != nil || onCenterClick != nil else {
            super.mouseDown(with: event)
            return
        }

        let point = convert(event.locationInWindow, from: nil)

        // Close button hit-test runs first so the X is always clickable while
        // it's visible, regardless of whether a sector is currently highlighted.
        if !closeButtonRect.isEmpty, closeButtonRect.contains(point) {
            onCloseClick?()
            return
        }

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = sqrt(dx * dx + dy * dy)

        // Center circle -> simulate the Siri Remote Select press. The real
        // overlay controller wires this to a left click + dismiss so clicking
        // the middle of the ring behaves exactly like pressing the remote's
        // centre button while the overlay is up.
        if distance < gapRadius {
            onCenterClick?()
            return
        }

        // Outside the outer rim -> ignore.
        guard distance <= outerRadius else { return }

        var degrees = atan2(dy, dx) * 180 / .pi
        if degrees < 0 { degrees += 360 }

        for sector in sectors {
            if sectorContains(degrees: degrees, sector: sector) {
                onSectorClick?(sector.button)
                return
            }
        }
    }

    private func sectorContains(degrees: CGFloat, sector: Sector) -> Bool {
        // Sectors are stored in [0, 360) except .ringRight which wraps
        // (startDeg: 315, endDeg: 405). Normalise both ends before comparing.
        let start = sector.startDeg
        let end = sector.endDeg
        if end <= 360 {
            return degrees >= start && degrees <= end
        }
        // Wrapping sector (e.g. 315…405): accept either 315…360 or 0…(end-360).
        return degrees >= start || degrees <= (end - 360)
    }

    private func midAngle(start: CGFloat, end: CGFloat) -> CGFloat {
        if end < start {
            return (start + end + 360) / 2
        }
        return (start + end) / 2
    }
}
