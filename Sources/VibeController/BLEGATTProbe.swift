@preconcurrency import CoreBluetooth
import Foundation

final class BLEGATTProbe: NSObject {
    var onStatusChanged: ((String) -> Void)?

    private let customServiceUUID = CBUUID(string: "8341F2B4-C013-4F04-8197-C4CDB42E26DC")
    private let hidServiceUUID = CBUUID(string: "1812")
    private let batteryServiceUUID = CBUUID(string: "180F")
    private let deviceInformationServiceUUID = CBUUID(string: "180A")

    private lazy var centralManager = CBCentralManager(delegate: self, queue: nil)
    private var currentPeripheral: CBPeripheral?
    private var scanTimeoutWorkItem: DispatchWorkItem?
    private var probeStarted = false

    func start() {
        guard !probeStarted else { return }
        probeStarted = true
        updateStatus("Initializing")
        AppLogger.shared.log("bleprobe", "starting probe")
        _ = centralManager
    }

    func rescan() {
        AppLogger.shared.log("bleprobe", "manual rescan requested")
        discoverRemote(reason: "manual")
    }

    private func discoverRemote(reason: String) {
        guard centralManager.state == .poweredOn else {
            updateStatus("Bluetooth unavailable")
            AppLogger.shared.log(
                "bleprobe",
                "cannot scan because central is unavailable",
                metadata: ["state": centralStateLabel(centralManager.state)]
            )
            return
        }

        if let currentPeripheral {
            AppLogger.shared.log(
                "bleprobe",
                "disconnecting current peripheral before rescan",
                metadata: [
                    "name": currentPeripheral.name ?? "Unknown",
                    "identifier": currentPeripheral.identifier.uuidString
                ]
            )
            centralManager.cancelPeripheralConnection(currentPeripheral)
            self.currentPeripheral = nil
        }

        updateStatus("Scanning")
        AppLogger.shared.log("bleprobe", "scanning for siri remote", metadata: ["reason": reason])

        let connected = centralManager.retrieveConnectedPeripherals(withServices: candidateServiceUUIDs())
        AppLogger.shared.log(
            "bleprobe",
            "retrieved connected peripherals",
            metadata: ["count": String(connected.count)]
        )
        for peripheral in connected where isLikelySiriRemote(peripheral) {
            AppLogger.shared.log(
                "bleprobe",
                "using already connected peripheral",
                metadata: [
                    "name": peripheral.name ?? "Unknown",
                    "identifier": peripheral.identifier.uuidString
                ]
            )
            attach(to: peripheral)
            return
        }

        centralManager.stopScan()
        centralManager.scanForPeripherals(withServices: nil, options: [
            CBCentralManagerScanOptionAllowDuplicatesKey: false
        ])

        scanTimeoutWorkItem?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.centralManager.stopScan()
            if self.currentPeripheral == nil {
                self.updateStatus("No BLE peripheral found")
                AppLogger.shared.log("bleprobe", "scan timed out without siri remote")
            }
        }
        scanTimeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)
    }

    private func attach(to peripheral: CBPeripheral) {
        scanTimeoutWorkItem?.cancel()
        centralManager.stopScan()
        currentPeripheral = peripheral
        peripheral.delegate = self

        if peripheral.state == .connected {
            updateStatus("Connected: \(peripheral.name ?? "Unknown")")
            AppLogger.shared.log(
                "bleprobe",
                "peripheral already connected, discovering services",
                metadata: [
                    "name": peripheral.name ?? "Unknown",
                    "identifier": peripheral.identifier.uuidString
                ]
            )
            peripheral.discoverServices(nil)
        } else {
            updateStatus("Connecting: \(peripheral.name ?? "Unknown")")
            AppLogger.shared.log(
                "bleprobe",
                "connecting peripheral",
                metadata: [
                    "name": peripheral.name ?? "Unknown",
                    "identifier": peripheral.identifier.uuidString
                ]
            )
            centralManager.connect(peripheral)
        }
    }

    private func candidateServiceUUIDs() -> [CBUUID] {
        [customServiceUUID, hidServiceUUID, batteryServiceUUID, deviceInformationServiceUUID]
    }

    private func updateStatus(_ status: String) {
        onStatusChanged?(status)
    }

    private func isLikelySiriRemote(_ peripheral: CBPeripheral) -> Bool {
        let name = (peripheral.name ?? "").lowercased()
        return name.contains("apple tv remote")
            || name.contains("siri remote")
            || name == "remote"
    }

    private func centralStateLabel(_ state: CBManagerState) -> String {
        switch state {
        case .unknown:
            return "unknown"
        case .resetting:
            return "resetting"
        case .unsupported:
            return "unsupported"
        case .unauthorized:
            return "unauthorized"
        case .poweredOff:
            return "poweredOff"
        case .poweredOn:
            return "poweredOn"
        @unknown default:
            return "unknownFuture"
        }
    }

    private func peripheralStateLabel(_ state: CBPeripheralState) -> String {
        switch state {
        case .disconnected:
            return "disconnected"
        case .connecting:
            return "connecting"
        case .connected:
            return "connected"
        case .disconnecting:
            return "disconnecting"
        @unknown default:
            return "unknownFuture"
        }
    }

    private func characteristicPropertiesLabel(_ properties: CBCharacteristicProperties) -> String {
        var labels: [String] = []
        if properties.contains(.broadcast) { labels.append("broadcast") }
        if properties.contains(.read) { labels.append("read") }
        if properties.contains(.writeWithoutResponse) { labels.append("writeWithoutResponse") }
        if properties.contains(.write) { labels.append("write") }
        if properties.contains(.notify) { labels.append("notify") }
        if properties.contains(.indicate) { labels.append("indicate") }
        if properties.contains(.authenticatedSignedWrites) { labels.append("signedWrites") }
        if properties.contains(.extendedProperties) { labels.append("extendedProperties") }
        if properties.contains(.notifyEncryptionRequired) { labels.append("notifyEncryptionRequired") }
        if properties.contains(.indicateEncryptionRequired) { labels.append("indicateEncryptionRequired") }
        return labels.isEmpty ? "none" : labels.joined(separator: ",")
    }

    private func hexString(for data: Data?) -> String {
        guard let data, !data.isEmpty else { return "empty" }
        return data.map { String(format: "%02x", $0) }.joined()
    }

    private func privateHandleValue(for object: AnyObject, key: String) -> String {
        guard object.responds(to: NSSelectorFromString(key)),
              let value = object.value(forKey: key) else {
            return "n/a"
        }
        if let number = value as? NSNumber {
            return String(format: "0x%02x", number.intValue)
        }
        return "\(value)"
    }
}

