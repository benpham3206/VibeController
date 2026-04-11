import AppKit

@MainActor
final class RadialOverlayView: NSView {

    var labels: RadialLabels = .default {
        didSet { needsDisplay = true }
    }

    var highlightedDirection: RemoteButton? {
        didSet { needsDisplay = true }
    }

    private let outerRadius: CGFloat = 100
    private let innerRadius: CGFloat = 38
    private let gapRadius: CGFloat = 42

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
        let midDeg = midAngle(start: sector.startDeg, end: sector.endDeg)
        let midRad = midDeg * .pi / 180
        let labelRadius = (gapRadius + outerRadius - 2) / 2
        let labelCenter = CGPoint(
            x: center.x + labelRadius * cos(midRad),
            y: center.y + labelRadius * sin(midRad)
        )

        let isHighlighted = highlightedDirection == sector.button
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: isHighlighted ? .bold : .medium),
            .foregroundColor: NSColor.white
        ]
        let attrString = NSAttributedString(string: text, attributes: attrs)
        let size = attrString.size()
        let drawRect = NSRect(
            x: labelCenter.x - size.width / 2,
            y: labelCenter.y - size.height / 2,
            width: size.width,
            height: size.height
        )
        attrString.draw(in: drawRect)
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
