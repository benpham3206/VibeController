import AppKit
import ApplicationServices

@MainActor
final class RemoteAppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: RemoteInputCoordinator?
    private var menuBarController: MenuBarController?
    private var bluetoothScanner: BluetoothScanner?
    private var bleProbe: BLEGATTProbe?
    private var radialOverlayController: RadialOverlayController?
    private var settingsWindowController: SettingsWindowController?
    private let accessibilityPromptKey = "VibeController.lastAccessibilityPromptAt"
    private let accessibilityPromptCooldown: TimeInterval = 60 * 60 * 12

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLogger.shared.log("app", "application did finish launching", metadata: ["logFile": AppLogger.shared.logFilePath()])
        refreshAccessibilityStatus(promptIfNeeded: false)

        let configurationStore = ConfigurationStore()
        let cursorController = CursorController()
        let actionDispatcher = SystemActionDispatcher()
        let hidMonitor = HIDRemoteMonitor()
        let surfaceMonitor = RemoteSurfaceMonitor()
        let bluetoothScanner = BluetoothScanner()
        let bleProbe = BLEGATTProbe()

        let coordinator = RemoteInputCoordinator(
            configurationStore: configurationStore,
            cursorController: cursorController,
            actionDispatcher: actionDispatcher,
            hidMonitor: hidMonitor,
            surfaceMonitor: surfaceMonitor
        )

        let radialOverlayController = RadialOverlayController(actionDispatcher: actionDispatcher)
        coordinator.setRadialOverlayController(radialOverlayController)

        let menuBarController = MenuBarController(
            coordinator: coordinator,
            bluetoothScanner: bluetoothScanner,
            bleProbe: bleProbe
        )
        menuBarController.onShowDashboard = { [weak self] in
            self?.settingsWindowController?.show()
        }
        menuBarController.onRequestAccessibilityAccess = { [weak self] in
            self?.refreshAccessibilityStatus(promptIfNeeded: true, forcePrompt: true)
        }
        let settingsWindowController = SettingsWindowController()
        settingsWindowController.updateCursorMultiplier(Double(coordinator.configuration.cursorScale / AppConfiguration.baseCursorScale))
        settingsWindowController.updateScrollScale(Double(coordinator.configuration.scrollScale))
        settingsWindowController.updateLongPressDuration(coordinator.configuration.longPressDuration)
        settingsWindowController.updateRingBehavior(coordinator.configuration.ringBehavior)
        settingsWindowController.updateMappings(
            shortMappings: coordinator.configuration.buttonMappings,
            longMappings: coordinator.configuration.longPressMappings
        )
        settingsWindowController.onCursorMultiplierChanged = { multiplier in
            coordinator.updateCursorMultiplier(multiplier)
        }
        settingsWindowController.onScrollScaleChanged = { scale in
            coordinator.updateScrollScale(scale)
        }
        settingsWindowController.onLongPressDurationChanged = { duration in
            coordinator.updateLongPressDuration(duration)
        }
        settingsWindowController.onRingBehaviorChanged = { behavior in
            coordinator.updateRingBehavior(behavior)
        }
        settingsWindowController.onRequestAccessibilityAccess = { [weak self] in
            self?.refreshAccessibilityStatus(promptIfNeeded: true, forcePrompt: true)
        }
        settingsWindowController.onSaveButtonMapping = { [weak self] button, pressType, actionKind, rawShortcut in
            self?.saveButtonMapping(button: button, pressType: pressType, actionKind: actionKind, rawShortcut: rawShortcut)
        }
        settingsWindowController.onClearButtonMapping = { [weak self] button, pressType in
            self?.clearShortcutMapping(button: button, pressType: pressType)
        }
        settingsWindowController.onRadialLabelsChanged = { labels in
            coordinator.updateRadialLabels(labels)
        }
        settingsWindowController.onSpawnRealOverlay = { [weak coordinator] in
            coordinator?.spawnRadialOverlayAtCursor()
        }
        settingsWindowController.updateRadialLabels(coordinator.configuration.radialLabels)
        settingsWindowController.onScanBluetooth = {
            bluetoothScanner.rescan()
        }
        bleProbe.onStatusChanged = { status in
            menuBarController.updateBLEProbeStatus(status)
            settingsWindowController.updateBLEProbe(status)
        }
        coordinator.onConnectionChanged = { connected in
            menuBarController.updateConnectionStatus(connected: connected)
            settingsWindowController.updateConnection(connected)
        }
        coordinator.onSurfaceDebugChanged = { description in
            settingsWindowController.updateTrackpad(description)
        }
        coordinator.onTouchActivityChanged = { activity in
            settingsWindowController.updateTouch(activity)
        }
        coordinator.onButtonActivityChanged = { activity in
            settingsWindowController.updateButton(activity)
        }
        coordinator.onButtonStateChanged = { button, pressed in
            settingsWindowController.updateButtonState(button, pressed: pressed)
        }
        coordinator.onConfigurationChanged = { configuration in
            settingsWindowController.updateCursorMultiplier(Double(configuration.cursorScale / AppConfiguration.baseCursorScale))
            settingsWindowController.updateScrollScale(Double(configuration.scrollScale))
            settingsWindowController.updateLongPressDuration(configuration.longPressDuration)
            settingsWindowController.updateRingBehavior(configuration.ringBehavior)
            settingsWindowController.updateMappings(
                shortMappings: configuration.buttonMappings,
                longMappings: configuration.longPressMappings
            )
            menuBarController.updateMappingsMenu()
        }
        bluetoothScanner.onDevicesChanged = { devices, scanInProgress in
            menuBarController.updateBluetoothDevices(devices: devices, scanInProgress: scanInProgress)
            settingsWindowController.updateBluetoothDevices(devices, scanning: scanInProgress)
        }

        self.coordinator = coordinator
        self.menuBarController = menuBarController
        self.bluetoothScanner = bluetoothScanner
        self.bleProbe = bleProbe
        self.radialOverlayController = radialOverlayController
        self.settingsWindowController = settingsWindowController
        settingsWindowController.updateAccessibilityStatus(AXIsProcessTrusted())
        coordinator.start()
        bluetoothScanner.start()
        bleProbe.start()
        settingsWindowController.show()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refreshAccessibilityStatus(promptIfNeeded: false)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLogger.shared.log("app", "application will terminate")
        coordinator?.stop()
        bluetoothScanner?.stop()
    }

    private func refreshAccessibilityStatus(promptIfNeeded: Bool, forcePrompt: Bool = false) {
        let isTrusted = AXIsProcessTrusted()
        settingsWindowController?.updateAccessibilityStatus(isTrusted)
        AppLogger.shared.log(
            "app",
            "accessibility trust state checked",
            metadata: ["trusted": String(isTrusted)]
        )

        guard !isTrusted, promptIfNeeded else {
            return
        }

        let defaults = UserDefaults.standard
        let lastPromptAt = defaults.object(forKey: accessibilityPromptKey) as? Date
        let shouldPrompt = forcePrompt
            || lastPromptAt == nil
            || Date().timeIntervalSince(lastPromptAt!) >= accessibilityPromptCooldown

        guard shouldPrompt else {
            AppLogger.shared.log("app", "skipping accessibility prompt due to cooldown")
            return
        }

        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        defaults.set(Date(), forKey: accessibilityPromptKey)
        AppLogger.shared.log("app", "requested accessibility access prompt")
    }

    private func saveButtonMapping(button: RemoteButton, pressType: ButtonPressType, actionKind: ButtonActionKind, rawShortcut: String) {
        guard let coordinator else { return }

        AppLogger.shared.log(
            "ui",
            "save button mapping requested",
            metadata: [
                "button": button.rawValue,
                "pressType": pressType.rawValue,
                "actionKind": actionKind.rawValue,
                "rawShortcut": rawShortcut
            ]
        )

        if actionKind != .keyboardShortcut {
            coordinator.updateMapping(button: button, pressType: pressType, mapping: .preset(actionKind))
            refreshAccessibilityStatus(promptIfNeeded: false)
            return
        }

        do {
            let shortcut = try KeyboardShortcutParser.parse(rawShortcut)
            coordinator.updateMapping(button: button, pressType: pressType, mapping: .keyboardShortcut(shortcut))
            refreshAccessibilityStatus(promptIfNeeded: false)
        } catch {
            AppLogger.shared.log(
                "ui",
                "shortcut parse failed",
                metadata: [
                    "button": button.rawValue,
                    "pressType": pressType.rawValue,
                    "error": error.localizedDescription,
                    "rawShortcut": rawShortcut
                ]
            )
            let failureAlert = NSAlert()
            failureAlert.messageText = "Invalid Shortcut"
            failureAlert.informativeText = error.localizedDescription
            failureAlert.alertStyle = .warning
            failureAlert.runModal()
        }
    }

    private func clearShortcutMapping(button: RemoteButton, pressType: ButtonPressType) {
        guard let coordinator else { return }
        AppLogger.shared.log(
            "ui",
            "clearing shortcut mapping",
            metadata: [
                "button": button.rawValue,
                "pressType": pressType.rawValue
            ]
        )
        coordinator.updateMapping(button: button, pressType: pressType, mapping: .none)
        refreshAccessibilityStatus(promptIfNeeded: false)
    }
}
