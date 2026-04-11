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
    private var radialLabelsOverrideProvider: RadialLabelsOverrideProvider?
    private var pasteSinkWindow: PasteSinkWindow?
    private let accessibilityPromptKey = "VibeController.lastAccessibilityPromptAt"
    private let accessibilityPromptCooldown: TimeInterval = 60 * 60 * 12

    // Merged connection state. `inputStreamConnected` reflects the HID +
    // multitouch streams; `bluetoothConnected` reflects IOBluetooth pairing
    // state for the Siri Remote. Either being true means the remote is usable
    // and both the menu-bar status and sidebar pill should say "Connected".
    // Without this merge the sidebar pill frequently disagreed with the
    // Bluetooth panel (BT said Connected, HID stream wasn't attached yet).
    private var inputStreamConnected: Bool = false
    private var bluetoothConnected: Bool = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLogger.shared.log("app", "application did finish launching", metadata: ["logFile": AppLogger.shared.logFilePath()])
        installApplicationMenu()
        refreshAccessibilityStatus(promptIfNeeded: false)

        let configurationStore = ConfigurationStore()
        let cursorController = CursorController()
        let actionDispatcher = SystemActionDispatcher()
        let hidMonitor = HIDRemoteMonitor()
        let surfaceMonitor = RemoteSurfaceMonitor()
        let bluetoothScanner = BluetoothScanner()
        let bleProbe = BLEGATTProbe()
        let overrideProvider = RadialLabelsOverrideProvider()
        let pasteSink = PasteSinkWindow()

        let coordinator = RemoteInputCoordinator(
            configurationStore: configurationStore,
            cursorController: cursorController,
            actionDispatcher: actionDispatcher,
            hidMonitor: hidMonitor,
            surfaceMonitor: surfaceMonitor,
            overrideProvider: overrideProvider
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
        settingsWindowController.onRadialOverlaySizeChanged = { size in
            coordinator.updateRadialOverlaySize(size)
        }
        settingsWindowController.onSpawnRealOverlay = { [weak coordinator] in
            coordinator?.spawnRadialOverlayAtCursor()
        }
        settingsWindowController.updateRadialLabels(coordinator.configuration.radialLabels)
        settingsWindowController.updateManualRadialLabels(coordinator.configuration.radialLabels)
        settingsWindowController.configureRadialOverlayOverrideProvider(overrideProvider)
        settingsWindowController.updateRadialOverlaySize(coordinator.configuration.radialOverlaySize)
        settingsWindowController.onScanBluetooth = {
            bluetoothScanner.rescan()
        }
        bleProbe.onStatusChanged = { status in
            settingsWindowController.updateBLEProbe(status)
        }
        coordinator.onConnectionChanged = { [weak self] connected in
            self?.inputStreamConnected = connected
            self?.publishMergedConnectionState()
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
            settingsWindowController.updateManualRadialLabels(configuration.radialLabels)
        }
        bluetoothScanner.onDevicesChanged = { [weak self] devices, scanInProgress in
            settingsWindowController.updateBluetoothDevices(devices, scanning: scanInProgress)
            let btConnected = devices.contains { $0.isLikelySiriRemote && $0.isConnected }
            self?.bluetoothConnected = btConnected
            self?.publishMergedConnectionState()
        }

        // Developer panel: drives the automated verification harness. Wires
        // closures that spawn the overlay, fire a direction selection via
        // the same entry the HID path uses, and simulate the centre click.
        let debugPanel = DebugPanelViewController(
            overrideProvider: overrideProvider,
            pasteSink: pasteSink,
            spawnOverlayAtCursor: { [weak coordinator] in
                coordinator?.spawnRadialOverlayAtCursor()
            },
            selectDirection: { [weak radialOverlayController] button in
                radialOverlayController?.selectDirection(button)
            },
            simulateCenterClick: { [weak coordinator] in
                coordinator?.debugSimulateOverlayCenterClick()
            },
            dismissOverlay: { [weak radialOverlayController] in
                radialOverlayController?.dismiss()
            },
            requestAccessibility: { [weak self] in
                self?.refreshAccessibilityStatus(promptIfNeeded: true, forcePrompt: true)
            }
        )
        settingsWindowController.installDebugPanel(debugPanel)

        self.coordinator = coordinator
        self.menuBarController = menuBarController
        self.bluetoothScanner = bluetoothScanner
        self.bleProbe = bleProbe
        self.radialOverlayController = radialOverlayController
        self.settingsWindowController = settingsWindowController
        self.radialLabelsOverrideProvider = overrideProvider
        self.pasteSinkWindow = pasteSink
        settingsWindowController.updateAccessibilityStatus(AXIsProcessTrusted())
        coordinator.start()
        bluetoothScanner.start()
        bleProbe.start()
        // In TMUX test mode we deliberately do NOT show the settings window,
        // because that steals keyboard focus from the terminal and the whole
        // point of that mode is to paste into whatever external window owns
        // focus at the moment the overlay fires.
        let tmuxDirection = ProcessInfo.processInfo.environment["VIBECTL_AUTORUN_TMUX_TEST"]
        if tmuxDirection == nil {
            settingsWindowController.show()
        }
        // TEMP: auto-select Developer section + auto-run the harness when
        // VIBECTL_AUTORUN_HARNESS=1 is set in the environment. Used to verify
        // the full loop end-to-end without a human clicking buttons.
        if ProcessInfo.processInfo.environment["VIBECTL_AUTORUN_HARNESS"] == "1" {
            settingsWindowController.selectSection(.developer)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                AppLogger.shared.log("harness", "auto-running full suite")
                await debugPanel.runFullSuiteAsync()
                AppLogger.shared.log(
                    "harness",
                    "auto-run complete",
                    metadata: [
                        "badge": debugPanel.currentBadgeText()
                    ]
                )
                let results = debugPanel.currentResultsText()
                for line in results.split(separator: "\n") {
                    AppLogger.shared.log("harness", String(line))
                }
            }
        }
        // TMUX test mode. VIBECTL_AUTORUN_TMUX_TEST=ringUp|ringDown|ringLeft|ringRight
        // spawns the radial overlay and fires the requested direction after a
        // 5s delay, then dismisses. No paste sink, no settings window. The
        // delay is long enough for an external script to re-focus whichever
        // window should receive the paste (e.g., an iTerm tab) before the
        // overlay selection fires.
        if let directionRaw = tmuxDirection,
           let direction = RemoteButton(rawValue: directionRaw),
           [.ringUp, .ringDown, .ringLeft, .ringRight].contains(direction) {
            Task { @MainActor [weak coordinator, weak radialOverlayController] in
                AppLogger.shared.log("tmuxTest", "armed, waiting 5s before firing", metadata: ["direction": directionRaw])
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                AppLogger.shared.log("tmuxTest", "spawning overlay at cursor")
                coordinator?.spawnRadialOverlayAtCursor()
                try? await Task.sleep(nanoseconds: 400_000_000)
                AppLogger.shared.log("tmuxTest", "selecting direction", metadata: ["direction": directionRaw])
                radialOverlayController?.selectDirection(direction)
                try? await Task.sleep(nanoseconds: 800_000_000)
                AppLogger.shared.log("tmuxTest", "dismissing overlay")
                radialOverlayController?.dismiss()
                try? await Task.sleep(nanoseconds: 400_000_000)
                AppLogger.shared.log("tmuxTest", "done")
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refreshAccessibilityStatus(promptIfNeeded: false)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLogger.shared.log("app", "application will terminate")
        coordinator?.stop()
        bluetoothScanner?.stop()
    }

    /// Install a minimal application main menu with an Edit menu containing
    /// Cut/Copy/Paste/Select All bound to the standard Cmd-key equivalents.
    ///
    /// Without this, Cmd+V CGEvents posted by the SystemActionDispatcher do
    /// not reach NSTextView's `paste:` action because AppKit routes Cmd-key
    /// equivalents through the main menu. The harness's paste sink relies on
    /// this path, and so does the real dispatcher when pasting into any other
    /// target application running with VibeController as the frontmost app.
    private func installApplicationMenu() {
        let mainMenu = NSMenu()

        // App menu (first item). Title is ignored - macOS substitutes the
        // process name. Hosts "Quit VibeController".
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit VibeController",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        // Edit menu - the critical bit for Cmd+V routing to NSTextView.
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(
            withTitle: "Cut",
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        )
        editMenu.addItem(
            withTitle: "Copy",
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        )
        editMenu.addItem(
            withTitle: "Paste",
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        )
        editMenu.addItem(
            withTitle: "Select All",
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )
        editMenuItem.submenu = editMenu

        NSApplication.shared.mainMenu = mainMenu
    }

    /// Fans out the OR-merged connection state to every UI surface that
    /// reports "is the remote connected". Called whenever either underlying
    /// signal changes.
    private func publishMergedConnectionState() {
        let merged = inputStreamConnected || bluetoothConnected
        menuBarController?.updateConnectionStatus(connected: merged)
        settingsWindowController?.updateConnection(merged)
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
