import Foundation

enum RemoteButton: String, CaseIterable, Hashable {
    case playPause
    case menu
    case select
    case volumeUp
    case volumeDown
    case tv
    case siri
    case mute
    case power
    case ringUp
    case ringDown
    case ringLeft
    case ringRight
}

enum ButtonPressType: String, CaseIterable, Hashable {
    case shortPress
    case longPress

    var title: String {
        switch self {
        case .shortPress:
            return "Click"
        case .longPress:
            return "Long Press"
        }
    }
}

enum RingBehavior: String, CaseIterable, Codable, Hashable {
    case auto
    case ringActions
    case trackpad
    case disabled

    var title: String {
        switch self {
        case .auto:
            return "Auto"
        case .ringActions:
            return "Ring Actions"
        case .trackpad:
            return "Trackpad"
        case .disabled:
            return "Disabled"
        }
    }
}

enum ButtonActionKind: String, CaseIterable, Codable {
    case none
    case leftClick
    case rightClick
    case scrollUp
    case scrollDown
    case missionControl
    case dictation
    case space
    case escape
    case returnKey
    case arrowUp
    case arrowDown
    case arrowLeft
    case arrowRight
    case commandShiftD
    case playPause
    case nextTrack
    case previousTrack
    case volumeUp
    case volumeDown
    case keyboardShortcut
    case radialOverlay
    case runScript

    var title: String {
        switch self {
        case .none:
            return "None"
        case .leftClick:
            return "Left Click"
        case .rightClick:
            return "Right Click"
        case .scrollUp:
            return "Scroll Up"
        case .scrollDown:
            return "Scroll Down"
        case .missionControl:
            return "Mission Control"
        case .dictation:
            return "Dictation"
        case .space:
            return "Space"
        case .escape:
            return "Escape"
        case .returnKey:
            return "Return"
        case .arrowUp:
            return "Arrow Up"
        case .arrowDown:
            return "Arrow Down"
        case .arrowLeft:
            return "Arrow Left"
        case .arrowRight:
            return "Arrow Right"
        case .commandShiftD:
            return "Command+Shift+D"
        case .playPause:
            return "Play/Pause"
        case .nextTrack:
            return "Next Track"
        case .previousTrack:
            return "Previous Track"
        case .volumeUp:
            return "Volume Up"
        case .volumeDown:
            return "Volume Down"
        case .keyboardShortcut:
            return "Keyboard Shortcut"
        case .radialOverlay:
            return "Radial Overlay"
        case .runScript:
            return "Run Script"
        }
    }
}

enum ShortcutModifier: String, Codable, CaseIterable, Hashable {
    case command
    case shift
    case option
    case control
    case function

    var displaySymbol: String {
        switch self {
        case .command:
            return "⌘"
        case .shift:
            return "⇧"
        case .option:
            return "⌥"
        case .control:
            return "⌃"
        case .function:
            return "fn"
        }
    }
}

struct KeyboardShortcut: Codable, Hashable {
    let keyCode: Int
    let modifiers: Set<ShortcutModifier>

    var displayString: String {
        let orderedModifiers: [ShortcutModifier] = [.control, .option, .shift, .command, .function]
        let modifierText = orderedModifiers
            .filter { modifiers.contains($0) }
            .map(\.displaySymbol)
            .joined()
        return modifierText + KeyCodeMap.displayName(for: keyCode)
    }

    var editingString: String {
        let orderedModifiers: [ShortcutModifier] = [.command, .shift, .option, .control, .function]
        let modifierText = orderedModifiers
            .filter { modifiers.contains($0) }
            .map(\.rawValue)
        return (modifierText + [KeyCodeMap.editingToken(for: keyCode)]).joined(separator: " ")
    }
}

struct ButtonMapping: Codable, Hashable {
    var kind: ButtonActionKind
    var shortcut: KeyboardShortcut?
    var scriptPath: String?

    static let none = ButtonMapping(kind: .none, shortcut: nil, scriptPath: nil)

