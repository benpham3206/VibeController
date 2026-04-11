import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

enum ActionDispatchResult: String {
    case skipped
    case executed
    case blockedAccessibility
    case failed
}

@MainActor
final class SystemActionDispatcher {
    @discardableResult
    func perform(_ mapping: ButtonMapping, cursorController: CursorController) -> ActionDispatchResult {
        let isAccessibilityTrusted = AXIsProcessTrusted()
        AppLogger.shared.log(
            "dispatch",
            "dispatch requested",
            metadata: [
                "accessibilityTrusted": String(isAccessibilityTrusted),
                "mappingKind": mapping.kind.rawValue,
                "mappingTitle": mapping.title
            ]
        )

        if mappingRequiresAccessibility(mapping.kind), !isAccessibilityTrusted {
            AppLogger.shared.log(
                "dispatch",
                "dispatch blocked by accessibility trust",
                metadata: [
                    "mappingKind": mapping.kind.rawValue,
                    "mappingTitle": mapping.title
                ]
            )
            return .blockedAccessibility
        }

        switch mapping.kind {
        case .none:
            AppLogger.shared.log("dispatch", "skipping empty mapping")
            return .skipped
        case .leftClick:
            cursorController.leftClick()
            return .executed
        case .rightClick:
            cursorController.rightClick()
            return .executed
        case .scrollUp:
            cursorController.scrollUp()
            return .executed
        case .scrollDown:
            cursorController.scrollDown()
            return .executed
        case .missionControl:
            return openMissionControl() ? .executed : .failed
        case .dictation:
            return sendDictationShortcut() ? .executed : .failed
        case .space:
            return sendKeyPress(kVK_Space) ? .executed : .failed
        case .escape:
            return sendKeyPress(kVK_Escape) ? .executed : .failed
        case .commandShiftD:
            return sendKeyPress(kVK_ANSI_D, modifiers: [.maskCommand, .maskShift]) ? .executed : .failed
        case .playPause:
            return sendMediaKey(.playPause) ? .executed : .failed
        case .nextTrack:
            return sendMediaKey(.nextTrack) ? .executed : .failed
        case .previousTrack:
            return sendMediaKey(.previousTrack) ? .executed : .failed
        case .volumeUp:
            return sendMediaKey(.volumeUp) ? .executed : .failed
        case .volumeDown:
            return sendMediaKey(.volumeDown) ? .executed : .failed
        case .keyboardShortcut:
            guard let shortcut = mapping.shortcut else {
                AppLogger.shared.log("dispatch", "keyboard shortcut mapping missing payload")
                return .failed
            }
            return sendKeyboardShortcut(shortcut) ? .executed : .failed
        case .radialOverlay:
            AppLogger.shared.log("dispatch", "radial overlay handled by coordinator, not dispatcher")
            return .skipped
        case .runScript:
            guard let path = mapping.scriptPath, !path.isEmpty else {
                AppLogger.shared.log("dispatch", "run script mapping missing path")
                return .failed
            }
            return runScript(path)
        }
    }

    private func sendKeyboardShortcut(_ shortcut: KeyboardShortcut) -> Bool {
        AppLogger.shared.log(
            "dispatch",
            "sending keyboard shortcut",
            metadata: [
                "shortcut": shortcut.displayString,
                "editingString": shortcut.editingString
            ]
        )
        return sendKeyPress(shortcut.keyCode, modifiers: eventFlags(for: shortcut.modifiers))
    }

