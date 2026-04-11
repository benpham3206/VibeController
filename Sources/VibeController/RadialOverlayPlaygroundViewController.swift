import AppKit

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class RadialOverlayPlaygroundViewController: NSViewController {

    var onRadialLabelsChanged: ((RadialLabels) -> Void)?
    var onSpawnRealOverlay: (() -> Void)?

    private let overlayView = RadialOverlayView(frame: NSRect(x: 0, y: 0, width: 220, height: 220))
    private let upField = NSTextField()
    private let downField = NSTextField()
    private let leftField = NSTextField()
    private let rightField = NSTextField()
    private let highlightButtons: [RemoteButton] = [.ringUp, .ringDown, .ringLeft, .ringRight]
    private var currentHighlightIndex: Int? = nil
    private var simulationState: SimulationState = .hidden

    private enum SimulationState {
        case hidden
        case visible
        case animating
    }

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false

        // Preview container with dark background
        let previewContainer = NSView()
        previewContainer.wantsLayer = true
        previewContainer.layer?.backgroundColor = NSColor(white: 0.05, alpha: 1).cgColor
        previewContainer.layer?.cornerRadius = 12
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        overlayView.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(overlayView)

        NSLayoutConstraint.activate([
            previewContainer.widthAnchor.constraint(equalToConstant: 280),
            previewContainer.heightAnchor.constraint(equalToConstant: 280),
            overlayView.centerXAnchor.constraint(equalTo: previewContainer.centerXAnchor),
            overlayView.centerYAnchor.constraint(equalTo: previewContainer.centerYAnchor),
            overlayView.widthAnchor.constraint(equalToConstant: 220),
            overlayView.heightAnchor.constraint(equalToConstant: 220)
        ])

        stack.addArrangedSubview(makeSectionHeader("Overlay Preview"))
        stack.addArrangedSubview(previewContainer)
        stack.addArrangedSubview(makeHighlightControls())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeSectionHeader("Simulate Lifecycle"))
        stack.addArrangedSubview(makeSimulationHint())
        stack.addArrangedSubview(makeSimulationControls())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeSectionHeader("Real Floating Overlay"))
        stack.addArrangedSubview(makeSpawnHint())
        stack.addArrangedSubview(makeSpawnControls())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeSectionHeader("Radial Labels"))
        stack.addArrangedSubview(makeLabelEditor())

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -20)
        ])

        scroll.documentView = doc

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])

        self.view = container
    }

    func updateRadialLabels(_ labels: RadialLabels) {
        overlayView.labels = labels
        upField.stringValue = labels.up
        downField.stringValue = labels.down
        leftField.stringValue = labels.left
        rightField.stringValue = labels.right
    }

    // MARK: - Highlight Controls

    private func makeHighlightControls() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8

        let noneButton = NSButton(title: "None", target: self, action: #selector(highlightNone))
        noneButton.bezelStyle = .rounded
        stack.addArrangedSubview(noneButton)

        for button in highlightButtons {
            let label: String
            switch button {
            case .ringUp:    label = "Up"
            case .ringDown:  label = "Down"
            case .ringLeft:  label = "Left"
            case .ringRight: label = "Right"
            default: continue
            }
            let btn = NSButton(title: label, target: self, action: #selector(highlightDirection(_:)))
            btn.bezelStyle = .rounded
            btn.tag = highlightButtons.firstIndex(of: button) ?? 0
            stack.addArrangedSubview(btn)
        }

        let cycleButton = NSButton(title: "Auto Cycle", target: self, action: #selector(startAutoCycle))
        cycleButton.bezelStyle = .rounded
        stack.addArrangedSubview(cycleButton)

        return stack
    }

    @objc private func highlightNone() {
        currentHighlightIndex = nil
        overlayView.highlightedDirection = nil
    }

    @objc private func highlightDirection(_ sender: NSButton) {
        let index = sender.tag
        guard index < highlightButtons.count else { return }
        currentHighlightIndex = index
        overlayView.highlightedDirection = highlightButtons[index]
    }

    @objc private func startAutoCycle() {
        currentHighlightIndex = 0
        cycleNext()
    }

    private func cycleNext() {
        guard let index = currentHighlightIndex else { return }
        overlayView.highlightedDirection = highlightButtons[index]
        let nextIndex = (index + 1) % highlightButtons.count
        currentHighlightIndex = nextIndex
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.currentHighlightIndex != nil else { return }
            self.cycleNext()
        }
    }

    // MARK: - Simulation Controls

    private func makeSimulationHint() -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "Replays the real show/select/dismiss animations on the preview above.")
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.maximumNumberOfLines = 2
        return label
    }

    private func makeSimulationControls() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8

        let showBtn = NSButton(title: "Show", target: self, action: #selector(simulateShow))
        showBtn.bezelStyle = .rounded
        stack.addArrangedSubview(showBtn)

        for button in highlightButtons {
            let label: String
            switch button {
            case .ringUp:    label = "Select Up"
            case .ringDown:  label = "Select Down"
            case .ringLeft:  label = "Select Left"
            case .ringRight: label = "Select Right"
            default: continue
            }
            let btn = NSButton(title: label, target: self, action: #selector(simulateSelect(_:)))
            btn.bezelStyle = .rounded
            btn.tag = highlightButtons.firstIndex(of: button) ?? 0
            stack.addArrangedSubview(btn)
        }

        let dismissBtn = NSButton(title: "Dismiss", target: self, action: #selector(simulateDismiss))
        dismissBtn.bezelStyle = .rounded
        stack.addArrangedSubview(dismissBtn)

        return stack
    }

    @objc private func simulateShow() {
        guard simulationState == .hidden else { return }
        simulationState = .animating

        guard let layer = overlayView.layer else {
            simulationState = .visible
            return
        }

        overlayView.highlightedDirection = nil
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: overlayView.bounds.midX, y: overlayView.bounds.midY)
        layer.transform = CATransform3DMakeScale(0.3, 0.3, 1)
        layer.opacity = 0

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        CATransaction.setCompletionBlock { [weak self] in
            self?.simulationState = .visible
        }
        layer.transform = CATransform3DIdentity
        layer.opacity = 1
        CATransaction.commit()
    }

    @objc private func simulateSelect(_ sender: NSButton) {
        guard simulationState == .visible else { return }
        let index = sender.tag
        guard index < highlightButtons.count else { return }
        simulationState = .animating

        let button = highlightButtons[index]
        overlayView.highlightedDirection = button

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, let layer = self.overlayView.layer else {
                self?.resetSimulation()
                return
            }

            CATransaction.begin()
            CATransaction.setAnimationDuration(0.18)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
            CATransaction.setCompletionBlock { [weak self] in
                self?.resetSimulation()
            }
            layer.transform = CATransform3DMakeScale(0.6, 0.6, 1)
            layer.opacity = 0
            CATransaction.commit()
        }
    }

    @objc private func simulateDismiss() {
        guard simulationState == .visible else { return }
        simulationState = .animating

        guard let layer = overlayView.layer else {
            resetSimulation()
            return
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
        CATransaction.setCompletionBlock { [weak self] in
            self?.resetSimulation()
        }
        layer.transform = CATransform3DMakeScale(0.85, 0.85, 1)
        layer.opacity = 0
        CATransaction.commit()
    }

    private func resetSimulation() {
        guard let layer = overlayView.layer else {
            simulationState = .hidden
            return
        }

        // Brief pause before resetting so the fade-out is visible
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.overlayView.highlightedDirection = nil
            layer.transform = CATransform3DIdentity
            layer.opacity = 1
            self.simulationState = .hidden
        }
    }

    // MARK: - Spawn Real Overlay

    private func makeSpawnHint() -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "Spawns the actual floating overlay panel at your cursor, same as triggering it from the remote. Press a ring direction on the remote to select, or it will auto-dismiss if you click elsewhere.")
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.maximumNumberOfLines = 3
        return label
    }

    private func makeSpawnControls() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8

        let spawnBtn = NSButton(title: "Spawn Overlay at Cursor", target: self, action: #selector(spawnRealOverlay))
        spawnBtn.bezelStyle = .rounded
        spawnBtn.keyEquivalent = "\r"
        stack.addArrangedSubview(spawnBtn)

        return stack
    }

    @objc private func spawnRealOverlay() {
        onSpawnRealOverlay?()
    }

    // MARK: - Label Editor

    private func makeLabelEditor() -> NSView {
        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 8
        grid.columnSpacing = 12

        func addRow(label: String, field: NSTextField) {
            let titleLabel = NSTextField(labelWithString: label)
            titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
            field.placeholderString = "Label text"
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 160).isActive = true
            field.delegate = self
            grid.addRow(with: [titleLabel, field])
        }

        addRow(label: "Up:", field: upField)
        addRow(label: "Down:", field: downField)
        addRow(label: "Left:", field: leftField)
        addRow(label: "Right:", field: rightField)

        return grid
    }

    // MARK: - Helpers

    private func makeSectionHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .labelColor
        return label
    }

    private func makeDivider() -> NSBox {
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalToConstant: 300).isActive = true
        return divider
    }

    private func currentLabelsFromFields() -> RadialLabels {
        RadialLabels(
            up: upField.stringValue,
            down: downField.stringValue,
            left: leftField.stringValue,
            right: rightField.stringValue
        )
    }
}

extension RadialOverlayPlaygroundViewController: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ obj: Notification) {
        let labels = currentLabelsFromFields()
        overlayView.labels = labels
        onRadialLabelsChanged?(labels)
    }
}