    static func preset(_ kind: ButtonActionKind) -> ButtonMapping {
        ButtonMapping(kind: kind, shortcut: nil, scriptPath: nil)
    }

    static func keyboardShortcut(_ shortcut: KeyboardShortcut) -> ButtonMapping {
        ButtonMapping(kind: .keyboardShortcut, shortcut: shortcut, scriptPath: nil)
    }

    static func script(_ path: String) -> ButtonMapping {
        ButtonMapping(kind: .runScript, shortcut: nil, scriptPath: path)
    }

    var title: String {
        switch kind {
        case .keyboardShortcut:
            return shortcut?.displayString ?? ButtonActionKind.keyboardShortcut.title
        case .runScript:
            if let scriptPath, !scriptPath.isEmpty {
                return "Script: \((scriptPath as NSString).lastPathComponent)"
            }
            return ButtonActionKind.runScript.title
        default:
            return kind.title
        }
    }
}

/// A single entry in the radial overlay — one direction's short label and the
/// content that gets pasted when that direction is selected.
struct RadialEntry: Codable, Hashable {
    var shortLabel: String
    var content: String

    static let empty = RadialEntry(shortLabel: "", content: "")

    init(shortLabel: String, content: String) {
        self.shortLabel = shortLabel
        self.content = content
    }

    /// Convenience for legacy migration: a bare string becomes both the label
    /// and the pasted content.
    init(legacy: String) {
        self.shortLabel = legacy
        self.content = legacy
    }
}

struct RadialLabels: Codable, Hashable {
    var up: RadialEntry
    var down: RadialEntry
    var left: RadialEntry
    var right: RadialEntry
    /// Global toggle — when true, after pasting the selected entry the
    /// dispatcher also presses Return to submit the message.
    var pressReturnAfterPaste: Bool

    static let `default` = RadialLabels(
        up: RadialEntry(legacy: "1"),
        down: RadialEntry(legacy: "2"),
        left: RadialEntry(legacy: "3"),
        right: RadialEntry(legacy: "4"),
        pressReturnAfterPaste: true
    )

    func entry(for button: RemoteButton) -> RadialEntry? {
        switch button {
        case .ringUp: return up
        case .ringDown: return down
        case .ringLeft: return left
        case .ringRight: return right
        default: return nil
        }
    }

    /// What the overlay view draws inside each sector.
    func text(for button: RemoteButton) -> String? {
        entry(for: button)?.shortLabel
    }

    // MARK: - Codable with legacy fallback

    private enum CodingKeys: String, CodingKey {
        case up, down, left, right, pressReturnAfterPaste
    }

    init(
        up: RadialEntry,
        down: RadialEntry,
        left: RadialEntry,
        right: RadialEntry,
        pressReturnAfterPaste: Bool
    ) {
        self.up = up
        self.down = down
        self.left = left
        self.right = right
        self.pressReturnAfterPaste = pressReturnAfterPaste
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Default to true so that existing configs without the key still
        // submit the message after paste. Users who want paste-only can
        // explicitly set the checkbox off.
        self.pressReturnAfterPaste = (try? container.decode(Bool.self, forKey: .pressReturnAfterPaste)) ?? true
        self.up = Self.decodeEntry(container, key: .up)
        self.down = Self.decodeEntry(container, key: .down)
        self.left = Self.decodeEntry(container, key: .left)
        self.right = Self.decodeEntry(container, key: .right)
    }

    private static func decodeEntry(_ container: KeyedDecodingContainer<CodingKeys>, key: CodingKeys) -> RadialEntry {
        if let entry = try? container.decode(RadialEntry.self, forKey: key) {
            return entry
        }
        if let legacy = try? container.decode(String.self, forKey: key) {
            return RadialEntry(legacy: legacy)
        }
        return .empty
    }
}

