import Foundation
import IOBluetooth

@MainActor
final class BluetoothScanner: NSObject {
    var onDevicesChanged: (([BluetoothRemoteDevice], Bool) -> Void)?

    private var inquiry: IOBluetoothDeviceInquiry?
    private var discoveredDevices: [String: BluetoothRemoteDevice] = [:]

    func start() {
        AppLogger.shared.log("bluetooth", "starting scanner")
        refreshPairedDevices()
        startInquiry()
    }

    func stop() {
        AppLogger.shared.log("bluetooth", "stopping scanner")
        inquiry?.stop()
        inquiry?.delegate = nil
        inquiry = nil
    }

    func rescan() {
        AppLogger.shared.log("bluetooth", "manual rescan requested")
        startInquiry()
    }

    private func startInquiry() {
        inquiry?.stop()
        inquiry?.delegate = nil

        refreshPairedDevices()
        onDevicesChanged?(sortedDevices(), true)

        let inquiry = IOBluetoothDeviceInquiry(delegate: self)
        inquiry?.inquiryLength = 6
        inquiry?.updateNewDeviceNames = true
        self.inquiry = inquiry
        AppLogger.shared.log("bluetooth", "starting inquiry")
        _ = inquiry?.start()
    }

    private func refreshPairedDevices() {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return
        }

        for device in paired where Self.isLikelyAppleTVRemote(device) {
            let model = Self.makeDeviceModel(from: device)
            discoveredDevices[model.address] = model
            AppLogger.shared.log(
                "bluetooth",
                "paired device visible",
                metadata: [
                    "name": model.name,
                    "address": model.address,
                    "connected": String(model.isConnected),
                    "paired": String(model.isPaired)
                ]
            )
        }
        onDevicesChanged?(sortedDevices(), false)
    }

    private func sortedDevices() -> [BluetoothRemoteDevice] {
        discoveredDevices.values.sorted {
            if $0.isConnected != $1.isConnected {
                return $0.isConnected && !$1.isConnected
            }
            if $0.isPaired != $1.isPaired {
                return $0.isPaired && !$1.isPaired
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    nonisolated private static func isLikelyAppleTVRemote(_ device: IOBluetoothDevice) -> Bool {
        let name = (device.nameOrAddress ?? device.addressString ?? "").lowercased()
        return name.contains("siri remote")
            || name.contains("apple tv remote")
            || name.contains("apple tv")
            || name.contains("remote")
    }

    nonisolated private static func makeDeviceModel(from device: IOBluetoothDevice) -> BluetoothRemoteDevice {
        BluetoothRemoteDevice(
            name: device.nameOrAddress ?? "Unknown Device",
            address: device.addressString ?? "Unknown Address",
            isConnected: device.isConnected(),
            isPaired: device.isPaired(),
            isLikelySiriRemote: isLikelyAppleTVRemote(device)
        )
    }

    fileprivate func handleInquiryStarted() {
        AppLogger.shared.log("bluetooth", "inquiry started")
        onDevicesChanged?(sortedDevices(), true)
    }

    fileprivate func handleInquiryComplete() {
        AppLogger.shared.log("bluetooth", "inquiry completed")
        refreshPairedDevices()
        onDevicesChanged?(sortedDevices(), false)
    }

    fileprivate func handleDeviceFound(_ device: BluetoothRemoteDevice) {
        guard device.isLikelySiriRemote else { return }
        AppLogger.shared.log(
            "bluetooth",
            "device found",
            metadata: [
                "name": device.name,
                "address": device.address,
                "connected": String(device.isConnected),
                "paired": String(device.isPaired)
            ]
        )
        discoveredDevices[device.address] = device
        onDevicesChanged?(sortedDevices(), true)
    }
}

extension BluetoothScanner: IOBluetoothDeviceInquiryDelegate {
    nonisolated func deviceInquiryStarted(_ sender: IOBluetoothDeviceInquiry) {
        Task { @MainActor [weak self] in
            self?.handleInquiryStarted()
        }
    }

    nonisolated func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry, error: IOReturn, aborted: Bool) {
        Task { @MainActor [weak self] in
            self?.handleInquiryComplete()
        }
    }

    nonisolated func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry, device: IOBluetoothDevice) {
        let snapshot = Self.makeDeviceModel(from: device)
        Task { @MainActor [weak self] in
            self?.handleDeviceFound(snapshot)
        }
    }
}
