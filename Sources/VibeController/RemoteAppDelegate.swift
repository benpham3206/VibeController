import AppKit
import ApplicationServices

@MainActor
final class RemoteAppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: RemoteInputCoordinator?
    private var menuBarController: MenuBarController?
    private var settingsWindowController: SettingsWindowController?
    private let accessibilityPromptKey = "VibeController.lastAccessibilityPromptAt"
    private let accessibilityPromptCooldown: TimeInterval = 60 * 60 * 12

    private var inputStreamConnected: Bool = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installApplicationMenu()
        refreshAccessibilityStatus(promptIfNeeded: false)

        let configurationStore = ConfigurationStore()
        let cursorController = CursorController()
        let actionDispatcher = SystemActionDispatcher()
        let hidMonitor = HIDRemoteMonitor()
        let surfaceMonitor = RemoteSurfaceMonitor()

        let coordinator = RemoteInputCoordinator(
            configurationStore: configurationStore,
            cursorController: cursorController,
            actionDispatcher: actionDispatcher,
            hidMonitor: hidMonitor,
            surfaceMonitor: surfaceMonitor
        )

        let menuBarController = MenuBarController(coordinator: coordinator)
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
        }

        self.coordinator = coordinator
        self.menuBarController = menuBarController
        self.settingsWindowController = settingsWindowController
        settingsWindowController.updateAccessibilityStatus(AXIsProcessTrusted())
        coordinator.start()
        menuBarController.syncListening()
        settingsWindowController.show()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refreshAccessibilityStatus(promptIfNeeded: false)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLogger.shared.log("app", "application will terminate")
        coordinator?.stop()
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
        let merged = inputStreamConnected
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