struct AppConfiguration {
    static let baseCursorScale: CGFloat = 500
    static let minimumCursorMultiplier: Double = 1
    static let maximumCursorMultiplier: Double = 10
    static let defaultLongPressDuration: TimeInterval = 0.45
    static let minimumLongPressDuration: Double = 0.20
    static let maximumLongPressDuration: Double = 2.00
    static let defaultRadialOverlaySize: CGFloat = 140
    static let minimumRadialOverlaySize: CGFloat = 80
    static let maximumRadialOverlaySize: CGFloat = 220

    var buttonMappings: [RemoteButton: ButtonMapping]
    var longPressMappings: [RemoteButton: ButtonMapping]
    var longPressDuration: TimeInterval
    var ringBehavior: RingBehavior
    var cursorScale: CGFloat
    var scrollScale: CGFloat
    var radialLabels: RadialLabels
    /// Outer radius of the radial overlay in points. Drives the size of the
    /// floating panel and the embedded playground preview.
    var radialOverlaySize: CGFloat

    static let `default` = AppConfiguration(
        buttonMappings: [
            .playPause: .preset(.playPause),
            .menu: .preset(.missionControl),
            .select: .preset(.leftClick),
            .volumeUp: .preset(.volumeUp),
            .volumeDown: .preset(.volumeDown),
            .tv: .preset(.rightClick),
            .siri: .preset(.commandShiftD),
            .mute: .preset(.none),
            .power: .preset(.none),
            .ringUp: .preset(.none),
            .ringDown: .preset(.none),
            .ringLeft: .preset(.none),
            .ringRight: .preset(.none)
        ],
        longPressMappings: [
            .playPause: .preset(.none),
            .menu: .preset(.none),
            .select: .preset(.radialOverlay),
            .volumeUp: .preset(.none),
            .volumeDown: .preset(.none),
            .tv: .preset(.none),
            .siri: .preset(.none),
            .mute: .preset(.none),
            .power: .preset(.none),
            .ringUp: .preset(.none),
            .ringDown: .preset(.none),
            .ringLeft: .preset(.none),
            .ringRight: .preset(.none)
        ],
        longPressDuration: defaultLongPressDuration,
        ringBehavior: .auto,
        cursorScale: baseCursorScale,
        scrollScale: 220,
        radialLabels: .default,
        radialOverlaySize: defaultRadialOverlaySize
    )
}

struct BluetoothRemoteDevice: Hashable {
    let name: String
    let address: String
    let isConnected: Bool
    let isPaired: Bool
    let isLikelySiriRemote: Bool
}

