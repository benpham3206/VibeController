import AppKit

@MainActor
final class SettingsWindowController: NSWindowController {

    // MARK: - Callbacks (identical signatures to RemoteDashboardController)

    var onCursorMultiplierChanged: ((Double) -> Void)?
    var onScrollScaleChanged: ((Double) -> Void)?
    var onLongPressDurationChanged: ((Double) -> Void)?
    var onRingBehaviorChanged: ((RingBehavior) -> Void)?
    var onSaveButtonMapping: ((RemoteButton, ButtonPressType, ButtonActionKind, String) -> Void)?
    var onClearButtonMapping: ((RemoteButton, ButtonPressType) -> Void)?
    var onRequestAccessibilityAccess: (() -> Void)?
    var onScanBluetooth: (() -> Void)?
    var onResetToDefaults: (() -> Void)?
    var onRadialLabelsChanged: ((RadialLabels) -> Void)?
    var onRadialOverlaySizeChanged: ((CGFloat) -> Void)?
    var onSpawnRealOverlay: (() -> Void)?

    // MARK: - Child VCs

    private let sidebarVC = SidebarViewController()
    private let diagramVC = RemoteDiagramViewController()
    private let configPanelVC = ConfigurationPanelViewController()

    private var splitVC: NSSplitViewController!

    // MARK: - Init

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "VibeController"
        window.minSize = NSSize(width: 860, height: 560)
        window.isRestorable = false
        window.center()
        super.init(window: window)
        setupSplitView()
        wireCallbacks()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Setup

    private func setupSplitView() {
        splitVC = NSSplitViewController()
        splitVC.splitView.isVertical = true
        splitVC.splitView.dividerStyle = .thin

        // Sidebar - 190px locked
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = 190
        sidebarItem.maximumThickness = 190
        sidebarItem.canCollapse = false
        splitVC.addSplitViewItem(sidebarItem)

        // Diagram - 200px locked
        let diagramItem = NSSplitViewItem(viewController: diagramVC)
        diagramItem.minimumThickness = 200
        diagramItem.maximumThickness = 200
        diagramItem.canCollapse = false
        splitVC.addSplitViewItem(diagramItem)

        // Config panel - flexible
        let configItem = NSSplitViewItem(viewController: configPanelVC)
        configItem.minimumThickness = 320
        configItem.canCollapse = false
        splitVC.addSplitViewItem(configItem)

        window?.contentViewController = splitVC
    }

    private func wireCallbacks() {
        // Sidebar: section selection
        sidebarVC.onSectionSelected = { [weak self] section in
            self?.configPanelVC.showSection(section)
        }

        // Diagram: button tapped -> select in table + highlight diagram
        diagramVC.onButtonSelected = { [weak self] button in
            guard let self else { return }
            self.configPanelVC.buttonsPanel.selectRow(for: button)
            self.diagramVC.setSelectedButton(button)
            // Ensure buttons section is shown
            self.sidebarVC.selectSection(.buttons)
            self.configPanelVC.showSection(.buttons)
        }

        // Buttons panel: row clicked -> highlight diagram
        configPanelVC.buttonsPanel.onButtonSelected = { [weak self] button in
            self?.diagramVC.setSelectedButton(button)
        }

        // Buttons panel: mapping saved
        configPanelVC.buttonsPanel.onSaveButtonMapping = { [weak self] button, pressType, actionKind, rawShortcut in
            self?.onSaveButtonMapping?(button, pressType, actionKind, rawShortcut)
        }

        // Trackpad panel callbacks
        configPanelVC.trackpadPanel.onCursorMultiplierChanged = { [weak self] multiplier in
            self?.onCursorMultiplierChanged?(multiplier)
        }
        configPanelVC.trackpadPanel.onScrollScaleChanged = { [weak self] scale in
            self?.onScrollScaleChanged?(scale)
        }
        configPanelVC.trackpadPanel.onLongPressDurationChanged = { [weak self] duration in
            self?.onLongPressDurationChanged?(duration)
        }
        configPanelVC.trackpadPanel.onRingBehaviorChanged = { [weak self] behavior in
            self?.onRingBehaviorChanged?(behavior)
        }

        // Permissions panel
        configPanelVC.permissionsPanel.onRequestAccessibilityAccess = { [weak self] in
            self?.onRequestAccessibilityAccess?()
        }

        // Bluetooth panel
        configPanelVC.bluetoothPanel.onScanRequested = { [weak self] in
            self?.onScanBluetooth?()
        }

        // Radial labels - edited directly in the Radial Overlay section.
        configPanelVC.overlayPreviewPanel.onRadialLabelsChanged = { [weak self] labels in
            self?.onRadialLabelsChanged?(labels)
        }

        // Radial overlay size - edited directly in the Radial Overlay section.
        configPanelVC.overlayPreviewPanel.onRadialOverlaySizeChanged = { [weak self] size in
            self?.onRadialOverlaySizeChanged?(size)
        }

        // Spawn real floating overlay from playground
        configPanelVC.overlayPreviewPanel.onSpawnRealOverlay = { [weak self] in
            self?.onSpawnRealOverlay?()
        }

        // Config panel footer
        configPanelVC.onResetToDefaults = { [weak self] in
            self?.onResetToDefaults?()
        }
    }