extension BLEGATTProbe: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let label = centralStateLabel(central.state)
        AppLogger.shared.log("bleprobe", "central state updated", metadata: ["state": label])
        updateStatus("Bluetooth: \(label)")
        if central.state == .poweredOn {
            discoverRemote(reason: "startup")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard isLikelySiriRemote(peripheral) else { return }
        AppLogger.shared.log(
            "bleprobe",
            "discovered candidate peripheral",
            metadata: [
                "name": peripheral.name ?? "Unknown",
                "identifier": peripheral.identifier.uuidString,
                "rssi": RSSI.stringValue,
                "state": peripheralStateLabel(peripheral.state)
            ]
        )
        attach(to: peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        AppLogger.shared.log(
            "bleprobe",
            "connected peripheral",
            metadata: [
                "name": peripheral.name ?? "Unknown",
                "identifier": peripheral.identifier.uuidString
            ]
        )
        updateStatus("Discovering services")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        AppLogger.shared.log(
            "bleprobe",
            "failed to connect peripheral",
            metadata: [
                "name": peripheral.name ?? "Unknown",
                "identifier": peripheral.identifier.uuidString,
                "error": error?.localizedDescription ?? "none"
            ]
        )
        updateStatus("Connect failed")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        AppLogger.shared.log(
            "bleprobe",
            "disconnected peripheral",
            metadata: [
                "name": peripheral.name ?? "Unknown",
                "identifier": peripheral.identifier.uuidString,
                "error": error?.localizedDescription ?? "none"
            ]
        )
        updateStatus("Disconnected")
        if currentPeripheral?.identifier == peripheral.identifier {
            currentPeripheral = nil
        }
    }
}

