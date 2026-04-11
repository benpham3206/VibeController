import Foundation
import IOKit
import IOKit.hid

final class HIDRemoteMonitor {
    var onButtonEvent: ((RemoteButton, Bool) -> Void)?
    var onConnectionChanged: ((Bool) -> Void)?
    var onDebugDevicesChanged: (([String]) -> Void)?

    private let appleVendorID = 0x004C
    private let knownProductIDs: Set<Int> = [
        0x0221, 0x0255, 0x0266, 0x0267, 0x0269,
        0x0C4E, 0x0C4F, 0x030D, 0x030E
    ]

    private var manager: IOHIDManager?
    private var openedDevices: [IOHIDDevice] = []
    private var connectedKeys = Set<String>()

    func start() {
        AppLogger.shared.log("hid", "starting monitor")
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager

        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: appleVendorID] as CFDictionary)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, deviceMatchedCallback, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerRegisterDeviceRemovalCallback(manager, deviceRemovedCallback, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        enumerateExistingDevices()
    }

    func stop() {
        AppLogger.shared.log("hid", "stopping monitor")
        for device in openedDevices {
            IOHIDDeviceRegisterInputValueCallback(device, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        openedDevices.removeAll()

        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        connectedKeys.removeAll()
        onDebugDevicesChanged?([])
        onConnectionChanged?(false)
    }

    private func registerDevice(_ device: IOHIDDevice) {
        guard isSiriRemote(device) else { return }
        guard !openedDevices.contains(where: { $0 == device }) else { return }
        AppLogger.shared.log("hid", "registering siri remote candidate", metadata: ["device": debugDescription(for: device)])

        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        let fallbackNeeded = result != kIOReturnSuccess
        if fallbackNeeded {
            let fallback = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            AppLogger.shared.log(
                "hid",
                "exclusive seize failed, falling back to shared mode",
                metadata: [
                    "seizeResult": String(format: "0x%x", result),
                    "fallbackResult": String(format: "0x%x", fallback),
                    "note": "buttons will still reach macOS (Siri/Spotlight/etc)"
                ]
            )
        } else {
            AppLogger.shared.log("hid", "seized device exclusively")
        }

        IOHIDDeviceRegisterInputValueCallback(device, inputValueCallback, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        openedDevices.append(device)

        let key = deviceKey(for: device)
        let inserted = connectedKeys.insert(key).inserted
        if inserted {
            publishDebugDevices()
            AppLogger.shared.log("hid", "device connected", metadata: ["device": debugDescription(for: device)])
            onConnectionChanged?(true)
        }
    }

    private func unregisterDevice(_ device: IOHIDDevice) {
        let key = deviceKey(for: device)
        openedDevices.removeAll(where: { $0 == device })
        connectedKeys.remove(key)
        publishDebugDevices()
        AppLogger.shared.log("hid", "device removed", metadata: ["device": debugDescription(for: device)])
        if connectedKeys.isEmpty {
            onConnectionChanged?(false)
        }
    }

    private func isSiriRemote(_ device: IOHIDDevice) -> Bool {
        guard let vendor = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int,
              vendor == appleVendorID else {
            return false
        }

        if let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int,
           knownProductIDs.contains(product) {
            return true
        }

        if let productName = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String {
            let normalized = productName.lowercased()
            return normalized.contains("remote") || normalized.contains("siri") || normalized.contains("apple tv")
        }

        return false
    }

    private func deviceKey(for device: IOHIDDevice) -> String {
        let vendor = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int ?? 0
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
        return "\(vendor):\(product)"
    }

    private func enumerateExistingDevices() {
        guard let manager,
              let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            onDebugDevicesChanged?([])
            return
        }

        let candidates = devices
            .filter { isSiriRemote($0) }
            .map { debugDescription(for: $0) }
            .sorted()
        onDebugDevicesChanged?(candidates)

        for device in devices {
            registerDevice(device)
        }
    }

    private func publishDebugDevices() {
        let candidates = openedDevices
            .filter { isSiriRemote($0) }
            .map { debugDescription(for: $0) }
            .sorted()
        onDebugDevicesChanged?(candidates)
    }

    private func debugDescription(for device: IOHIDDevice) -> String {
        let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown HID Device"
        let vendor = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int ?? 0
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
        return "\(name) [vid: 0x\(String(vendor, radix: 16)), pid: 0x\(String(product, radix: 16))]"
    }

    fileprivate func handleDeviceMatched(_ device: IOHIDDevice) {
        registerDevice(device)
    }

    fileprivate func handleDeviceRemoved(_ device: IOHIDDevice) {
        unregisterDevice(device)
    }

    fileprivate func handleInputValue(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        let integerValue = IOHIDValueGetIntegerValue(value)
        let pressed = integerValue == 1

        guard let button = Self.identifyButton(page: page, usage: usage) else {
            if integerValue != 0 {
                AppLogger.shared.log(
                    "hid",
                    "unhandled input",
                    metadata: [
                        "usagePage": String(page),
                        "usage": String(usage),
                        "value": String(integerValue)
                    ]
                )
            }
            return
        }

        AppLogger.shared.log(
            "hid",
            "button event",
            metadata: [
                "button": button.rawValue,
                "pressed": String(pressed),
                "usagePage": String(page),
                "usage": String(usage)
            ]
        )

        onButtonEvent?(button, pressed)
    }

    private static func identifyButton(page: UInt32, usage: UInt32) -> RemoteButton? {
        switch (page, usage) {
        case (0x01, 0x86), (0x01, 0x40), (0x0C, 0x40):
            return .menu
        case (0x0C, 0x30):
            return .power
        case (0x0C, 0x42):
            return .ringUp
        case (0x0C, 0x43):
            return .ringDown
        case (0x0C, 0x44):
            return .ringLeft
        case (0x0C, 0x45):
            return .ringRight
        case (0x0C, 0x04), (0xFF00, 0x01), (0xFF00, 0x02), (0xFF00, 0x03), (0x0B, 0x21), (0x0B, 0x2F):
            return .siri
        case (0x0C, 0x60), (0x0C, 0x223):
            return .tv
        case (0x0C, 0x80), (0x0C, 0x41), (0x09, 0x01):
            return .select
        case (0x0C, 0xCD):
            return .playPause
        case (0x0C, 0xE9):
            return .volumeUp
        case (0x0C, 0xEA):
            return .volumeDown
        case (0x0C, 0xE2):
            return .mute
        default:
            return nil
        }
    }
}

private func deviceMatchedCallback(context: UnsafeMutableRawPointer?, result: IOReturn, sender: UnsafeMutableRawPointer?, device: IOHIDDevice) {
    guard let context else { return }
    Unmanaged<HIDRemoteMonitor>.fromOpaque(context).takeUnretainedValue().handleDeviceMatched(device)
}

private func deviceRemovedCallback(context: UnsafeMutableRawPointer?, result: IOReturn, sender: UnsafeMutableRawPointer?, device: IOHIDDevice) {
    guard let context else { return }
    Unmanaged<HIDRemoteMonitor>.fromOpaque(context).takeUnretainedValue().handleDeviceRemoved(device)
}

private func inputValueCallback(context: UnsafeMutableRawPointer?, result: IOReturn, sender: UnsafeMutableRawPointer?, value: IOHIDValue) {
    guard let context else { return }
    Unmanaged<HIDRemoteMonitor>.fromOpaque(context).takeUnretainedValue().handleInputValue(value)
}
