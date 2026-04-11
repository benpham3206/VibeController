import AppKit

@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let statusItemMenu = NSMenu()
    private let statusRow = NSMenuItem(title: "Status: Disconnected", action: nil, keyEquivalent: "")
    private let coordinator: RemoteInputCoordinator
    private let bluetoothScanner: BluetoothScanner
    private let bleProbe: BLEGATTProbe
    private var bluetoothDevices: [BluetoothRemoteDevice] = []
    private var bluetoothScanInProgress = false
    private var bleProbeStatus = "Inactive"
    private var hidDebugDevices: [String] = []
    private var surfaceDebugDescription: String?
    private var touchActivity = "idle"
    var onShowDashboard: (() -> Void)?
    var onRequestAccessibilityAccess: (() -> Void)?

    init(coordinator: RemoteInputCoordinator, bluetoothScanner: BluetoothScanner, bleProbe: BLEGATTProbe) {
        self.coordinator = coordinator
        self.bluetoothScanner = bluetoothScanner
        self.bleProbe = bleProbe
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureStatusItem()
        wireCallbacks()
        rebuildMenu()
    }

    func updateConnectionStatus(connected: Bool) {
        statusRow.title = connected ? "Status: Connected" : "Status: Disconnected"
        statusItem.button?.appearsDisabled = !connected
    }

    private func configureStatusItem() {
        if let button = statusItem.button {
            button.title = "TVR"
            if #available(macOS 11.0, *),
               let image = NSImage(systemSymbolName: "appletvremote.gen4", accessibilityDescription: "Apple TV Remote") {
                image.isTemplate = true
                button.image = image
                button.imagePosition = .imageLeading
            }
        }

        statusItem.menu = statusItemMenu
    }

    private func rebuildMenu() {
        statusItemMenu.removeAllItems()

        let title = NSMenuItem(title: "VibeController", action: nil, keyEquivalent: "")
        title.isEnabled = false
        statusItemMenu.addItem(title)
        statusItemMenu.addItem(.separator())

        statusRow.isEnabled = false
        statusItemMenu.addItem(statusRow)

        let showDashboard = NSMenuItem(title: "Show Dashboard", action: #selector(showDashboardWindow), keyEquivalent: "")
        showDashboard.target = self
        statusItemMenu.addItem(showDashboard)

        let accessibilityAccess = NSMenuItem(title: "Request Accessibility Access", action: #selector(requestAccessibilityAccess), keyEquivalent: "")
        accessibilityAccess.target = self
        statusItemMenu.addItem(accessibilityAccess)

        statusItemMenu.addItem(.separator())

        let bluetoothHeader = NSMenuItem(title: "Bluetooth Devices", action: nil, keyEquivalent: "")
        bluetoothHeader.isEnabled = false
        statusItemMenu.addItem(bluetoothHeader)

        let scanNow = NSMenuItem(title: bluetoothScanInProgress ? "Scanning..." : "Scan Now", action: #selector(scanBluetoothDevices), keyEquivalent: "r")
        scanNow.target = self
        scanNow.isEnabled = !bluetoothScanInProgress
        statusItemMenu.addItem(scanNow)

        if bluetoothDevices.isEmpty {
            let emptyRow = NSMenuItem(title: bluetoothScanInProgress ? "Looking for Siri Remotes..." : "No Siri Remote found", action: nil, keyEquivalent: "")
            emptyRow.isEnabled = false
            statusItemMenu.addItem(emptyRow)
        } else {
            for device in bluetoothDevices {
                let deviceRow = NSMenuItem(title: bluetoothLabel(for: device), action: nil, keyEquivalent: "")
                deviceRow.isEnabled = false
                statusItemMenu.addItem(deviceRow)
            }
        }

        let pairingHint = NSMenuItem(title: "Pair in System Settings > Bluetooth", action: nil, keyEquivalent: "")
        pairingHint.isEnabled = false
        statusItemMenu.addItem(pairingHint)

        statusItemMenu.addItem(.separator())

        let bleHeader = NSMenuItem(title: "BLE Probe", action: nil, keyEquivalent: "")
        bleHeader.isEnabled = false
        statusItemMenu.addItem(bleHeader)

        let probeStatus = NSMenuItem(title: bleProbeStatus, action: nil, keyEquivalent: "")
        probeStatus.isEnabled = false
        statusItemMenu.addItem(probeStatus)

        let probeNow = NSMenuItem(title: "Run BLE Probe", action: #selector(runBLEProbe), keyEquivalent: "p")
        probeNow.target = self
        statusItemMenu.addItem(probeNow)

        statusItemMenu.addItem(.separator())

        let hidHeader = NSMenuItem(title: "HID Devices", action: nil, keyEquivalent: "")
        hidHeader.isEnabled = false
        statusItemMenu.addItem(hidHeader)

        if hidDebugDevices.isEmpty {
            let emptyHID = NSMenuItem(title: "No Siri Remote HID interface attached", action: nil, keyEquivalent: "")
            emptyHID.isEnabled = false
            statusItemMenu.addItem(emptyHID)
        } else {
            for device in hidDebugDevices {
                let row = NSMenuItem(title: device, action: nil, keyEquivalent: "")
                row.isEnabled = false
                statusItemMenu.addItem(row)
            }
        }

        statusItemMenu.addItem(.separator())

        let surfaceHeader = NSMenuItem(title: "Trackpad Device", action: nil, keyEquivalent: "")
        surfaceHeader.isEnabled = false
        statusItemMenu.addItem(surfaceHeader)

        let surfaceRow = NSMenuItem(
            title: surfaceDebugDescription ?? "No AppleMultitouchDevice attached",
            action: nil,
            keyEquivalent: ""
        )
        surfaceRow.isEnabled = false
        statusItemMenu.addItem(surfaceRow)

        let touchRow = NSMenuItem(title: "Touch Activity: \(touchActivity)", action: nil, keyEquivalent: "")
        touchRow.isEnabled = false
        statusItemMenu.addItem(touchRow)

        statusItemMenu.addItem(.separator())

        for button in RemoteButton.allCases {
            let currentMapping = coordinator.configuration.buttonMappings[button] ?? .none
            let currentLongMapping = coordinator.configuration.longPressMappings[button] ?? .none
            let item = NSMenuItem(
                title: "\(label(for: button)): click \(currentMapping.title) | hold \(currentLongMapping.title)",
                action: nil,
                keyEquivalent: ""
            )
            let submenu = NSMenu()

            let currentRow = NSMenuItem(title: "Current: \(currentMapping.title)", action: nil, keyEquivalent: "")
            currentRow.isEnabled = false
            submenu.addItem(currentRow)
            let currentLongRow = NSMenuItem(title: "Long Press: \(currentLongMapping.title)", action: nil, keyEquivalent: "")
            currentLongRow.isEnabled = false
            submenu.addItem(currentLongRow)
            submenu.addItem(.separator())

            for actionKind in ButtonActionKind.allCases where actionKind != .keyboardShortcut {
                let actionItem = NSMenuItem(title: actionKind.title, action: #selector(updateButtonMapping(_:)), keyEquivalent: "")
                actionItem.target = self
                actionItem.representedObject = MappingSelection(button: button, mapping: .preset(actionKind))
                actionItem.state = currentMapping.kind == actionKind ? .on : .off
                submenu.addItem(actionItem)
            }

            submenu.addItem(.separator())

            let customShortcut = NSMenuItem(title: "Custom Keyboard Shortcut...", action: #selector(configureCustomShortcut(_:)), keyEquivalent: "")
            customShortcut.target = self
            customShortcut.representedObject = button
            customShortcut.state = currentMapping.kind == .keyboardShortcut ? .on : .off
            submenu.addItem(customShortcut)

            if currentMapping.kind == .keyboardShortcut {
                let clearShortcut = NSMenuItem(title: "Clear Custom Shortcut", action: #selector(clearCustomShortcut(_:)), keyEquivalent: "")
                clearShortcut.target = self
                clearShortcut.representedObject = button
                submenu.addItem(clearShortcut)
            }

            item.submenu = submenu
            statusItemMenu.addItem(item)
        }

        statusItemMenu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        statusItemMenu.addItem(quit)
    }

    private func wireCallbacks() {
        coordinator.onHIDDebugDevicesChanged = { [weak self] devices in
            guard let self else { return }
            self.hidDebugDevices = devices
            self.rebuildMenu()
        }
        coordinator.onSurfaceDebugChanged = { [weak self] description in
            guard let self else { return }
            self.surfaceDebugDescription = description
            self.rebuildMenu()
        }
        coordinator.onTouchActivityChanged = { [weak self] activity in
            guard let self else { return }
            self.touchActivity = activity
            self.rebuildMenu()
        }
    }

    func updateBluetoothDevices(devices: [BluetoothRemoteDevice], scanInProgress: Bool) {
        bluetoothDevices = devices
        bluetoothScanInProgress = scanInProgress
        rebuildMenu()
    }

    func updateBLEProbeStatus(_ status: String) {
        bleProbeStatus = status
        rebuildMenu()
    }

    func updateMappingsMenu() {
        rebuildMenu()
    }

    private func label(for button: RemoteButton) -> String {
        switch button {
        case .playPause:
            return "Play/Pause Button"
        case .menu:
            return "Menu Button"
        case .select:
            return "Select Button"
        case .volumeUp:
            return "Volume Up Button"
        case .volumeDown:
            return "Volume Down Button"
        case .tv:
            return "TV Button"
        case .siri:
            return "Siri Button"
        case .mute:
            return "Mute Button"
        case .power:
            return "Power Button"
        case .ringUp:
            return "Ring Up"
        case .ringDown:
            return "Ring Down"
        case .ringLeft:
            return "Ring Left"
        case .ringRight:
            return "Ring Right"
        }
    }

    private func bluetoothLabel(for device: BluetoothRemoteDevice) -> String {
        var states: [String] = []
        if device.isConnected {
            states.append("connected")
        }
        if device.isPaired {
            states.append("paired")
        }
        if states.isEmpty {
            states.append("discovered")
        }
        return "\(device.name) [\(states.joined(separator: ", "))]"
    }

    @objc private func updateButtonMapping(_ sender: NSMenuItem) {
        guard let selection = sender.representedObject as? MappingSelection else { return }
        coordinator.updateMapping(button: selection.button, pressType: .shortPress, mapping: selection.mapping)
        rebuildMenu()
    }

    @objc private func configureCustomShortcut(_ sender: NSMenuItem) {
        guard let button = sender.representedObject as? RemoteButton else { return }

        let alert = NSAlert()
        alert.messageText = "Custom Keyboard Shortcut"
        alert.informativeText = "Enter a shortcut like \"command shift t\", \"cmd+option+space\", or \"control left\"."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        textField.placeholderString = "command shift t"
        if let currentShortcut = coordinator.configuration.buttonMappings[button]?.shortcut?.editingString {
            textField.stringValue = currentShortcut
        }
        alert.accessoryView = textField

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }

        do {
            let shortcut = try KeyboardShortcutParser.parse(textField.stringValue)
            coordinator.updateMapping(button: button, pressType: .shortPress, mapping: .keyboardShortcut(shortcut))
            rebuildMenu()
        } catch {
            let failureAlert = NSAlert()
            failureAlert.messageText = "Invalid Shortcut"
            failureAlert.informativeText = error.localizedDescription
            failureAlert.alertStyle = .warning
            failureAlert.runModal()
        }
    }

    @objc private func clearCustomShortcut(_ sender: NSMenuItem) {
        guard let button = sender.representedObject as? RemoteButton else { return }
        coordinator.updateMapping(button: button, pressType: .shortPress, mapping: .none)
        rebuildMenu()
    }

    @objc private func scanBluetoothDevices() {
        bluetoothScanner.rescan()
    }

    @objc private func runBLEProbe() {
        bleProbe.rescan()
    }

    @objc private func requestAccessibilityAccess() {
        onRequestAccessibilityAccess?()
    }

    @objc private func showDashboardWindow() {
        onShowDashboard?()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

private struct MappingSelection {
    let button: RemoteButton
    let mapping: ButtonMapping
}