    // MARK: - Public Update API

    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func selectSection(_ section: SettingsSection) {
        sidebarVC.selectSection(section)
        configPanelVC.showSection(section)
    }

    /// Installed by the app delegate once the override provider and paste
    /// sink are available. The Developer sidebar section routes to this VC.
    func installDebugPanel(_ panel: DebugPanelViewController) {
        configPanelVC.debugPanel = panel
    }

    func updateConnection(_ isConnected: Bool) {
        sidebarVC.updateConnectionStatus(connected: isConnected)
    }

    func updateAccessibilityStatus(_ isTrusted: Bool) {
        configPanelVC.permissionsPanel.updateAccessibilityStatus(isTrusted)
    }

    func updateBluetoothDevices(_ devices: [BluetoothRemoteDevice]) {
        configPanelVC.bluetoothPanel.updateDevices(devices, scanning: false)
    }

    func updateBluetoothDevices(_ devices: [BluetoothRemoteDevice], scanning: Bool) {
        configPanelVC.bluetoothPanel.updateDevices(devices, scanning: scanning)
    }

    func updateButtonState(_ button: RemoteButton, pressed: Bool) {
        diagramVC.setButtonPressed(button, pressed: pressed)
    }

    func updateCursorMultiplier(_ multiplier: Double) {
        configPanelVC.trackpadPanel.updateCursorMultiplier(multiplier)
    }

    func updateScrollScale(_ scale: Double) {
        configPanelVC.trackpadPanel.updateScrollScale(scale)
    }

    func updateLongPressDuration(_ duration: Double) {
        configPanelVC.trackpadPanel.updateLongPressDuration(duration)
    }

    func updateRingBehavior(_ behavior: RingBehavior) {
        configPanelVC.trackpadPanel.updateRingBehavior(behavior)
    }

    func updateMappings(shortMappings: [RemoteButton: ButtonMapping], longMappings: [RemoteButton: ButtonMapping]) {
        configPanelVC.buttonsPanel.updateMappings(shortMappings: shortMappings, longMappings: longMappings)
    }

    func updateRadialLabels(_ labels: RadialLabels) {
        configPanelVC.overlayPreviewPanel.updateRadialLabels(labels)
    }

    func updateRadialOverlaySize(_ size: CGFloat) {
        configPanelVC.overlayPreviewPanel.updateRadialOverlaySize(size)
    }

    /// Inject the override provider into the playground preview so it can
    /// display the source of the live labels and expose a revert action.
    func configureRadialOverlayOverrideProvider(_ provider: RadialLabelsOverrideProvider) {
        configPanelVC.overlayPreviewPanel.configure(overrideProvider: provider)
    }

    /// Push the coordinator's manual labels to the playground so it can
    /// cache them for the "revert to manual" path.
    func updateManualRadialLabels(_ labels: RadialLabels) {
        configPanelVC.overlayPreviewPanel.updateManualLabels(labels)
    }

    // Stub methods for status updates not yet wired to panels
    func updateBLEProbe(_ status: String) {}
    func updateTrackpad(_ description: String?) {}
    func updateTouch(_ description: String) {}
    func updateButton(_ description: String) {}
}
