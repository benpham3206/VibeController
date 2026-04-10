import AppKit

final class ShortcutRecorderField: NSTextField {
    var onShortcutChanged: ((KeyboardShortcut?) -> Void)?

    private let button: RemoteButton
    private let pressType: ButtonPressType
    private var recordedShortcut: KeyboardShortcut?
    private var pendingModifiers: Set<ShortcutModifier> = []
    private var localEventMonitor: Any?

    init(button: RemoteButton, pressType: ButtonPressType) {
        self.button = button
        self.pressType = pressType
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBezeled = true
        bezelStyle = .roundedBezel
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        lineBreakMode = .byClipping
        stringValue = ""
        placeholderString = "Click, hold modifiers, type final key"
        focusRingType = .default
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        startMonitoringKeyboard()
        AppLogger.shared.log(
            "ui",
            "shortcut recorder focused",
            metadata: ["button": button.rawValue, "pressType": pressType.rawValue]
        )
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { startMonitoringKeyboard(); updatePrompt() }
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { pendingModifiers.removeAll(); stopMonitoringKeyboard(); updatePrompt() }
        return result
    }

    override func keyDown(with event: NSEvent) { handleCapturedEvent(event) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return false }
        handleCapturedEvent(event)
        return true
    }

    override func flagsChanged(with event: NSEvent) {
        pendingModifiers = shortcutModifiers(from: event.modifierFlags)
        updatePrompt()
    }

    func setShortcut(_ shortcut: KeyboardShortcut?) {
        recordedShortcut = shortcut
        pendingModifiers.removeAll()
        stringValue = shortcut?.displayString ?? ""
        updatePrompt()
    }

    private func startMonitoringKeyboard() {
        guard localEventMonitor == nil else { return }
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            guard let self, self.window?.firstResponder === self else { return event }
            switch event.type {
            case .flagsChanged: self.flagsChanged(with: event); return nil
            case .keyDown: self.handleCapturedEvent(event); return nil
            default: return event
            }
        }
        AppLogger.shared.log("ui", "shortcut recorder monitoring started",
            metadata: ["button": button.rawValue, "pressType": pressType.rawValue])
    }

    private func stopMonitoringKeyboard() {
        guard let monitor = localEventMonitor else { return }
        NSEvent.removeMonitor(monitor)
        localEventMonitor = nil
        AppLogger.shared.log("ui", "shortcut recorder monitoring stopped",
            metadata: ["button": button.rawValue, "pressType": pressType.rawValue])
    }

    private func handleCapturedEvent(_ event: NSEvent) {
        let modifiers = shortcutModifiers(from: event.modifierFlags)

        if (event.keyCode == 51 || event.keyCode == 117) && modifiers.isEmpty {
            recordedShortcut = nil
            pendingModifiers.removeAll()
            stringValue = ""
            onShortcutChanged?(nil)
            AppLogger.shared.log("ui", "shortcut recorder cleared from keyboard",
                metadata: ["button": button.rawValue, "pressType": pressType.rawValue])
            return
        }

        if modifierOnlyKeyCodes.contains(Int(event.keyCode)) {
            pendingModifiers = modifiers
            updatePrompt()
            return
        }

        if let typedCharacter = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines),
           typedCharacter.count == 1 {
            AppLogger.shared.log("ui", "shortcut recorder typed final key",
                metadata: ["button": button.rawValue, "pressType": pressType.rawValue, "typed": typedCharacter])
        }

        let shortcut = KeyboardShortcut(keyCode: Int(event.keyCode), modifiers: modifiers)
        recordedShortcut = shortcut
        pendingModifiers.removeAll()
        stringValue = shortcut.displayString
        onShortcutChanged?(shortcut)
        AppLogger.shared.log("ui", "shortcut recorder captured shortcut",
            metadata: ["button": button.rawValue, "pressType": pressType.rawValue,
                       "editingString": shortcut.editingString, "shortcut": shortcut.displayString])
    }

    private func updatePrompt() {
        guard stringValue.isEmpty else { return }
        if pendingModifiers.isEmpty {
            placeholderString = (currentEditor() != nil || window?.firstResponder === self)
                ? "Hold modifiers, type final key"
                : "Click, hold modifiers, type final key"
            return
        }
        let ordered: [ShortcutModifier] = [.control, .option, .shift, .command, .function]
        let symbols = ordered.filter { pendingModifiers.contains($0) }.map(\.displaySymbol).joined()
        placeholderString = "Modifiers: \(symbols)"
    }

    private func shortcutModifiers(from flags: NSEvent.ModifierFlags) -> Set<ShortcutModifier> {
        let relevant = flags.intersection(.deviceIndependentFlagsMask)
        var result = Set<ShortcutModifier>()
        if relevant.contains(.command) { result.insert(.command) }
        if relevant.contains(.shift) { result.insert(.shift) }
        if relevant.contains(.option) { result.insert(.option) }
        if relevant.contains(.control) { result.insert(.control) }
        if relevant.contains(.function) { result.insert(.function) }
        return result
    }

    private var modifierOnlyKeyCodes: Set<Int> { [54, 55, 56, 57, 58, 59, 60, 61, 62, 63] }
}