    private func sendKeyPress(_ keyCode: Int, modifiers: CGEventFlags = []) -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            AppLogger.shared.log("dispatch", "failed to create keyboard event source", metadata: ["keyCode": String(keyCode)])
            return false
        }
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true) else {
            AppLogger.shared.log("dispatch", "failed to create key-down event", metadata: ["keyCode": String(keyCode)])
            return false
        }
        down.flags = modifiers
        down.post(tap: .cghidEventTap)

        guard let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: false) else {
            AppLogger.shared.log("dispatch", "failed to create key-up event", metadata: ["keyCode": String(keyCode)])
            return false
        }
        up.flags = modifiers
        up.post(tap: .cghidEventTap)
        AppLogger.shared.log(
            "dispatch",
            "posted keyboard events",
            metadata: [
                "flags": String(UInt64(modifiers.rawValue)),
                "keyCode": String(keyCode),
                "keyName": KeyCodeMap.displayName(for: keyCode)
            ]
        )
        return true
    }

    private func eventFlags(for modifiers: Set<ShortcutModifier>) -> CGEventFlags {
        var flags = CGEventFlags()
        if modifiers.contains(.command) {
            flags.insert(.maskCommand)
        }
        if modifiers.contains(.shift) {
            flags.insert(.maskShift)
        }
        if modifiers.contains(.option) {
            flags.insert(.maskAlternate)
        }
        if modifiers.contains(.control) {
            flags.insert(.maskControl)
        }
        if modifiers.contains(.function) {
            flags.insert(.maskSecondaryFn)
        }
        return flags
    }

    private enum MediaKey {
        case playPause
        case nextTrack
        case previousTrack
        case volumeUp
        case volumeDown
    }

    private func sendMediaKey(_ key: MediaKey) -> Bool {
        let keyCode: Int32
        switch key {
        case .playPause:
            keyCode = NX_KEYTYPE_PLAY
        case .nextTrack:
            keyCode = NX_KEYTYPE_NEXT
        case .previousTrack:
            keyCode = NX_KEYTYPE_PREVIOUS
        case .volumeUp:
            keyCode = NX_KEYTYPE_SOUND_UP
        case .volumeDown:
            keyCode = NX_KEYTYPE_SOUND_DOWN
        }

        let flags = NSEvent.ModifierFlags(rawValue: 0xA00)
        let data1 = Int((keyCode << 16) | (0xA << 8))
        guard let down = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        ) else {
            AppLogger.shared.log("dispatch", "failed to create media key-down event", metadata: ["keyCode": String(keyCode)])
            return false
        }
        guard let up = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1 | 0x1,
            data2: -1
        ) else {
            AppLogger.shared.log("dispatch", "failed to create media key-up event", metadata: ["keyCode": String(keyCode)])
            return false
        }

        down.cgEvent?.post(tap: CGEventTapLocation.cgSessionEventTap)
        up.cgEvent?.post(tap: CGEventTapLocation.cgSessionEventTap)
        AppLogger.shared.log("dispatch", "posted media key events", metadata: ["keyCode": String(keyCode)])
        return true
    }

    private func openMissionControl() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-b", "com.apple.exposelauncher"]
        do {
            try process.run()
            AppLogger.shared.log("dispatch", "launched Mission Control")
            return true
        } catch {
            AppLogger.shared.log("dispatch", "failed to launch Mission Control", metadata: ["error": error.localizedDescription])
            return false
        }
    }

    @discardableResult
    func pasteText(_ text: String, thenPressReturn: Bool = false) -> ActionDispatchResult {
        let pasteboard = NSPasteboard.general
        let previousContents = pasteboard.string(forType: .string)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        let success = sendKeyPress(kVK_ANSI_V, modifiers: .maskCommand)

        // Give the foreground app a beat to commit the paste before we fire
        // Return — posting them too close together on the same event tap can
        // cause Return to land in the pre-paste state in some editors.
        if success, thenPressReturn {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                guard let self else { return }
                _ = self.sendKeyPress(kVK_Return)
                AppLogger.shared.log("dispatch", "posted return after paste")
            }
        }

        // Restore the previous pasteboard contents after paste (and after any
        // Return) has fired, so paste+return doesn't race the clipboard wipe.
        let restoreDelay: TimeInterval = thenPressReturn ? 0.15 : 0.1
        DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
            if let previousContents {
                pasteboard.clearContents()
                pasteboard.setString(previousContents, forType: .string)
            }
        }

        AppLogger.shared.log(
            "dispatch",
            "pasted text",
            metadata: [
                "text": text,
                "thenPressReturn": String(thenPressReturn),
                "success": String(success)
            ]
        )
        return success ? .executed : .failed
    }

    private func runScript(_ path: String) -> ActionDispatchResult {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: path) else {
            AppLogger.shared.log("dispatch", "script file not found", metadata: ["path": path])
            return .failed
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try process.run()
                process.waitUntilExit()
                let status = process.terminationStatus
                AppLogger.shared.log(
                    "dispatch",
                    "script completed",
                    metadata: ["path": path, "exitCode": String(status)]
                )
            } catch {
                AppLogger.shared.log(
                    "dispatch",
                    "script execution failed",
                    metadata: ["path": path, "error": error.localizedDescription]
                )
            }
        }

        AppLogger.shared.log("dispatch", "script launched", metadata: ["path": path])
        return .executed
    }

    private func mappingRequiresAccessibility(_ kind: ButtonActionKind) -> Bool {
        switch kind {
        case .dictation, .space, .escape, .commandShiftD, .keyboardShortcut, .radialOverlay:
            return true
        default:
            return false
        }
    }

    private func sendDictationShortcut() -> Bool {
        // macOS detects the "double Fn for Dictation" shortcut at the
        // NSEvent/flagsChanged layer, not as a keyDown event with keycode 63.
        // So posting a regular CGEvent keyboard press with virtualKey=63 is
        // received as a plain key press, not as a modifier-tap, and does NOT
        // trigger Dictation.
        //
        // The correct approach is to post a true CGEvent flagsChanged event
        // toggling .maskSecondaryFn. We emit the full sequence twice
        // (Fn down -> Fn up -> Fn down -> Fn up) with a small gap so
        // macOS sees it as two modifier taps within the double-tap window.
        AppLogger.shared.log("dispatch", "sending dictation preset as double fn flagsChanged")

        guard postFnFlagsTap() else { return false }
        usleep(60_000) // ~60ms between taps — well under the default double-tap window
        return postFnFlagsTap()
    }

    private func postFnFlagsTap() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            AppLogger.shared.log("dispatch", "failed to create source for fn flagsChanged")
            return false
        }
        guard let down = CGEvent(source: source) else {
            AppLogger.shared.log("dispatch", "failed to create fn flagsChanged down event")
            return false
        }
        down.type = .flagsChanged
        down.flags = .maskSecondaryFn
        down.post(tap: .cghidEventTap)

        guard let up = CGEvent(source: source) else {
            AppLogger.shared.log("dispatch", "failed to create fn flagsChanged up event")
            return false
        }
        up.type = .flagsChanged
        up.flags = CGEventFlags(rawValue: 0)
        up.post(tap: .cghidEventTap)

        AppLogger.shared.log("dispatch", "posted fn flagsChanged tap")
        return true
    }
}
