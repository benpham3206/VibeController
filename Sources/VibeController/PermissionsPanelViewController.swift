import AppKit
import ApplicationServices

@MainActor
final class PermissionsPanelViewController: NSViewController {

    var onRequestAccessibilityAccess: (() -> Void)?

    private let statusBadge = PermissionBadgeView()
    private let grantButton = NSButton(title: "Grant Access", target: nil, action: nil)

    override func loadView() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(makeAccessibilityRow())
        stack.addArrangedSubview(makeDivider())
        stack.addArrangedSubview(makeInfoSection())

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 20)
        ])

        view = container
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // Re-check trust state every time the panel becomes visible. Belt-
        // and-braces with the explicit refreshTrustStatus() call in the
        // configuration panel's showSection — this covers cases where the
        // parent uses NSViewController's managed transitions.
        refreshTrustStatus()
    }

    // MARK: - Update

    func updateAccessibilityStatus(_ isTrusted: Bool) {
        statusBadge.setGranted(isTrusted)
        grantButton.isEnabled = !isTrusted
    }

    /// Hit the live AX API and update the UI. Called when the panel becomes
    /// visible so the badge reflects the current state, not the last
    /// app-delegate push. Public so `ConfigurationPanelViewController` can
    /// call it explicitly during its manual section-switch flow.
    func refreshTrustStatus() {
        updateAccessibilityStatus(AXIsProcessTrusted())
    }

    // MARK: - Actions

    @objc private func grantAccessTapped() {
        onRequestAccessibilityAccess?()
    }

    // MARK: - View Builders

    private func makeAccessibilityRow() -> NSView {
        let titleLabel = NSTextField(labelWithString: "Accessibility")
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)

        grantButton.target = self
        grantButton.action = #selector(grantAccessTapped)
        grantButton.bezelStyle = .rounded
        grantButton.controlSize = .regular

        let hint = makeHint("Required for simulating mouse clicks, keyboard input, and system actions in response to remote button presses.")

        let badgeAndButton = NSStackView(views: [statusBadge, grantButton])
        badgeAndButton.orientation = .horizontal
        badgeAndButton.alignment = .centerY
        badgeAndButton.spacing = 10

        // Layout: title -> hint -> badge+button (context before action)
        let stack = NSStackView(views: [titleLabel, hint, badgeAndButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8

        updateAccessibilityStatus(false)
        return stack
    }

    private func makeInfoSection() -> NSView {
        let titleLabel = NSTextField(labelWithString: "About Accessibility Access")
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)

        let body = makeHint("This app uses macOS Accessibility APIs to control your Mac with the Apple TV remote. Without this permission, button actions like left click, right click, keyboard shortcuts, and Mission Control will not function.\n\nGo to System Settings > Privacy & Security > Accessibility to manage this permission.")
        body.maximumNumberOfLines = 10

        let stack = NSStackView(views: [titleLabel, body])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        return stack
    }

    private func makeHint(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.maximumNumberOfLines = 10
        return label
    }

    private func makeDivider() -> NSView {
        let v = NSBox()
        v.boxType = .separator
        v.translatesAutoresizingMaskIntoConstraints = false
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return v
    }
}

// MARK: - PermissionBadgeView

@MainActor
private final class PermissionBadgeView: NSView {

    private let label = NSTextField(labelWithString: "")
    private var granted = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func setGranted(_ isGranted: Bool) {
        granted = isGranted
        label.stringValue = isGranted ? "Granted" : "Not Granted"
        label.textColor = isGranted ? .systemGreen : .systemRed
        needsDisplay = true
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        let textW = label.intrinsicContentSize.width
        return NSSize(width: textW + 20, height: 22)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        if granted {
            NSColor.systemGreen.withAlphaComponent(0.12).setFill()
            path.fill()
            NSColor.systemGreen.withAlphaComponent(0.45).setStroke()
        } else {
            NSColor.systemRed.withAlphaComponent(0.12).setFill()
            path.fill()
            NSColor.systemRed.withAlphaComponent(0.45).setStroke()
        }
        path.lineWidth = 1
        path.stroke()
    }
}
