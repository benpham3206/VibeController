import AppKit

@MainActor
final class ConfigurationPanelViewController: NSViewController {

    // Child panel VCs
    let buttonsPanel = ButtonsMappingPanelViewController()
    let trackpadPanel = TrackpadPanelViewController()
    let permissionsPanel = PermissionsPanelViewController()
    let bluetoothPanel = BluetoothPanelViewController()
    let overlayPreviewPanel = RadialOverlayPlaygroundViewController()
    /// Installed by the app delegate once the override provider and paste
    /// sink are available. Nil until then - if a user selects .developer
    /// before install, the section shows a placeholder "not available" panel.
    var debugPanel: DebugPanelViewController?
    private let developerPlaceholderPanel = DebugPlaceholderViewController()

    private let titleLabel = NSTextField(labelWithString: "Buttons")
    private let subtitleLabel = NSTextField(labelWithString: "Assign actions to each remote button")
    private let resetButton = NSButton(title: "Reset to Defaults", target: nil, action: nil)
    private let exportButton = NSButton(title: "Export Config", target: nil, action: nil)

    private let headerView = NSView()
    private let footerView = NSView()
    private let contentContainerView = NSView()

    private var currentChild: NSViewController?

    var onResetToDefaults: (() -> Void)?
    var onExportConfig: (() -> Void)?

    override func loadView() {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        setupHeader()
        setupFooter()
        setupContent()

        container.addSubview(headerView)
        container.addSubview(contentContainerView)
        container.addSubview(footerView)

        NSLayoutConstraint.activate([
            headerView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            headerView.topAnchor.constraint(equalTo: container.topAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 64),

            contentContainerView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            contentContainerView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            contentContainerView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            contentContainerView.bottomAnchor.constraint(equalTo: footerView.topAnchor),

            footerView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            footerView.heightAnchor.constraint(equalToConstant: 52)
        ])

        view = container
    }

    private func setupHeader() {
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.wantsLayer = true

        titleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        headerView.addSubview(titleLabel)
        headerView.addSubview(subtitleLabel)
        headerView.addSubview(divider)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            titleLabel.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 14),

            subtitleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),

            divider.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: headerView.bottomAnchor)
        ])
    }

    private func setupFooter() {
        footerView.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        resetButton.target = self
        resetButton.action = #selector(resetTapped)
        resetButton.bezelStyle = .rounded
        resetButton.controlSize = .regular
        resetButton.translatesAutoresizingMaskIntoConstraints = false

        exportButton.target = self
        exportButton.action = #selector(exportTapped)
        exportButton.bezelStyle = .rounded
        exportButton.controlSize = .regular
        exportButton.translatesAutoresizingMaskIntoConstraints = false

        footerView.addSubview(divider)
        footerView.addSubview(resetButton)
        footerView.addSubview(exportButton)

        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: footerView.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: footerView.trailingAnchor),
            divider.topAnchor.constraint(equalTo: footerView.topAnchor),

            exportButton.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -16),
            exportButton.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),

            resetButton.trailingAnchor.constraint(equalTo: exportButton.leadingAnchor, constant: -8),
            resetButton.centerYAnchor.constraint(equalTo: footerView.centerYAnchor)
        ])
    }

    private func setupContent() {
        contentContainerView.translatesAutoresizingMaskIntoConstraints = false
        showPanel(buttonsPanel, animated: false)
    }

    // MARK: - Section Switching

    func showSection(_ section: SettingsSection) {
        let titleText: String
        let subtitleText: String
        let targetVC: NSViewController

        switch section {
        case .buttons:
            titleText = "Buttons"
            subtitleText = section.sectionDescription
            targetVC = buttonsPanel
        case .trackpad:
            titleText = "Trackpad"
            subtitleText = section.sectionDescription
            targetVC = trackpadPanel
        case .permissions:
            titleText = "Permissions"
            subtitleText = section.sectionDescription
            targetVC = permissionsPanel
            // Navigating to Permissions should always show the live AX trust
            // state. Without this the badge stays whatever the app delegate
            // pushed last (stale after the user flips the toggle in System
            // Settings).
            permissionsPanel.refreshTrustStatus()
        case .bluetooth:
            titleText = "Bluetooth"
            subtitleText = section.sectionDescription
            targetVC = bluetoothPanel
        case .radialOverlay:
            titleText = "Radial Overlay"
            subtitleText = section.sectionDescription
            targetVC = overlayPreviewPanel
        case .developer:
            titleText = "Developer"
            subtitleText = section.sectionDescription
            targetVC = debugPanel ?? developerPlaceholderPanel
        }

        titleLabel.stringValue = titleText
        subtitleLabel.stringValue = subtitleText

        guard targetVC !== currentChild else { return }
        showPanel(targetVC, animated: true)
    }

    private func showPanel(_ vc: NSViewController, animated: Bool) {
        let old = currentChild
        currentChild = vc

        if animated, let old {
            // Manually animate alpha rather than using NSViewController.transition,
            // which places the incoming view in the parent VC's view instead of contentContainerView.
            old.view.removeFromSuperview()
            old.removeFromParent()
            addChild(vc)
            vc.view.translatesAutoresizingMaskIntoConstraints = false
            vc.view.alphaValue = 0
            contentContainerView.addSubview(vc.view)
            NSLayoutConstraint.activate([
                vc.view.leadingAnchor.constraint(equalTo: contentContainerView.leadingAnchor),
                vc.view.trailingAnchor.constraint(equalTo: contentContainerView.trailingAnchor),
                vc.view.topAnchor.constraint(equalTo: contentContainerView.topAnchor),
                vc.view.bottomAnchor.constraint(equalTo: contentContainerView.bottomAnchor)
            ])
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                vc.view.animator().alphaValue = 1
            }
        } else {
            old?.view.removeFromSuperview()
            old?.removeFromParent()
            addChild(vc)
            vc.view.translatesAutoresizingMaskIntoConstraints = false
            contentContainerView.addSubview(vc.view)
            NSLayoutConstraint.activate([
                vc.view.leadingAnchor.constraint(equalTo: contentContainerView.leadingAnchor),
                vc.view.trailingAnchor.constraint(equalTo: contentContainerView.trailingAnchor),
                vc.view.topAnchor.constraint(equalTo: contentContainerView.topAnchor),
                vc.view.bottomAnchor.constraint(equalTo: contentContainerView.bottomAnchor)
            ])
        }
    }

    // MARK: - Actions

    @objc private func resetTapped() {
        onResetToDefaults?()
    }

    @objc private func exportTapped() {
        onExportConfig?()
    }
}

/// Shown when the Developer section is selected before the app delegate has
/// installed the real `DebugPanelViewController`. Should never be visible in
/// the shipping app.
@MainActor
private final class DebugPlaceholderViewController: NSViewController {
    override func loadView() {
        let label = NSTextField(labelWithString: "Developer panel not installed.")
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 20)
        ])
        view = container
    }
}
