import AppKit

@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let statusItemMenu = NSMenu()
    private let statusRow = NSMenuItem(title: "Status: Disconnected", action: nil, keyEquivalent: "")
    private let coordinator: RemoteInputCoordinator
    private let listeningItem = NSMenuItem(title: "Start Listening", action: #selector(toggleListening), keyEquivalent: "")
    var onShowDashboard: (() -> Void)?

    init(coordinator: RemoteInputCoordinator) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureStatusItem()
        rebuildMenu()
    }

    func updateConnectionStatus(connected: Bool) {
        statusRow.title = !coordinator.isListening ? "Status: Paused" : connected ? "Status: Connected" : "Status: Disconnected"
        statusItem.button?.appearsDisabled = !connected
    }

    private func configureStatusItem() {
        if let button = statusItem.button {
            if #available(macOS 11.0, *),
               let image = NSImage(systemSymbolName: "appletvremote.gen4", accessibilityDescription: "VibeController") {
                image.isTemplate = true
                button.image = image
                button.imagePosition = .imageOnly
                button.title = ""
            } else {
                // Fallback for macOS 10.15 where SF Symbols are unavailable.
                button.title = "VC"
            }
        }

        statusItem.menu = statusItemMenu
    }

    private func rebuildMenu() {
        statusItemMenu.removeAllItems()

        statusRow.isEnabled = false
        statusItemMenu.addItem(statusRow)
        listeningItem.target = self
        statusItemMenu.addItem(listeningItem)

        statusItemMenu.addItem(.separator())

        let openSettings = NSMenuItem(title: "Open Settings…", action: #selector(showDashboardWindow), keyEquivalent: ",")
        openSettings.target = self
        statusItemMenu.addItem(openSettings)

        statusItemMenu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit VibeController", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        statusItemMenu.addItem(quit)
    }

    @objc private func toggleListening() {
        if coordinator.isListening { coordinator.stop() } else { coordinator.start() }
        syncListening()
    }


    func syncListening() {
        listeningItem.title = coordinator.isListening ? "Pause Listening" : "Start Listening"
        updateConnectionStatus(connected: coordinator.isConnected)
    }

    @objc private func showDashboardWindow() {
        onShowDashboard?()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
