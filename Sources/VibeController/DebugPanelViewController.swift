import AppKit
import ApplicationServices

/// Developer sidebar panel. Drives the automated verification harness for the
/// dynamic radial labels feature with zero Siri Remote involvement.
///
/// Section A: write/clear the `~/.vibecontroller/radial_labels.json` override
/// Section B: manually simulate overlay spawn + direction selection + dismiss
/// Section C: automated end-to-end loops that write override -> show paste
///            sink -> spawn overlay -> select direction -> assert against the
///            paste sink's change log.
@MainActor
final class DebugPanelViewController: NSViewController {

    // MARK: - Dependencies

    private let overrideProvider: RadialLabelsOverrideProvider
    private let pasteSink: PasteSinkWindow
    private let spawnOverlayAtCursor: () -> Void
    private let selectDirection: (RemoteButton) -> Void
    private let simulateCenterClick: () -> Void
    private let dismissOverlay: () -> Void
    private let requestAccessibility: () -> Void

    // MARK: - Section A views

    private let overrideStatusLabel = NSTextField(labelWithString: "")
    private var overrideStatusObserverInstalled = false

    // MARK: - Section C views

    private let resultTextView = NSTextView()
    private let resultScroll = NSScrollView()
    private let resultBadge = NSTextField(labelWithString: "Idle")
    private var isRunLoopBusy = false

    // MARK: - Init

