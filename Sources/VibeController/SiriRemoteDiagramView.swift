import AppKit

@MainActor
final class SiriRemoteDiagramView: NSView {

    var onButtonTapped: ((RemoteButton) -> Void)?

    private var selectedButton: RemoteButton?
    private var pressedButtons: Set<RemoteButton> = []

    private struct Region {
        let button: RemoteButton
        let path: NSBezierPath
        let label: String
        let labelRect: NSRect
    }

    private var regions: [Region] = []
    private var hintLabel: NSTextField?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupHintLabel()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupHintLabel()
    }

    private func setupHintLabel() {
        let label = NSTextField(labelWithString: "Click a button to configure it")
        label.font = .systemFont(ofSize: 10)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            label.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
        hintLabel = label
    }

    func setSelectedButton(_ button: RemoteButton?) {
        selectedButton = button
        if button != nil { hintLabel?.isHidden = true }
        needsDisplay = true
    }

    func setButtonPressed(_ button: RemoteButton, pressed: Bool) {
        if pressed {
            pressedButtons.insert(button)
        } else {
            pressedButtons.remove(button)
        }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        rebuildRegions()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        for region in regions.reversed() {
            if region.path.contains(point) {
                onButtonTapped?(region.button)
                return
            }
        }
    }

    // MARK: - Region Building

    private func rebuildRegions() {
        regions.removeAll()
        let b = bounds

        // Body dimensions — slim capsule, real remote is ~1:3.9 aspect ratio
        let bodyW: CGFloat = min(b.width - 40, 106)
        let bodyX = (b.width - bodyW) / 2

        // Proportional constants based on body width
        let btnDia: CGFloat = bodyW * 0.355   // circle button diameter
        let gap: CGFloat = bodyW * 0.075      // gap between left/right buttons
        let rowGap: CGFloat = bodyW * 0.075   // vertical gap between rows
        let tpDia: CGFloat = bodyW * 0.78     // trackpad outer diameter
        let tpRadius = tpDia / 2
        let innerRadius = tpRadius * 0.42     // inner select circle
        let powerDia: CGFloat = bodyW * 0.155

        // Volume pill: spans rows 2+3 height on the RIGHT side
        // Vol pill width = btnDia, height = btnDia*2 + rowGap
        let volPillW = btnDia
        let volPillH = btnDia * 2 + rowGap

        // Layout: body top is near top of view, body is tall (aspect ~1:4)
        // Content height = topPad + powerRow + trackpad + rows + bottomPad
        let topPad: CGFloat = 14
        let afterPowerGap: CGFloat = 10
        let afterTpGap: CGFloat = rowGap
        let bottomPad: CGFloat = b.height * 0.22  // ~22% of panel height below buttons (lightning connector area)
        let contentH = topPad + powerDia + afterPowerGap + tpDia + afterTpGap + btnDia + rowGap + volPillH + bottomPad
        let clampedH = min(contentH, b.height - 24)

        let bodyTop = b.height - 14
        let bodyBottom = bodyTop - clampedH
        let bodyRect = NSRect(x: bodyX, y: bodyBottom, width: bodyW, height: clampedH)

        // Cursor: starts at body top, moves downward (AppKit Y is bottom-up)
        var cursor = bodyTop

        // ── Power: small circle, top-right corner ──
        cursor -= topPad
        let powerCx = bodyX + bodyW - bodyW * 0.12 - powerDia / 2
        let powerCy = cursor - powerDia / 2
        let powerPath = NSBezierPath(ovalIn: NSRect(x: powerCx - powerDia/2, y: powerCy - powerDia/2,
                                                     width: powerDia, height: powerDia))
        regions.append(Region(button: .power, path: powerPath, label: "Power",
                               labelRect: NSRect(x: powerCx - 14, y: powerCy - 6, width: 28, height: 12)))
        cursor -= (powerDia + afterPowerGap)

        // ── Trackpad (centered) ──
        let tpCx = bodyX + bodyW / 2
        let tpCy = cursor - tpRadius
        let tpCenter = CGPoint(x: tpCx, y: tpCy)

        let ringButtons: [(RemoteButton, String, CGFloat, CGFloat)] = [
            (.ringUp,    "Up",    45,  135),
            (.ringLeft,  "Left",  135, 225),
            (.ringDown,  "Down",  225, 315),
            (.ringRight, "Right", 315, 45)
        ]
        for (btn, lbl, startDeg, endDeg) in ringButtons {
            let path = annularSectorPath(center: tpCenter, innerR: innerRadius * 1.05,
                                          outerR: tpRadius, startDeg: startDeg, endDeg: endDeg)
            let midDeg = midAngle(start: startDeg, end: endDeg)
            let midRad = midDeg * .pi / 180
            let labelR = innerRadius + (tpRadius - innerRadius) * 0.58
            let lx = tpCenter.x + labelR * cos(midRad) - 10
            let ly = tpCenter.y + labelR * sin(midRad) - 6
            regions.append(Region(button: btn, path: path, label: lbl,
                                  labelRect: NSRect(x: lx, y: ly, width: 20, height: 12)))
        }

        // Inner circle = Select
        let selectPath = NSBezierPath(ovalIn: NSRect(x: tpCx - innerRadius, y: tpCy - innerRadius,
                                                      width: innerRadius * 2, height: innerRadius * 2))
        regions.append(Region(button: .select, path: selectPath, label: "",
                               labelRect: NSRect(x: tpCx - 10, y: tpCy - 6, width: 20, height: 12)))

        cursor -= (tpDia + afterTpGap)

        // Button section X positions
        // Left column: centered in left half of body
        // Right column: volume pill
        let totalBtnW = btnDia + gap + volPillW
        let btnSectionLeft = bodyX + (bodyW - totalBtnW) / 2
        let leftColX = btnSectionLeft
        let rightColX = btnSectionLeft + btnDia + gap

        // ── Row 1: Back (<) + TV (square) — two circles side by side ──
        let row1Y = cursor - btnDia
        let backRect = NSRect(x: leftColX, y: row1Y, width: btnDia, height: btnDia)
        let tvRect   = NSRect(x: rightColX, y: row1Y, width: btnDia, height: btnDia)
        regions.append(Region(button: .menu, path: NSBezierPath(ovalIn: backRect),
                               label: "<", labelRect: labelCenter(backRect)))
        regions.append(Region(button: .tv, path: NSBezierPath(ovalIn: tvRect),
                               label: "TV", labelRect: labelCenter(tvRect)))
        cursor -= (btnDia + rowGap)

        // ── Volume pill: tall rounded rect on RIGHT, spanning rows 2+3 ──
        let volPillY = cursor - volPillH
        let volPillRect = NSRect(x: rightColX, y: volPillY, width: volPillW, height: volPillH)
        let volPillPath = NSBezierPath(roundedRect: volPillRect, xRadius: volPillW/2, yRadius: volPillW/2)

        // Vol+ top half hit region
        let volUpRect = NSRect(x: rightColX, y: volPillY + volPillH / 2, width: volPillW, height: volPillH / 2)
        let volUpPath = NSBezierPath(roundedRect: volUpRect, xRadius: volPillW/2, yRadius: volPillW/2)
        regions.append(Region(button: .volumeUp, path: volUpPath, label: "+",
                               labelRect: labelCenter(volUpRect)))

        // Vol- bottom half hit region
        let volDownRect = NSRect(x: rightColX, y: volPillY, width: volPillW, height: volPillH / 2)
        let volDownPath = NSBezierPath(roundedRect: volDownRect, xRadius: volPillW/2, yRadius: volPillW/2)
        regions.append(Region(button: .volumeDown, path: volDownPath, label: "-",
                               labelRect: labelCenter(volDownRect)))

        // ── Row 2: Play/Pause circle (LEFT) aligned with top of vol pill ──
        let ppY = cursor - btnDia
        let ppRect = NSRect(x: leftColX, y: ppY, width: btnDia, height: btnDia)
        regions.append(Region(button: .playPause, path: NSBezierPath(ovalIn: ppRect),
                               label: ">||", labelRect: labelCenter(ppRect)))
        cursor -= (btnDia + rowGap)

        // ── Row 3: Mute circle (LEFT) aligned with bottom of vol pill ──
        let muteY = cursor - btnDia
        let muteRect = NSRect(x: leftColX, y: muteY, width: btnDia, height: btnDia)
        regions.append(Region(button: .siri, path: NSBezierPath(ovalIn: muteRect),
                               label: "Mute", labelRect: labelCenter(muteRect)))

        // Store volPillPath for drawing
        _volPillPath = volPillPath
        _bodyRect = bodyRect
        _tpCenter = tpCenter
        _tpRadius = tpRadius
        _innerRadius = innerRadius
    }

    // Stored geometry for draw()
    private var _bodyRect: NSRect = .zero
    private var _tpCenter: CGPoint = .zero
    private var _tpRadius: CGFloat = 0
    private var _innerRadius: CGFloat = 0
    private var _volPillPath: NSBezierPath = NSBezierPath()

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard !_bodyRect.isEmpty else { return }

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        // Body — silver aluminum, drop shadow to pop off background
        let bodyPath = NSBezierPath(roundedRect: _bodyRect, xRadius: 20, yRadius: 20)
        let ctx = NSGraphicsContext.current
        ctx?.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: isDark ? 0.55 : 0.22)
        shadow.shadowOffset = NSSize(width: 0, height: -5)
        shadow.shadowBlurRadius = 12
        shadow.set()
        // Light silver body — same color in both modes to simulate physical aluminum
        NSColor(white: isDark ? 0.72 : 0.88, alpha: 1).setFill()
        bodyPath.fill()
        ctx?.restoreGraphicsState()
        // Edge highlight stroke
        NSColor(white: isDark ? 0.88 : 0.96, alpha: 0.9).setStroke()
        bodyPath.lineWidth = 1
        bodyPath.stroke()

        // Volume pill background (drawn before regions so hit-region labels render on top)
        if !_volPillPath.isEmpty {
            NSColor(white: 0.14, alpha: 1).setFill()
            _volPillPath.fill()
            NSColor(white: 0.28, alpha: 1).setStroke()
            _volPillPath.lineWidth = 0.5
            _volPillPath.stroke()
        }

        // Outer trackpad circle — dark charcoal like real remote
        let tpPath = NSBezierPath(ovalIn: NSRect(x: _tpCenter.x - _tpRadius,
                                                  y: _tpCenter.y - _tpRadius,
                                                  width: _tpRadius * 2,
                                                  height: _tpRadius * 2))
        NSColor(white: 0.14, alpha: 1).setFill()
        tpPath.fill()
        NSColor(white: 0.25, alpha: 1).setStroke()
        tpPath.lineWidth = 1
        tpPath.stroke()

        // Inner select circle — slightly lighter than outer ring
        let innerPath = NSBezierPath(ovalIn: NSRect(x: _tpCenter.x - _innerRadius,
                                                     y: _tpCenter.y - _innerRadius,
                                                     width: _innerRadius * 2,
                                                     height: _innerRadius * 2))
        NSColor(white: 0.20, alpha: 1).setFill()
        innerPath.fill()
        NSColor(white: 0.30, alpha: 1).setStroke()
        innerPath.lineWidth = 1
        innerPath.stroke()

        // Draw all regions
        for region in regions {
            let isSelected = region.button == selectedButton
            let isPressed = pressedButtons.contains(region.button)
            let isRingOrSelect = [RemoteButton.ringUp, .ringDown, .ringLeft, .ringRight, .select].contains(region.button)
            let isPowerBtn = region.button == .power

            if isPressed {
                NSColor.controlAccentColor.setFill()
            } else if isSelected {
                NSColor.controlAccentColor.withAlphaComponent(0.40).setFill()
            } else if isRingOrSelect {
                NSColor.clear.setFill()  // sits on trackpad background
            } else if isPowerBtn {
                NSColor(white: 0.14, alpha: 1).setFill()  // dark circle like real remote
            } else {
                // Button circles — dark charcoal like real remote
                NSColor(white: 0.14, alpha: 1).setFill()
            }

            region.path.fill()

            if isSelected || isPressed {
                NSColor.controlAccentColor.setStroke()
                region.path.lineWidth = 2
            } else if isRingOrSelect {
                NSColor.clear.setStroke()
                region.path.lineWidth = 0
            } else {
                NSColor(white: 0.28, alpha: 1).setStroke()
                region.path.lineWidth = 0.5
            }
            region.path.stroke()

            // Label — SF Symbol if available, else text fallback
            let labelColor: NSColor
            if isPressed {
                labelColor = .white
            } else if isSelected {
                labelColor = .controlAccentColor
            } else if isRingOrSelect {
                labelColor = NSColor(white: 0.65, alpha: 1)
            } else {
                labelColor = NSColor(white: 0.90, alpha: 1)
            }

            let symbolName = sfSymbolName(for: region.button)
            let symbolSize: CGFloat = isPowerBtn ? 8 : (region.button == .select ? 7 : 10)
            if let symbolName, let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
                let cfg = NSImage.SymbolConfiguration(pointSize: symbolSize,
                                                      weight: isSelected || isPressed ? .semibold : .regular)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [labelColor]))
                let rendered = img.withSymbolConfiguration(cfg) ?? img
                let imgSize = rendered.size
                let drawRect = NSRect(
                    x: region.labelRect.midX - imgSize.width / 2,
                    y: region.labelRect.midY - imgSize.height / 2,
                    width: imgSize.width,
                    height: imgSize.height
                )
                rendered.draw(in: drawRect, from: NSRect(origin: .zero, size: imgSize),
                              operation: .sourceOver, fraction: 1)
            } else {
                let fontSize: CGFloat = isPowerBtn ? 9 : (region.button == .select ? 8 : 11)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: fontSize, weight: isSelected || isPressed ? .semibold : .medium),
                    .foregroundColor: labelColor
                ]
                let str = NSAttributedString(string: region.label, attributes: attrs)
                let strSize = str.size()
                let drawRect = NSRect(
                    x: region.labelRect.midX - strSize.width / 2,
                    y: region.labelRect.midY - strSize.height / 2,
                    width: strSize.width,
                    height: strSize.height
                )
                str.draw(in: drawRect)
            }
        }

        // No divider lines — button rows are visually separated by gaps
    }

    // MARK: - SF Symbol Mapping

    private func sfSymbolName(for button: RemoteButton) -> String? {
        switch button {
        case .power:       return "power"
        case .menu:        return "chevron.backward"
        case .tv:          return "tv"
        case .select:      return nil  // center of trackpad — no icon, implied touch surface
        case .playPause:   return "playpause.fill"
        case .volumeUp:    return "plus"
        case .volumeDown:  return "minus"
        case .siri:        return "speaker.slash.fill"
        case .ringUp:      return "chevron.up"
        case .ringDown:    return "chevron.down"
        case .ringLeft:    return "chevron.left"
        case .ringRight:   return "chevron.right"
        }
    }

    // MARK: - Geometry Helpers

    private func annularSectorPath(center: CGPoint, innerR: CGFloat, outerR: CGFloat,
                                    startDeg: CGFloat, endDeg: CGFloat) -> NSBezierPath {
        // Convert: AppKit Y-axis is flipped relative to standard math angles
        // We define angles in standard math convention (0=right, 90=up)
        let endRad = endDeg * .pi / 180

        let path = NSBezierPath()
        // Outer arc from start to end (counter-clockwise in screen space = clockwise in math)
        path.appendArc(withCenter: center, radius: outerR,
                        startAngle: startDeg, endAngle: endDeg, clockwise: false)
        // Line to inner arc end point
        let innerEndX = center.x + innerR * cos(endRad)
        let innerEndY = center.y + innerR * sin(endRad)
        path.line(to: CGPoint(x: innerEndX, y: innerEndY))
        // Inner arc back from end to start (reverse direction)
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

    private func labelCenter(_ rect: NSRect) -> NSRect {
        NSRect(x: rect.midX - 20, y: rect.midY - 8, width: 40, height: 16)
    }
}