extension BLEGATTProbe: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        if let error {
            AppLogger.shared.log("bleprobe", "service discovery failed", metadata: ["error": error.localizedDescription])
            updateStatus("Service discovery failed")
            return
        }

        let services = peripheral.services ?? []
        AppLogger.shared.log("bleprobe", "services discovered", metadata: ["count": String(services.count)])
        updateStatus("Services: \(services.count)")

        for service in services {
            let startHandle = privateHandleValue(for: service, key: "startHandle")
            let endHandle = privateHandleValue(for: service, key: "endHandle")
            AppLogger.shared.log(
                "bleprobe",
                "service discovered",
                metadata: [
                    "uuid": service.uuid.uuidString,
                    "isPrimary": String(service.isPrimary),
                    "startHandle": startHandle,
                    "endHandle": endHandle
                ]
            )
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        if let error {
            AppLogger.shared.log(
                "bleprobe",
                "characteristic discovery failed",
                metadata: [
                    "service": service.uuid.uuidString,
                    "error": error.localizedDescription
                ]
            )
            return
        }

        let characteristics = service.characteristics ?? []
        AppLogger.shared.log(
            "bleprobe",
            "characteristics discovered",
            metadata: [
                "service": service.uuid.uuidString,
                "count": String(characteristics.count)
            ]
        )

        for characteristic in characteristics {
            let handle = privateHandleValue(for: characteristic, key: "handle")
            let valueHandle = privateHandleValue(for: characteristic, key: "valueHandle")
            let properties = characteristicPropertiesLabel(characteristic.properties)
            AppLogger.shared.log(
                "bleprobe",
                "characteristic discovered",
                metadata: [
                    "service": service.uuid.uuidString,
                    "uuid": characteristic.uuid.uuidString,
                    "handle": handle,
                    "valueHandle": valueHandle,
                    "properties": properties
                ]
            )

            if characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
            if characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
            peripheral.discoverDescriptors(for: characteristic)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverDescriptorsFor characteristic: CBCharacteristic, error: (any Error)?) {
        if let error {
            AppLogger.shared.log(
                "bleprobe",
                "descriptor discovery failed",
                metadata: [
                    "characteristic": characteristic.uuid.uuidString,
                    "error": error.localizedDescription
                ]
            )
            return
        }

        let descriptors = characteristic.descriptors ?? []
        for descriptor in descriptors {
            let handle = privateHandleValue(for: descriptor, key: "handle")
            AppLogger.shared.log(
                "bleprobe",
                "descriptor discovered",
                metadata: [
                    "characteristic": characteristic.uuid.uuidString,
                    "uuid": descriptor.uuid.uuidString,
                    "handle": handle
                ]
            )
            peripheral.readValue(for: descriptor)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        AppLogger.shared.log(
            "bleprobe",
            "characteristic value updated",
            metadata: [
                "uuid": characteristic.uuid.uuidString,
                "service": characteristic.service?.uuid.uuidString ?? "unknown",
                "error": error?.localizedDescription ?? "none",
                "value": hexString(for: characteristic.value)
            ]
        )
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?) {
        AppLogger.shared.log(
            "bleprobe",
            "notification state updated",
            metadata: [
                "uuid": characteristic.uuid.uuidString,
                "service": characteristic.service?.uuid.uuidString ?? "unknown",
                "enabled": String(characteristic.isNotifying),
                "error": error?.localizedDescription ?? "none"
            ]
        )
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor descriptor: CBDescriptor, error: (any Error)?) {
        AppLogger.shared.log(
            "bleprobe",
            "descriptor value updated",
            metadata: [
                "uuid": descriptor.uuid.uuidString,
                "error": error?.localizedDescription ?? "none",
                "value": "\(descriptor.value ?? "nil")"
            ]
        )
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        AppLogger.shared.log(
            "bleprobe",
            "characteristic write completed",
            metadata: [
                "uuid": characteristic.uuid.uuidString,
                "service": characteristic.service?.uuid.uuidString ?? "unknown",
                "error": error?.localizedDescription ?? "none"
            ]
        )
    }
}
