import AppKit

@MainActor
final class TrackpadPanelViewController: NSViewController {

    var onCursorMultiplierChanged: ((Double) -> Void)?
    var onScrollScaleChanged: ((Double) -> Void)?
    var onLongPressDurationChanged: ((Double) -> Void)?
    var onRingBehaviorChanged: ((RingBehavior) -> Void)?
    var onRadialLabelsChanged: ((RadialLabels) -> Void)?

    private let ringBehaviorPopup = NSPopUpButton()
    private let cursorSlider = NSSlider(value: 1, minValue: 1, maxValue: 10, target: nil, action: nil)
    private let cursorValueLabel = NSTextField(labelWithString: "1.0x")
    private let scrollSlider = NSSlider(value: 1, minValue: 1, maxValue: 10, target: nil, action: nil)
    private let scrollValueLabel = NSTextField(labelWithString: "1.0x")
    private let longPressSlider = NSSlider(
        value: AppConfiguration.defaultLongPressDuration,
        minValue: AppConfiguration.minimumLongPressDuration,
        maxValue: AppConfiguration.maximumLongPressDuration,
        target: nil, action: nil
    )
    private let longPressValueLabel = NSTextField(labelWithString: "0.45s")

    private let radialUpField = NSTextField()
    private let radialDownField = NSTextField()
    private let radialLeftField = NSTextField()
    private let radialRightField = NSTextField()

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
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(makeRingBehaviorSection())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeSliderSection(title: "Cursor Speed",
                                                    hint: "Controls how fast the cursor moves when swiping on the trackpad.",
                                                    slider: cursorSlider,
                                                    valueLabel: cursorValueLabel,
                                                    action: #selector(cursorSliderChanged(_:)),
                                                    tickMarks: 10, allowsTickOnly: true))
        stack.addArrangedSubview(makeSliderSection(title: "Scroll Speed",
                                                    hint: "Controls scroll velocity when using two-finger swipe or ring zones.",
                                                    slider: scrollSlider,
                                                    valueLabel: scrollValueLabel,
                                                    action: #selector(scrollSliderChanged(_:)),
                                                    tickMarks: 10, allowsTickOnly: true))
        stack.addArrangedSubview(makeSliderSection(title: "Long Press Duration",
                                                    hint: "How long a button must be held before the long press action fires.",
                                                    slider: longPressSlider,
                                                    valueLabel: longPressValueLabel,
                                                    action: #selector(longPressSliderChanged(_:)),
                                                    tickMarks: 19, allowsTickOnly: false))
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeRadialLabelsSection())

        let doc = NSView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: doc.bottomAnchor, constant: -20)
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

        view = container
    }

    // MARK: - Update Methods

    func updateCursorMultiplier(_ multiplier: Double) {
        let v = multiplier.clamped(to: AppConfiguration.minimumCursorMultiplier...AppConfiguration.maximumCursorMultiplier)
        cursorSlider.doubleValue = v
        cursorValueLabel.stringValue = String(format: "%.1fx", v)
    }

    func updateScrollScale(_ scale: Double) {
        let baseCursor = Double(AppConfiguration.baseCursorScale)
        let scrollBase = 220.0
        let multiplier = (scale / scrollBase).clamped(to: 1...10)
        scrollSlider.doubleValue = multiplier
        let display = scale / baseCursor
        scrollValueLabel.stringValue = String(format: "%.1fx", display)
    }

    func updateLongPressDuration(_ duration: Double) {
        let v = duration.clamped(to: AppConfiguration.minimumLongPressDuration...AppConfiguration.maximumLongPressDuration)
        longPressSlider.doubleValue = v
        longPressValueLabel.stringValue = String(format: "%.2fs", v)
    }

    func updateRingBehavior(_ behavior: RingBehavior) {
        if let item = ringBehaviorPopup.itemArray.first(where: { ($0.representedObject as? RingBehavior) == behavior }) {
            ringBehaviorPopup.select(item)
        }
    }

    // MARK: - Actions

    @objc private func cursorSliderChanged(_ sender: NSSlider) {
        cursorValueLabel.stringValue = String(format: "%.1fx", sender.doubleValue)
        onCursorMultiplierChanged?(sender.doubleValue)
    }

    @objc private func scrollSliderChanged(_ sender: NSSlider) {
        scrollValueLabel.stringValue = String(format: "%.1fx", sender.doubleValue)
        // Convert multiplier back to raw scale value
        let rawScale = sender.doubleValue * 220.0
        onScrollScaleChanged?(rawScale)
    }

    @objc private func longPressSliderChanged(_ sender: NSSlider) {
        longPressValueLabel.stringValue = String(format: "%.2fs", sender.doubleValue)
        onLongPressDurationChanged?(sender.doubleValue)
    }

    @objc private func ringBehaviorChanged(_ sender: NSPopUpButton) {
        guard let behavior = sender.selectedItem?.representedObject as? RingBehavior else { return }
        onRingBehaviorChanged?(behavior)
    }

    // MARK: - View Builders

    private func makeRingBehaviorSection() -> NSView {
        ringBehaviorPopup.removeAllItems()
        for behavior in RingBehavior.allCases {
            ringBehaviorPopup.addItem(withTitle: behavior.title)
            ringBehaviorPopup.lastItem?.representedObject = behavior
        }
        ringBehaviorPopup.target = self
        ringBehaviorPopup.action = #selector(ringBehaviorChanged(_:))

        let hint = makeHint("Auto uses ring buttons only when the ring has active mappings. Otherwise the whole surface acts like a trackpad.")

        let titleLabel = makeSectionTitle("Ring Behavior")
        let row = NSStackView(views: [ringBehaviorPopup, hint])
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 6

        let stack = NSStackView(views: [titleLabel, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        return stack
    }

    private func makeSliderSection(title: String, hint: String, slider: NSSlider,
                                    valueLabel: NSTextField, action: Selector,
                                    tickMarks: Int, allowsTickOnly: Bool) -> NSView {
        slider.numberOfTickMarks = tickMarks
        slider.allowsTickMarkValuesOnly = allowsTickOnly
        slider.target = self
        slider.action = action
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        valueLabel.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let sliderRow = NSStackView(views: [slider, valueLabel])
        sliderRow.orientation = .horizontal
        sliderRow.alignment = .centerY
        sliderRow.spacing = 10

        let hintLabel = makeHint(hint)
        let titleLabel = makeSectionTitle(title)

        let stack = NSStackView(views: [titleLabel, sliderRow, hintLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        return stack
    }

    private func makeSectionTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        return label
    }

    private func makeHint(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.maximumNumberOfLines = 3
        return label
    }

    private func makeDivider() -> NSView {
        let v = NSBox()
        v.boxType = .separator
        v.translatesAutoresizingMaskIntoConstraints = false
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return v
    }

    private func makeRadialLabelsSection() -> NSView {
        let titleLabel = makeSectionTitle("Radial Overlay Labels")
        let hintLabel = makeHint("Text pasted when a ring direction is pressed while the radial overlay is active.")

        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 6
        grid.columnSpacing = 8

        func addRow(label: String, field: NSTextField) {
            let title = NSTextField(labelWithString: label)
            title.font = .systemFont(ofSize: 13, weight: .medium)
            field.placeholderString = "Label"
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 140).isActive = true
            field.delegate = self
            grid.addRow(with: [title, field])
        }

        addRow(label: "Up:", field: radialUpField)
        addRow(label: "Down:", field: radialDownField)
        addRow(label: "Left:", field: radialLeftField)
        addRow(label: "Right:", field: radialRightField)

        let stack = NSStackView(views: [titleLabel, grid, hintLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        return stack
    }

    func updateRadialLabels(_ labels: RadialLabels) {
        radialUpField.stringValue = labels.up
        radialDownField.stringValue = labels.down
        radialLeftField.stringValue = labels.left
        radialRightField.stringValue = labels.right
    }

    private func currentRadialLabels() -> RadialLabels {
        RadialLabels(
            up: radialUpField.stringValue,
            down: radialDownField.stringValue,
            left: radialLeftField.stringValue,
            right: radialRightField.stringValue
        )
    }
}

extension TrackpadPanelViewController: NSTextFieldDelegate {
    nonisolated func controlTextDidEndEditing(_ obj: Notification) {
        MainActor.assumeIsolated {
            onRadialLabelsChanged?(currentRadialLabels())
        }
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
