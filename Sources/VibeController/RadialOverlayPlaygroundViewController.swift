import AppKit

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class RadialOverlayPlaygroundViewController: NSViewController {

    var onRadialLabelsChanged: ((RadialLabels) -> Void)?
    var onRadialOverlaySizeChanged: ((CGFloat) -> Void)?
    var onSpawnRealOverlay: (() -> Void)?

    // Injected by the app delegate so the playground can display whether the
    // live labels are coming from the user's manual config or from the JSON
    // override file, and revert back to manual by deleting the override.
    private var overrideProvider: RadialLabelsOverrideProvider?
    // The last manual config the coordinator published, cached so we can
    // visually diff against the override and restore on revert. Kept in sync
    // via `updateManualLabels`.
    private var manualLabels: RadialLabels = .default

    // Source indicator + revert-to-manual controls. Hidden when no override
    // is present so the section collapses cleanly.
    private let sourceIndicatorLabel = NSTextField(labelWithString: "source: manual")
    private let revertOverrideButton = NSButton(title: "Revert to manual", target: nil, action: nil)
    private let sourceIndicatorRow = NSStackView()

    private let overlayView = RadialOverlayView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
    private var overlayWidthConstraint: NSLayoutConstraint?
    private var overlayHeightConstraint: NSLayoutConstraint?
    private var previewContainerWidthConstraint: NSLayoutConstraint?
    private var previewContainerHeightConstraint: NSLayoutConstraint?

    private let highlightButtons: [RemoteButton] = [.ringUp, .ringDown, .ringLeft, .ringRight]
    private var currentHighlightIndex: Int? = nil
    private var simulationState: SimulationState = .hidden
    private var currentLabels: RadialLabels = .default
    private var currentSize: CGFloat = AppConfiguration.defaultRadialOverlaySize

    // Config UI
    private let overlaySizeSlider = NSSlider(
        value: Double(AppConfiguration.defaultRadialOverlaySize),
        minValue: Double(AppConfiguration.minimumRadialOverlaySize),
        maxValue: Double(AppConfiguration.maximumRadialOverlaySize),
        target: nil, action: nil
    )
    private let overlaySizeValueLabel = NSTextField(labelWithString: "140pt")
    private let pressReturnCheckbox = NSButton(checkboxWithTitle: "Press Return after paste", target: nil, action: nil)
    private var radialRows: [RadialRow] = []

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
        stack.alignment = .leading
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false

        // Preview container with dark background. Size is driven by the
        // current radialOverlaySize so the playground always matches what
        // the real floating overlay will look like.
        let previewContainer = NSView()
        previewContainer.wantsLayer = true
        previewContainer.layer?.backgroundColor = NSColor(white: 0.05, alpha: 1).cgColor
        previewContainer.layer?.cornerRadius = 12
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        overlayView.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(overlayView)

        let (containerSide, overlaySide) = previewDimensions(for: currentSize)
        let containerWidth = previewContainer.widthAnchor.constraint(equalToConstant: containerSide)
        let containerHeight = previewContainer.heightAnchor.constraint(equalToConstant: containerSide)
        let overlayWidth = overlayView.widthAnchor.constraint(equalToConstant: overlaySide)
        let overlayHeight = overlayView.heightAnchor.constraint(equalToConstant: overlaySide)

        NSLayoutConstraint.activate([
            containerWidth,
            containerHeight,
            overlayView.centerXAnchor.constraint(equalTo: previewContainer.centerXAnchor),
            overlayView.centerYAnchor.constraint(equalTo: previewContainer.centerYAnchor),
            overlayWidth,
            overlayHeight
        ])

        self.previewContainerWidthConstraint = containerWidth
        self.previewContainerHeightConstraint = containerHeight
        self.overlayWidthConstraint = overlayWidth
        self.overlayHeightConstraint = overlayHeight
        overlayView.overlaySize = currentSize
        overlayView.onSectorClick = { [weak self] button in
            self?.handleSectorClick(button)
        }
        overlayView.onCloseClick = { [weak self] in
            self?.currentHighlightIndex = nil
            self?.refreshHighlight()
        }

        // Center the preview container horizontally inside a wrapper so the
        // rest of the stack can be leading-aligned.
        let previewWrapper = NSView()
        previewWrapper.translatesAutoresizingMaskIntoConstraints = false
        previewWrapper.addSubview(previewContainer)
        NSLayoutConstraint.activate([
            previewContainer.topAnchor.constraint(equalTo: previewWrapper.topAnchor),
            previewContainer.bottomAnchor.constraint(equalTo: previewWrapper.bottomAnchor),
            previewContainer.centerXAnchor.constraint(equalTo: previewWrapper.centerXAnchor),
            previewContainer.leadingAnchor.constraint(greaterThanOrEqualTo: previewWrapper.leadingAnchor),
            previewContainer.trailingAnchor.constraint(lessThanOrEqualTo: previewWrapper.trailingAnchor)
        ])

        stack.addArrangedSubview(makeSectionHeader("Overlay Preview"))
        stack.addArrangedSubview(previewWrapper)
        stack.setCustomSpacing(12, after: previewWrapper)
        stack.addArrangedSubview(makeHighlightControls())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeOverlaySizeSection())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeRadialLabelsSection())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeSectionHeader("Simulate Lifecycle"))
        stack.addArrangedSubview(makeSimulationHint())
        stack.addArrangedSubview(makeSimulationControls())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeSectionHeader("Real Floating Overlay"))
        stack.addArrangedSubview(makeSpawnHint())
        stack.addArrangedSubview(makeSpawnControls())

        // Let wrapper / dividers span the full width.
        previewWrapper.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -24),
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

        // updateRadialLabels/Size may have been called by the app delegate
        // before loadView ran; re-apply the cached values now that the
        // controls exist.
        applyCurrentLabelsToRows()
        applyCurrentSize()
    }

    // MARK: - Public API

    /// Inject the override provider so the playground can show the source
    /// of the live labels and offer a "Revert to manual" action that clears
    /// the override file. Called by the app delegate right after the VC is
    /// constructed.
    func configure(overrideProvider: RadialLabelsOverrideProvider) {
        self.overrideProvider = overrideProvider
        // Chain into any existing observer rather than replacing it — the
        // debug panel and the coordinator both subscribe to this callback.
        let existing = overrideProvider.onOverrideChanged
        overrideProvider.onOverrideChanged = { [weak self] in
            existing?()
            self?.refreshSourceIndicator()
        }
        refreshSourceIndicator()
    }

    /// Called by the app delegate whenever the coordinator's *manual* labels
    /// change (user edited fields + saved, or config was re-read from disk).
    /// The playground caches these so it can restore them when the user hits
    /// "Revert to manual", and so the source indicator diff stays accurate.
    func updateManualLabels(_ labels: RadialLabels) {
        manualLabels = labels
        refreshSourceIndicator()
    }

    func updateRadialLabels(_ labels: RadialLabels) {
        currentLabels = labels
        overlayView.labels = labels
        guard isViewLoaded else { return }
        applyCurrentLabelsToRows()
    }

    /// Re-reads the override provider and updates the source indicator row.
    /// When an override is present, also re-applies the override labels into
    /// the preview + fields so the user sees what's live.
    private func refreshSourceIndicator() {
        guard isViewLoaded else { return }
        guard let overrideProvider else {
            sourceIndicatorLabel.stringValue = "source: manual"
            sourceIndicatorLabel.textColor = .secondaryLabelColor
            revertOverrideButton.isHidden = true
            return
        }
        if let override = overrideProvider.currentOverride(
            inheritedPressReturn: manualLabels.pressReturnAfterPaste
        ) {
            let session = override.sessionId ?? "-"
            sourceIndicatorLabel.stringValue = "source: override (\(override.source), session=\(session))"
            sourceIndicatorLabel.textColor = NSColor.systemOrange
            revertOverrideButton.isHidden = false
            // Show the live override labels in the preview + fields. Changing
            // the fields here is a display-only update; the manual config on
            // disk is unchanged.
            currentLabels = override.labels
            overlayView.labels = override.labels
            applyCurrentLabelsToRows()
        } else {
            sourceIndicatorLabel.stringValue = "source: manual"
            sourceIndicatorLabel.textColor = .secondaryLabelColor
            revertOverrideButton.isHidden = true
            // Fall back to the manual labels the coordinator last published.
            currentLabels = manualLabels
            overlayView.labels = manualLabels
            applyCurrentLabelsToRows()
        }
    }

    @objc private func revertOverrideTapped() {
        guard let overrideProvider else { return }
        _ = overrideProvider.clearOverride()
        AppLogger.shared.log("ui", "radial override reverted to manual via playground")
        // The directory watcher will fire onOverrideChanged which recalls
        // refreshSourceIndicator, but invoke it eagerly so the UI updates
        // without waiting on the debounce.
        refreshSourceIndicator()
    }

    func updateRadialOverlaySize(_ size: CGFloat) {
        currentSize = size
        guard isViewLoaded else { return }
        applyCurrentSize()
    }

    private func applyCurrentLabelsToRows() {
        pressReturnCheckbox.state = currentLabels.pressReturnAfterPaste ? .on : .off
        for row in radialRows {
            let entry = currentLabels.entry(for: row.button) ?? .empty
            row.shortLabelField.stringValue = entry.shortLabel
            row.contentField.stringValue = entry.content
        }
    }

    private func applyCurrentSize() {
        let clamped = Double(currentSize).clamped(
            to: Double(AppConfiguration.minimumRadialOverlaySize)...Double(AppConfiguration.maximumRadialOverlaySize)
        )
        overlaySizeSlider.doubleValue = clamped
        overlaySizeValueLabel.stringValue = String(format: "%.0fpt", clamped)

        let (containerSide, overlaySide) = previewDimensions(for: CGFloat(clamped))
        previewContainerWidthConstraint?.constant = containerSide
        previewContainerHeightConstraint?.constant = containerSide
        overlayWidthConstraint?.constant = overlaySide
        overlayHeightConstraint?.constant = overlaySide
        overlayView.overlaySize = CGFloat(clamped)
        overlayView.needsDisplay = true
    }

    /// Click on a preview sector toggles its highlight. Clicking the same
    /// sector again clears the highlight so the user can cycle visually
    /// between states without needing the separate buttons row.
    private func handleSectorClick(_ button: RemoteButton) {
        guard let index = highlightButtons.firstIndex(of: button) else { return }
        if currentHighlightIndex == index {
            currentHighlightIndex = nil
        } else {
            currentHighlightIndex = index
        }
        refreshHighlight()
    }

    /// Programmatic hover/focus highlight, driven by the settings panel.
    /// Passing nil clears the override and restores the button-driven
    /// highlight state.
    func setExternalPreviewHighlight(_ button: RemoteButton?) {
        // Kept for API compatibility; rows now set the highlight internally
        // via their own hover tracking.
        if let button {
            currentHighlightIndex = highlightButtons.firstIndex(of: button)
        } else {
            currentHighlightIndex = nil
        }
        refreshHighlight()
    }

    private func refreshHighlight() {
        if let currentHighlightIndex {
            overlayView.highlightedDirection = highlightButtons[currentHighlightIndex]
            return
        }
        overlayView.highlightedDirection = nil
    }

    private func previewDimensions(for overlaySize: CGFloat) -> (container: CGFloat, overlay: CGFloat) {
        // Overlay view needs 2*outerRadius + 20pt padding; container adds
        // another 30pt breathing room so shadows / highlights do not clip.
        let overlaySide = overlaySize * 2 + 20
        let containerSide = overlaySide + 40
        return (containerSide, overlaySide)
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
        refreshHighlight()
    }

    @objc private func highlightDirection(_ sender: NSButton) {
        let index = sender.tag
        guard index < highlightButtons.count else { return }
        currentHighlightIndex = index
        refreshHighlight()
    }

    @objc private func startAutoCycle() {
        currentHighlightIndex = 0
        cycleNext()
    }

    private func cycleNext() {
        guard let index = currentHighlightIndex else { return }
        currentHighlightIndex = index
        refreshHighlight()
        let nextIndex = (index + 1) % highlightButtons.count
        currentHighlightIndex = nextIndex
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.currentHighlightIndex != nil else { return }
            self.cycleNext()
        }
    }

    // MARK: - Overlay Size Section

    private func makeOverlaySizeSection() -> NSView {
        overlaySizeSlider.numberOfTickMarks = 0
        overlaySizeSlider.target = self
        overlaySizeSlider.action = #selector(overlaySizeSliderChanged(_:))
        overlaySizeSlider.translatesAutoresizingMaskIntoConstraints = false
        overlaySizeSlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        overlaySizeSlider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        overlaySizeValueLabel.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        overlaySizeValueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let sliderRow = NSStackView(views: [overlaySizeSlider, overlaySizeValueLabel])
        sliderRow.orientation = .horizontal
        sliderRow.alignment = .centerY
        sliderRow.spacing = 10

        let titleLabel = makeSectionHeader("Overlay Size")
        let hintLabel = makeHint("Outer radius of the radial overlay. Drives the floating overlay and the preview above.")

        let stack = NSStackView(views: [titleLabel, sliderRow, hintLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        return stack
    }

    @objc private func overlaySizeSliderChanged(_ sender: NSSlider) {
        let value = CGFloat(sender.doubleValue)
        currentSize = value
        overlaySizeValueLabel.stringValue = String(format: "%.0fpt", sender.doubleValue)
        applyCurrentSize()
        onRadialOverlaySizeChanged?(value)
    }

    // MARK: - Radial Labels Section

    private func makeRadialLabelsSection() -> NSView {
        let titleLabel = makeSectionHeader("Radial Labels")
        let hintLabel = makeHint("Short label is what you see in the sector. Content is pasted into the focused app when that direction is pressed. Hover a row to preview it on the overlay above.")

        let grid = NSGridView(numberOfColumns: 1, rows: 0)
        grid.rowSpacing = 6
        grid.columnSpacing = 8

        let directions: [(RemoteButton, String)] = [
            (.ringUp,    "Up"),
            (.ringDown,  "Down"),
            (.ringLeft,  "Left"),
            (.ringRight, "Right")
        ]

        radialRows.removeAll()
        for (button, title) in directions {
            let titleField = NSTextField(labelWithString: title)
            titleField.font = .systemFont(ofSize: 13, weight: .medium)
            titleField.setContentHuggingPriority(.required, for: .horizontal)
            titleField.translatesAutoresizingMaskIntoConstraints = false
            titleField.widthAnchor.constraint(equalToConstant: 44).isActive = true

            let shortField = NSTextField()
            shortField.placeholderString = "shortLabel"
            shortField.translatesAutoresizingMaskIntoConstraints = false
            shortField.widthAnchor.constraint(equalToConstant: 120).isActive = true
            shortField.delegate = self

            let contentField = NSTextField()
            contentField.placeholderString = "content pasted on select"
            contentField.translatesAutoresizingMaskIntoConstraints = false
            contentField.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
            contentField.lineBreakMode = .byTruncatingTail
            contentField.usesSingleLineMode = true
            contentField.cell?.wraps = false
            contentField.cell?.isScrollable = true
            contentField.delegate = self

            let rowContainer = HoverTrackingRow(button: button)
            rowContainer.translatesAutoresizingMaskIntoConstraints = false
            // Row hover is intentionally only a subtle background tint — it
            // does NOT drive the preview highlight. When the user touches the
            // Siri Remote trackpad the cursor sweeps across these rows and
            // would otherwise cause the preview labels to flicker through
            // 1/2/3/4 in rapid succession.

            let fieldStack = NSStackView(views: [titleField, shortField, contentField])
            fieldStack.orientation = .horizontal
            fieldStack.spacing = 8
            fieldStack.alignment = .centerY
            fieldStack.translatesAutoresizingMaskIntoConstraints = false

            rowContainer.addSubview(fieldStack)
            NSLayoutConstraint.activate([
                fieldStack.leadingAnchor.constraint(equalTo: rowContainer.leadingAnchor, constant: 4),
                fieldStack.trailingAnchor.constraint(equalTo: rowContainer.trailingAnchor, constant: -4),
                fieldStack.topAnchor.constraint(equalTo: rowContainer.topAnchor, constant: 2),
                fieldStack.bottomAnchor.constraint(equalTo: rowContainer.bottomAnchor, constant: -2)
            ])

            grid.addRow(with: [rowContainer])

            let row = RadialRow(
                button: button,
                container: rowContainer,
                shortLabelField: shortField,
                contentField: contentField
            )
            radialRows.append(row)
        }

        pressReturnCheckbox.target = self
        pressReturnCheckbox.action = #selector(pressReturnToggled(_:))

        let importButton = NSButton(title: "Import JSON…", target: self, action: #selector(importJSONPressed))
        importButton.bezelStyle = .rounded
        let exportButton = NSButton(title: "Export JSON…", target: self, action: #selector(exportJSONPressed))
        exportButton.bezelStyle = .rounded

        let buttonRow = NSStackView(views: [importButton, exportButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 8

        // Source indicator row sits above the grid: "source: override (from
        // session xxxx)  [Revert to manual]". Row is hidden when no override
        // is active so the UI stays quiet during normal manual editing.
        sourceIndicatorLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        sourceIndicatorLabel.textColor = .secondaryLabelColor
        sourceIndicatorLabel.lineBreakMode = .byTruncatingTail
        sourceIndicatorLabel.maximumNumberOfLines = 1

        revertOverrideButton.bezelStyle = .rounded
        revertOverrideButton.controlSize = .small
        revertOverrideButton.target = self
        revertOverrideButton.action = #selector(revertOverrideTapped)
        revertOverrideButton.isHidden = true

        sourceIndicatorRow.orientation = .horizontal
        sourceIndicatorRow.alignment = .centerY
        sourceIndicatorRow.spacing = 10
        sourceIndicatorRow.addArrangedSubview(sourceIndicatorLabel)
        sourceIndicatorRow.addArrangedSubview(revertOverrideButton)

        let stack = NSStackView(views: [titleLabel, sourceIndicatorRow, grid, pressReturnCheckbox, buttonRow, hintLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        return stack
    }

    @objc private func pressReturnToggled(_ sender: NSButton) {
        currentLabels.pressReturnAfterPaste = (sender.state == .on)
        onRadialLabelsChanged?(currentLabels)
    }

    @objc private func importJSONPressed() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Import"
        panel.message = "Choose a radial overlay JSON file"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let labels = try JSONDecoder().decode(RadialLabels.self, from: data)
            updateRadialLabels(labels)
            onRadialLabelsChanged?(labels)
            AppLogger.shared.log("ui", "radial labels imported", metadata: ["path": url.path])
        } catch {
            AppLogger.shared.log(
                "ui",
                "radial labels import failed",
                metadata: ["path": url.path, "error": error.localizedDescription]
            )
            let alert = NSAlert()
            alert.messageText = "Import Failed"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    @objc private func exportJSONPressed() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "radial-overlay.json"
        panel.prompt = "Export"
        panel.message = "Save the current radial overlay labels as JSON"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(currentLabels)
            try data.write(to: url, options: .atomic)
            AppLogger.shared.log("ui", "radial labels exported", metadata: ["path": url.path])
        } catch {
            AppLogger.shared.log(
                "ui",
                "radial labels export failed",
                metadata: ["path": url.path, "error": error.localizedDescription]
            )
            let alert = NSAlert()
            alert.messageText = "Export Failed"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    private func currentRadialLabels() -> RadialLabels {
        var labels = currentLabels
        for row in radialRows {
            let entry = RadialEntry(
                shortLabel: row.shortLabelField.stringValue,
                content: row.contentField.stringValue
            )
            switch row.button {
            case .ringUp:    labels.up = entry
            case .ringDown:  labels.down = entry
            case .ringLeft:  labels.left = entry
            case .ringRight: labels.right = entry
            default: break
            }
        }
        labels.pressReturnAfterPaste = (pressReturnCheckbox.state == .on)
        return labels
    }

    private struct RadialRow {
        let button: RemoteButton
        let container: HoverTrackingRow
        let shortLabelField: NSTextField
        let contentField: NSTextField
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

    // MARK: - Helpers

    private func makeSectionHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .labelColor
        return label
    }

    private func makeHint(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.maximumNumberOfLines = 4
        return label
    }

    private func makeDivider() -> NSBox {
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        return divider
    }
}

extension RadialOverlayPlaygroundViewController: NSTextFieldDelegate {
    /// Live-update the preview overlay on every keystroke while a radial
    /// label field is being edited. Intentionally does NOT fire
    /// onRadialLabelsChanged — that callback persists to disk via
    /// ConfigurationStore and should only run once at end-of-edit.
    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField,
              radialRows.contains(where: { $0.shortLabelField == field || $0.contentField == field })
        else { return }
        let labels = currentRadialLabels()
        currentLabels = labels
        overlayView.labels = labels
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        let labels = currentRadialLabels()
        currentLabels = labels
        overlayView.labels = labels
        onRadialLabelsChanged?(labels)
        if let field = obj.object as? NSTextField,
           radialRows.contains(where: { $0.shortLabelField == field || $0.contentField == field }) {
            setExternalPreviewHighlight(nil)
        }
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if let row = radialRows.first(where: { $0.shortLabelField == field || $0.contentField == field }) {
            setExternalPreviewHighlight(row.button)
        }
    }
}

/// NSView subclass that tracks mouse entered/exited for radial row hover
/// preview. Fires `onHoverChanged(button, isInside)`.
@MainActor
final class HoverTrackingRow: NSView {
    let button: RemoteButton
    var onHoverChanged: ((RemoteButton, Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    init(button: RemoteButton) {
        self.button = button
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 4
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.selectedControlColor.withAlphaComponent(0.15).cgColor
        onHoverChanged?(button, true)
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
        onHoverChanged?(button, false)
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
