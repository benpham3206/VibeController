import AppKit

@MainActor
final class RadialOverlayView: NSView {

    var labels: RadialLabels = .default {
        didSet { needsDisplay = true }
    }

    var highlightedDirection: RemoteButton? {
        didSet { needsDisplay = true }
    }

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

    private func midAngle(start: CGFloat, end: CGFloat) -> CGFloat {
        if end < start {
            return (start + end + 360) / 2
        }
        return (start + end) / 2
    }
}