enum KeyCodeMap {
    static let parseableTokens: [String: Int] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
        "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "equal": 24, "9": 25, "7": 26, "-": 27,
        "minus": 27, "8": 28, "0": 29, "]": 30, "rightbracket": 30, "o": 31, "u": 32, "[": 33,
        "leftbracket": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "quote": 39, "k": 40,
        ";": 41, "semicolon": 41, "\\": 42, "backslash": 42, ",": 43, "comma": 43, "/": 44,
        "slash": 44, "n": 45, "m": 46, ".": 47, "period": 47, "`": 50, "grave": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51,
        "escape": 53, "esc": 53, "command": 55, "shift": 56, "capslock": 57, "option": 58,
        "alt": 58, "control": 59, "ctrl": 59, "rightshift": 60, "rightoption": 61,
        "rightcontrol": 62, "function": 63, "fn": 63, "f17": 64, "volumeup": 72, "volup": 72,
        "volumedown": 73, "voldown": 73, "mute": 74, "f18": 79, "f19": 80, "f20": 90,
        "f5": 96, "f6": 97, "f7": 98, "f3": 99, "f8": 100, "f9": 101, "f11": 103, "f13": 105,
        "f16": 106, "f14": 107, "f10": 109, "f12": 111, "f15": 113, "help": 114, "home": 115,
        "pageup": 116, "forwarddelete": 117, "f4": 118, "end": 119, "f2": 120, "pagedown": 121,
        "f1": 122, "left": 123, "right": 124, "down": 125, "up": 126
    ]

    static let displayNames: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
        20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
        29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "Return", 37: "L",
        38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M",
        47: ".", 48: "Tab", 49: "Space", 50: "`", 51: "Delete", 53: "Escape", 72: "Volume Up",
        73: "Volume Down", 74: "Mute", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8",
        101: "F9", 103: "F11", 105: "F13", 106: "F16", 107: "F14", 109: "F10", 111: "F12",
        113: "F15", 114: "Help", 115: "Home", 116: "Page Up", 117: "Forward Delete",
        118: "F4", 119: "End", 120: "F2", 121: "Page Down", 122: "F1", 123: "Left Arrow",
        124: "Right Arrow", 125: "Down Arrow", 126: "Up Arrow"
    ]

    static func displayName(for keyCode: Int) -> String {
        displayNames[keyCode] ?? "KeyCode \(keyCode)"
    }

    static func editingToken(for keyCode: Int) -> String {
        switch keyCode {
        case 36:
            return "return"
        case 48:
            return "tab"
        case 49:
            return "space"
        case 51:
            return "delete"
        case 53:
            return "escape"
        case 72:
            return "volumeup"
        case 73:
            return "volumedown"
        case 74:
            return "mute"
        case 114:
            return "help"
        case 115:
            return "home"
        case 116:
            return "pageup"
        case 117:
            return "forwarddelete"
        case 119:
            return "end"
        case 121:
            return "pagedown"
        case 123:
            return "left"
        case 124:
            return "right"
        case 125:
            return "down"
        case 126:
            return "up"
        default:
            return displayName(for: keyCode).lowercased()
        }
    }
}

enum KeyboardShortcutParser {
    static func parse(_ rawValue: String) throws -> KeyboardShortcut {
        let normalizedValue = rawValue
            .lowercased()
            .replacingOccurrences(of: "⌘", with: " command ")
            .replacingOccurrences(of: "⇧", with: " shift ")
            .replacingOccurrences(of: "⌥", with: " option ")
            .replacingOccurrences(of: "⌃", with: " control ")
            .replacingOccurrences(of: "left arrow", with: "left")
            .replacingOccurrences(of: "right arrow", with: "right")
            .replacingOccurrences(of: "up arrow", with: "up")
            .replacingOccurrences(of: "down arrow", with: "down")
            .replacingOccurrences(of: "page up", with: "pageup")
            .replacingOccurrences(of: "page down", with: "pagedown")

        let tokens = normalizedValue
            .components(separatedBy: CharacterSet(charactersIn: "+ "))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !tokens.isEmpty else {
            throw NSError(
                domain: "VibeController.KeyboardShortcutParser",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Enter at least one key, for example “command shift t”."]
            )
        }

        var modifiers = Set<ShortcutModifier>()
        var keyCode: Int?

        for token in tokens {
            switch token {
            case "cmd", "command", "⌘":
                modifiers.insert(.command)
            case "shift", "⇧":
                modifiers.insert(.shift)
            case "option", "opt", "alt", "⌥":
                modifiers.insert(.option)
            case "control", "ctrl", "⌃":
                modifiers.insert(.control)
            case "fn", "function":
                modifiers.insert(.function)
            default:
                guard keyCode == nil else {
                    throw NSError(
                        domain: "VibeController.KeyboardShortcutParser",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Only one non-modifier key is supported per shortcut."]
                    )
                }
                guard let parsedKeyCode = KeyCodeMap.parseableTokens[token] else {
                    throw NSError(
                        domain: "VibeController.KeyboardShortcutParser",
                        code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "Unsupported key “\(token)”. Try letters, digits, arrows, return, tab, space, escape, or F-keys."]
                    )
                }
                keyCode = parsedKeyCode
            }
        }

        guard let keyCode else {
            throw NSError(
                domain: "VibeController.KeyboardShortcutParser",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Add a non-modifier key, for example “command shift t”."]
            )
        }

        return KeyboardShortcut(keyCode: keyCode, modifiers: modifiers)
    }
}
