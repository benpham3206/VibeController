import AppKit

@MainActor
final class RadialOverlayView: NSView {

    var labels: RadialLabels = .default {
        didSet { needsDisplay = true }
    }

    var highlightedDirection: RemoteButton? {
        didSet {
            if highlightedDirection == nil {
                closeButtonRect = .zero
            }
            needsDisplay = true
        }
    }

    /// Fired when the user clicks inside one of the 4 ring sectors. Used by
    /// the settings playground so clicking a sector highlights it in-place.
    /// Clicks outside the ring (center circle, outside bounds) do not fire.
    var onSectorClick: ((RemoteButton) -> Void)?

    /// Fired when the user clicks the small close (X) affordance drawn on the
    /// currently highlighted sector. Used by the playground to clear the
    /// highlight with the mouse.
    var onCloseClick: (() -> Void)?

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

        // Close affordance on the highlighted sector (drawn last so it sits
        // on top of everything else in the overlay).
        if let direction = highlightedDirection,
           let sector = sectors.first(where: { $0.button == direction }) {
            drawCloseButton(in: sector, center: center)
        } else {
            closeButtonRect = .zero
        }
    }

    private func drawCloseButton(in sector: Sector, center: CGPoint) {
        // Place the close glyph along the sector's mid-angle, nudged toward
        // the outer rim so it sits outside the label text without clipping
        // against the outer ring. The circle hugs ~80% of the way from the
        // label radius toward the outer rim.
        let midDeg = midAngle(start: sector.startDeg, end: sector.endDeg)
        let midRad = midDeg * .pi / 180
        let labelRadius = (gapRadius + outerRadius - 2) / 2
        let rimRadius = outerRadius - 2
        let closeRadiusFromCenter = labelRadius + (rimRadius - labelRadius) * 0.8

        let glyphRadius: CGFloat = 9
        let glyphCenter = CGPoint(
            x: center.x + closeRadiusFromCenter * cos(midRad),
            y: center.y + closeRadiusFromCenter * sin(midRad)
        )

        // Filled disc with subtle white stroke
        let disc = NSBezierPath(ovalIn: NSRect(
            x: glyphCenter.x - glyphRadius,
            y: glyphCenter.y - glyphRadius,
            width: glyphRadius * 2,
            height: glyphRadius * 2
        ))
        NSColor(white: 0, alpha: 0.55).setFill()
        disc.fill()
        NSColor.white.withAlphaComponent(0.8).setStroke()
        disc.lineWidth = 1
        disc.stroke()

        // X glyph — two 1.5pt lines with 5pt arm length
        let arm: CGFloat = 5
        let x = NSBezierPath()
        x.lineWidth = 1.5
        x.lineCapStyle = .round
        x.move(to: CGPoint(x: glyphCenter.x - arm, y: glyphCenter.y - arm))
        x.line(to: CGPoint(x: glyphCenter.x + arm, y: glyphCenter.y + arm))
        x.move(to: CGPoint(x: glyphCenter.x - arm, y: glyphCenter.y + arm))
        x.line(to: CGPoint(x: glyphCenter.x + arm, y: glyphCenter.y - arm))
        NSColor.white.withAlphaComponent(0.95).setStroke()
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

    private func drawLabel(_ text: String, in sector: Sector, center: CGPoint) {
        guard !text.isEmpty else { return }

        let midDeg = midAngle(start: sector.startDeg, end: sector.endDeg)
        let midRad = midDeg * .pi / 180
        let labelRadius = (gapRadius + outerRadius - 2) / 2
        let labelCenter = CGPoint(
            x: center.x + labelRadius * cos(midRad),
            y: center.y + labelRadius * sin(midRad)
        )

        // Compute an inscribed rectangle inside the annular wedge at the
        // label centre. Width is limited by the chord length at `labelRadius`
        // (with some padding); height by the wedge thickness. This keeps text
        // from leaking into the neighbouring sector or clipping against the
        // inner/outer radii.
        let sweep = abs(sector.endDeg - sector.startDeg)
        let halfSweepRad = (sweep / 2) * .pi / 180
        let maxWidth = max(24, (2 * labelRadius * sin(halfSweepRad)) - 14)
        let maxHeight = max(18, (outerRadius - 2 - gapRadius) - 10)

        let isHighlighted = highlightedDirection == sector.button

        // Auto-shrink: try progressively smaller font sizes until the wrapped
        // text fits inside (maxWidth × maxHeight). Bail to the smallest size
        // with truncation if nothing fits.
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
            let bounding = attr.boundingRect(
                with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            if bounding.height <= maxHeight {
                chosenFont = font
                chosenBounds = bounding.size
                break
            }
            chosenFont = font
            chosenBounds = bounding.size
        }

        if chosenBounds.height > maxHeight {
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

        let drawWidth = min(chosenBounds.width, maxWidth)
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

    override func mouseDown(with event: NSEvent) {
        guard onSectorClick != nil || onCloseClick != nil else {
            super.mouseDown(with: event)
            return
        }

        let point = convert(event.locationInWindow, from: nil)

        // Close button hit-test takes priority over sector hit-test so the X
        // can be clicked even though it sits inside the highlighted sector.
        if highlightedDirection != nil,
           !closeButtonRect.isEmpty,
           closeButtonRect.contains(point) {
            onCloseClick?()
            return
        }

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = sqrt(dx * dx + dy * dy)

        // Only register clicks inside the annular ring band. Clicks in the
        // center circle or outside the outer radius are ignored.
        guard distance >= gapRadius, distance <= outerRadius else { return }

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