    init(
        overrideProvider: RadialLabelsOverrideProvider,
        pasteSink: PasteSinkWindow,
        spawnOverlayAtCursor: @escaping () -> Void,
        selectDirection: @escaping (RemoteButton) -> Void,
        simulateCenterClick: @escaping () -> Void,
        dismissOverlay: @escaping () -> Void,
        requestAccessibility: @escaping () -> Void
    ) {
        self.overrideProvider = overrideProvider
        self.pasteSink = pasteSink
        self.spawnOverlayAtCursor = spawnOverlayAtCursor
        self.selectDirection = selectDirection
        self.simulateCenterClick = simulateCenterClick
        self.dismissOverlay = dismissOverlay
        self.requestAccessibility = requestAccessibility
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - View

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(makeSectionA())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeSectionB())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeSectionC())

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
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor)
        ])

        view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installOverrideObserverIfNeeded()
        refreshOverrideStatus()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        installOverrideObserverIfNeeded()
        refreshOverrideStatus()
    }

    // MARK: - Section builders

    private func makeSectionA() -> NSView {
        let title = makeSectionTitle("A. JSON override controls")
        let hint = makeHint("Writes to ~/.vibecontroller/radial_labels.json. The coordinator and settings preview live-watch the file.")

        let writeOnBtn  = makeButton("Write sample (press-return ON)",  #selector(writeSampleOn))
        let writeOffBtn = makeButton("Write sample (press-return OFF)", #selector(writeSampleOff))
        let deleteBtn   = makeButton("Delete override",                  #selector(deleteOverride))

        let row = NSStackView(views: [writeOnBtn, writeOffBtn, deleteBtn])
        row.orientation = .horizontal
        row.spacing = 8

        overrideStatusLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        overrideStatusLabel.textColor = .secondaryLabelColor
        overrideStatusLabel.lineBreakMode = .byWordWrapping
        overrideStatusLabel.maximumNumberOfLines = 0
        overrideStatusLabel.preferredMaxLayoutWidth = 640

        let stack = NSStackView(views: [title, hint, row, overrideStatusLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        return stack
    }

    private func makeSectionB() -> NSView {
        let title = makeSectionTitle("B. Manual simulation")
        let hint = makeHint("Drives the overlay from the app. Useful as a smoke test before running the full loop.")

        let spawnBtn = makeButton("Spawn overlay at cursor", #selector(spawnOverlay))
        let dismissBtn = makeButton("Dismiss overlay", #selector(dismissOverlayTapped))
        let row1 = NSStackView(views: [spawnBtn, dismissBtn])
        row1.orientation = .horizontal
        row1.spacing = 8

        let upBtn    = makeButton("Ring up",    #selector(simulateRingUp))
        let downBtn  = makeButton("Ring down",  #selector(simulateRingDown))
        let leftBtn  = makeButton("Ring left",  #selector(simulateRingLeft))
        let rightBtn = makeButton("Ring right", #selector(simulateRingRight))
        let centerBtn = makeButton("Center click", #selector(simulateCenter))
        let row2 = NSStackView(views: [upBtn, downBtn, leftBtn, rightBtn, centerBtn])
        row2.orientation = .horizontal
        row2.spacing = 8

        let stack = NSStackView(views: [title, hint, row1, row2])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        return stack
    }

    private func makeSectionC() -> NSView {
        let title = makeSectionTitle("C. Automated end-to-end")
        let hint = makeHint("Writes the override, shows the paste sink, spawns the overlay, selects a direction, then asserts the captured text and change-notification log. Verifies the full path without the Siri Remote.")

        let runLoopBtn   = makeButton("Run full loop (up, press-return ON)", #selector(runFullLoop))
        let runAllDirsBtn = makeButton("Run all four directions",             #selector(runAllDirections))
        let runSuiteBtn   = makeButton("Run full suite (8 assertions)",        #selector(runFullSuite))
        let row = NSStackView(views: [runLoopBtn, runAllDirsBtn, runSuiteBtn])
        row.orientation = .horizontal
        row.spacing = 8

        resultBadge.font = .systemFont(ofSize: 12, weight: .semibold)
        resultBadge.textColor = .secondaryLabelColor

        resultTextView.isEditable = false
        resultTextView.isSelectable = true
        resultTextView.drawsBackground = true
        resultTextView.backgroundColor = .textBackgroundColor
        resultTextView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        resultTextView.textContainerInset = NSSize(width: 6, height: 6)
        resultTextView.autoresizingMask = [.width]

        resultScroll.hasVerticalScroller = true
        resultScroll.autohidesScrollers = true
        resultScroll.borderType = .bezelBorder
        resultScroll.translatesAutoresizingMaskIntoConstraints = false
        resultScroll.documentView = resultTextView

        NSLayoutConstraint.activate([
            resultScroll.heightAnchor.constraint(equalToConstant: 220),
            resultScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 640)
        ])

        let stack = NSStackView(views: [title, hint, row, resultBadge, resultScroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        return stack
    }

    // MARK: - Section A actions

    @objc private func writeSampleOn() {
        writeSample(pressReturn: true)
    }

    @objc private func writeSampleOff() {
        writeSample(pressReturn: false)
    }

    @objc private func deleteOverride() {
        _ = overrideProvider.clearOverride()
        refreshOverrideStatus()
    }

    private func writeSample(pressReturn: Bool) {
        let override = RadialLabelsOverrideProvider.Override(
            labels: RadialLabels(
                up:    RadialEntry(shortLabel: "Sample Up",    content: "sample up content"),
                down:  RadialEntry(shortLabel: "Sample Down",  content: "sample down content"),
                left:  RadialEntry(shortLabel: "Sample Left",  content: "sample left content"),
                right: RadialEntry(shortLabel: "Sample Right", content: "sample right content"),
                pressReturnAfterPaste: pressReturn
            ),
            updatedAt: Date(),
            source: "debug-panel-sample",
            sessionId: nil,
            cwd: nil,
            pressReturnExplicit: pressReturn
        )
        _ = overrideProvider.writeOverride(override)
        refreshOverrideStatus()
    }

    private func installOverrideObserverIfNeeded() {
        guard !overrideStatusObserverInstalled else { return }
        let existing = overrideProvider.onOverrideChanged
        overrideProvider.onOverrideChanged = { [weak self] in
            existing?()
            self?.refreshOverrideStatus()
        }
        overrideStatusObserverInstalled = true
    }

    private func refreshOverrideStatus() {
        if let override = overrideProvider.currentOverride(inheritedPressReturn: true) {
            let pr = override.labels.pressReturnAfterPaste ? "ON" : "OFF"
            let session = override.sessionId ?? "-"
            let cwd = override.cwd ?? "-"
            overrideStatusLabel.stringValue = """
            override PRESENT
              source: \(override.source)
              pressReturn: \(pr)  session: \(session)  cwd: \(cwd)
              up:    \(override.labels.up.shortLabel)
              down:  \(override.labels.down.shortLabel)
              left:  \(override.labels.left.shortLabel)
              right: \(override.labels.right.shortLabel)
            """
            overrideStatusLabel.textColor = .labelColor
        } else {
            overrideStatusLabel.stringValue = "override ABSENT (manual config in effect)"
            overrideStatusLabel.textColor = .secondaryLabelColor
        }
    }

    // MARK: - Section B actions

    @objc private func spawnOverlay() { spawnOverlayAtCursor() }
    @objc private func dismissOverlayTapped() { dismissOverlay() }
    @objc private func simulateRingUp()    { selectDirection(.ringUp) }
    @objc private func simulateRingDown()  { selectDirection(.ringDown) }
    @objc private func simulateRingLeft()  { selectDirection(.ringLeft) }
    @objc private func simulateRingRight() { selectDirection(.ringRight) }
    @objc private func simulateCenter()    { simulateCenterClick() }

    // MARK: - Section C actions

    @objc private func runFullLoop() {
        Task { @MainActor in
            await runLoops([(button: RemoteButton.ringUp, pressReturn: true)])
        }
    }

    @objc private func runAllDirections() {
        Task { @MainActor in
            let dirs: [RemoteButton] = [.ringUp, .ringDown, .ringLeft, .ringRight]
            await runLoops(dirs.map { (button: $0, pressReturn: true) })
        }
    }

    @objc private func runFullSuite() {
        Task { @MainActor in
            await runFullSuiteAsync()
        }
    }

    /// Runs the full 8-assertion suite. Exposed for the app delegate's
    /// auto-run harness debug hook.
    func runFullSuiteAsync() async {
        let dirs: [RemoteButton] = [.ringUp, .ringDown, .ringLeft, .ringRight]
        var cases: [(button: RemoteButton, pressReturn: Bool)] = []
        for pr in [true, false] {
            for d in dirs { cases.append((button: d, pressReturn: pr)) }
        }
        await runLoops(cases)
    }

    /// Dumps the contents of the result text view. Used by the auto-run
    /// harness to log results to the app log without a user watching the UI.
    func currentResultsText() -> String {
        resultTextView.string
    }

    func currentBadgeText() -> String {
        resultBadge.stringValue
    }

    private func runLoops(_ cases: [(button: RemoteButton, pressReturn: Bool)]) async {
        guard !isRunLoopBusy else { return }
        isRunLoopBusy = true
        defer { isRunLoopBusy = false }

        clearResults()
        appendResult("starting \(cases.count) assertion(s)\n")
        setBadge(text: "Running...", color: .secondaryLabelColor)

        guard AXIsProcessTrusted() else {
            appendResult("x Accessibility permission not granted. Paste simulation requires AX trust.\n")
            appendResult("Click 'Grant Accessibility' in the Permissions panel and retry.\n")
            setBadge(text: "Blocked: AX not trusted", color: .systemRed)
            requestAccessibility()
            return
        }

        var passed = 0
        var failed = 0

        for (index, testCase) in cases.enumerated() {
            let caseLabel = "[\(index + 1)/\(cases.count)] dir=\(testCase.button.rawValue) pressReturn=\(testCase.pressReturn ? "ON" : "OFF")"
            appendResult("\(caseLabel)\n")

            let result = await runSingleAssertion(button: testCase.button, pressReturn: testCase.pressReturn)
            switch result {
            case .passed(let captured, let log):
                passed += 1
                appendResult("  v passed. captured=\(quote(captured)) changeLog=\(log.count)\n")
            case .failed(let reason, let captured, let log):
                failed += 1
                appendResult("  x failed: \(reason)\n")
                appendResult("    captured=\(quote(captured))\n")
                appendResult("    changeLog (\(log.count) entries):\n")
                for (i, entry) in log.enumerated() {
                    appendResult("      [\(i)] \(quote(entry.snapshot))\n")
                }
            }
        }

        if failed == 0 {
            setBadge(text: "v \(passed)/\(cases.count) passed", color: .systemGreen)
            pasteSink.hide()
        } else {
            setBadge(text: "x \(failed) failed, \(passed) passed", color: .systemRed)
            // Leave the paste sink visible on failure so the raw text is
            // inspectable by the user.
        }
    }

    private enum AssertionResult {
        case passed(captured: String, log: [PasteSinkWindow.ChangeEntry])
        case failed(reason: String, captured: String, log: [PasteSinkWindow.ChangeEntry])
    }

    private func runSingleAssertion(button: RemoteButton, pressReturn: Bool) async -> AssertionResult {
        // 1. Prime override with a sentinel UUID so we can prove the override
        //    path fired and we're not just reading stale manual labels.
        let sentinel = UUID().uuidString
        let entries = [
            RemoteButton.ringUp,
            RemoteButton.ringDown,
            RemoteButton.ringLeft,
            RemoteButton.ringRight
        ]
        var labelsDict: [RemoteButton: RadialEntry] = [:]
        for b in entries {
            labelsDict[b] = RadialEntry(
                shortLabel: "harness-\(b.rawValue)",
                content: "harness \(b.rawValue) \(sentinel)"
            )
        }
        let labels = RadialLabels(
            up: labelsDict[.ringUp]!,
            down: labelsDict[.ringDown]!,
            left: labelsDict[.ringLeft]!,
            right: labelsDict[.ringRight]!,
            pressReturnAfterPaste: pressReturn
        )
        let override = RadialLabelsOverrideProvider.Override(
            labels: labels,
            updatedAt: Date(),
            source: "debug-harness",
            sessionId: nil,
            cwd: nil,
            pressReturnExplicit: pressReturn
        )
        guard overrideProvider.writeOverride(override) else {
            return .failed(reason: "failed to write override JSON", captured: "", log: [])
        }

        // 2. Wait for the file-watcher to debounce + re-read.
        try? await Task.sleep(nanoseconds: 200_000_000)

        // 3. Focus the paste sink and arm its change log.
        pasteSink.resetAndShow()
        try? await Task.sleep(nanoseconds: 100_000_000)

        // 4. Spawn the overlay at the cursor. It should read the override we
        //    just wrote via the coordinator's effectiveRadialLabels().
        spawnOverlayAtCursor()
        try? await Task.sleep(nanoseconds: 100_000_000)

        // 5. Fire the selection. The overlay's selectDirection walks the
        //    dispatcher, which sends the paste (and optional Return) to the
        //    focused window - which should still be the paste sink because
        //    we brought it key just above.
        selectDirection(button)

        // 6. Wait out paste CGEvent + optional Return round-trip.
        try? await Task.sleep(nanoseconds: 500_000_000)

        // 7. Read results.
        let captured = pasteSink.capturedText()
        let log = pasteSink.changeLog()
        let expectedContent = "harness \(button.rawValue) \(sentinel)"

        guard captured.contains(sentinel) else {
            return .failed(reason: "captured text missing sentinel; override not honored?", captured: captured, log: log)
        }
        guard captured.contains(expectedContent) else {
            return .failed(reason: "captured text missing expected content for \(button.rawValue)", captured: captured, log: log)
        }

        if pressReturn {
            guard log.count == 2 else {
                return .failed(reason: "expected 2 change notifications (paste + return) but got \(log.count)", captured: captured, log: log)
            }
            guard let last = log.last, last.snapshot.hasSuffix("\n") else {
                return .failed(reason: "final snapshot does not end with trailing newline", captured: captured, log: log)
            }
            let firstSnap = log[0].snapshot
            let secondSnap = log[1].snapshot
            guard secondSnap == firstSnap + "\n" else {
                return .failed(reason: "second snapshot is not first + single newline", captured: captured, log: log)
            }
        } else {
            guard log.count == 1 else {
                return .failed(reason: "expected 1 change notification (paste only) but got \(log.count)", captured: captured, log: log)
            }
            if captured.hasSuffix("\n") {
                return .failed(reason: "captured text ends with newline but pressReturn was OFF", captured: captured, log: log)
            }
        }

        return .passed(captured: captured, log: log)
    }

    // MARK: - Result rendering

    private func clearResults() {
        resultTextView.string = ""
    }

    private func appendResult(_ text: String) {
        resultTextView.textStorage?.append(NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor.labelColor
            ]
        ))
        resultTextView.scrollToEndOfDocument(nil)
    }

    private func setBadge(text: String, color: NSColor) {
        resultBadge.stringValue = text
        resultBadge.textColor = color
    }

    private func quote(_ s: String) -> String {
        let trimmed = s.count > 80 ? String(s.prefix(80)) + "..." : s
        return "\"\(trimmed.replacingOccurrences(of: "\n", with: "\\n"))\""
    }

    // MARK: - View builders

    private func makeSectionTitle(_ text: String) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor
        return label
    }

    private func makeHint(_ text: String) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 640
        return label
    }

    private func makeDivider() -> NSView {
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(greaterThanOrEqualToConstant: 400).isActive = true
        return divider
    }

    private func makeButton(_ title: String, _ action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.bezelStyle = .rounded
        btn.controlSize = .regular
        return btn
    }
}

/// Private flipped view for the scroll document so short content pins to the
/// top of the clip view instead of drifting to the bottom in non-flipped
/// AppKit coordinate space. Mirrors the pattern used by
/// RadialOverlayPlaygroundViewController and TrackpadPanelViewController.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
