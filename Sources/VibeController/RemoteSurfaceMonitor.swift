import IOKit
import AppKit
import Foundation
import MultitouchSupportShim

@MainActor
protocol RemoteSurfaceMonitorDelegate: AnyObject {
    func remoteSurfaceMonitorDidChangeConnection(isConnected: Bool, deviceDescription: String?)
    func remoteSurfaceMonitorDidDetectMotion(deltaX: CGFloat, deltaY: CGFloat, fingerCount: Int)
    func remoteSurfaceMonitorDidDetectRingPress(_ button: RemoteButton)
    func remoteSurfaceMonitorDidSuppressMotionForRingContact(_ button: RemoteButton)
    func remoteSurfaceMonitorDidEndTouch()
}

@MainActor
final class RemoteSurfaceMonitor {
    weak var delegate: RemoteSurfaceMonitorDelegate?

    private var device: MTSDevice?
    private var reconnectTimer: Timer?
    private var fastReconnectTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var fastReconnectAttemptsRemaining = 0
    private var ringBehavior: RingBehavior = .auto
    private var ringActionsConfigured = false
    private var lastPoint: CGPoint?
    private var lastTouchActivityAt = Date.distantPast
    private var activeFingerCount = 0
    private var touchStartPoint: CGPoint?
    private var touchStartTimestamp: Double?
    private var lastFrameTimestamp: Double?
    private var maximumDistanceFromStart: CGFloat = 0
    private var ringCandidate: RemoteButton?
    private var emittedRingPressForCurrentTouch = false
    private var lastRingEmissionTimestamp: Double?
    private var ringCandidateBaselineZ: CGFloat?
    private var ringClickEmittedForCurrentTouch = false
    private var lastSuppressedRingZone: RemoteButton?
    private var motionActivatedForCurrentTouch = false
    private var motionActivationTimestamp: Double?
    private let ringCandidateTravelThreshold: CGFloat = 0.07
    private let ringPressDebounceInterval: Double = 0.20
    private let centerDeadZoneRadius: CGFloat = 0.14
    private let ringClickAbsoluteZThreshold: CGFloat = 0.28
    private let ringClickDeltaZThreshold: CGFloat = 0.10
    private let motionActivationDistance: CGFloat = 0.018
    // Hard raw-sample spike gate. Frames with per-frame normalized delta
    // above this are discarded entirely (lastPoint stays anchored so the
    // next frame computes against the last sane position). Must be high
    // enough to let a genuine fast flick across the trackpad through — a
    // hard flick at ~60Hz can easily move 0.20–0.30 of the normalized
    // surface in one frame. Previously 0.12, which silently dropped real
    // fast motion. Raised to 0.45 so only truly teleporting driver
    // glitches are rejected.
    private let maximumMotionDeltaPerFrame: CGFloat = 0.45
    // Soft per-frame dispatch ceiling. This is the safety-net clamp that
    // scales deltas (instead of dropping them) when they exceed the
    // ceiling. Must stay permissive enough that fast flicks reach the
    // cursor controller untouched.
    private let maximumDispatchDeltaPerFrame: CGFloat = 0.35
    // After the activation threshold is crossed, cap cursor deltas more
    // aggressively for a short warmup window so the first post-activation
    // frame cannot dispatch a full-scale jump. Clamp instead of drop so
    // we never lose real intent — the frame is just gentler.
    private let motionWarmupDuration: Double = 0.06
    private let warmupDispatchCeiling: CGFloat = 0.03
    private var framesSinceActivation = 0
    private let reconnectInterval: TimeInterval = 2.0
    private let fastReconnectInterval: TimeInterval = 0.5
    private let fastReconnectAttemptCount = 8

    private var monitoring = false
    fileprivate var acceptingFrames: Bool { monitoring && device != nil }

    func start() {
        monitoring = true
        AppLogger.shared.log("surface", "starting multitouch monitor")
        installWakeObserver()
        startReconnectTimer()
        attachToRemote()
    }

    func stop() {
        monitoring = false
        stopReconnectTimer()
        stopFastReconnectSweep()
        removeWakeObserver()
        detachCurrentDevice(reason: "stop")
    }

    func reattachIfNeeded() {
        guard monitoring else { return }
        if let device, !MTDeviceIsRunning(device) {
            AppLogger.shared.log("surface", "reattach requested because multitouch device is not running")
            detachCurrentDevice(reason: "device_not_running")
        }
        if self.device == nil {
            attachToRemote()
        }
        scheduleFastReconnectSweep(reason: "explicit_reattach")
    }

    func updateRingBehavior(_ behavior: RingBehavior, ringActionsConfigured: Bool) {
        self.ringBehavior = behavior
        self.ringActionsConfigured = ringActionsConfigured
        AppLogger.shared.log(
            "surface",
            "ring behavior updated",
            metadata: [
                "behavior": behavior.rawValue,
                "ringActionsConfigured": String(ringActionsConfigured),
                "effectiveBehavior": effectiveRingBehavior.rawValue
            ]
        )
    }

    private func attachToRemote() {
        guard monitoring else { return }
        guard let unmanagedList = MTDeviceCreateList() else { return }
        let devices = unmanagedList.takeRetainedValue() as NSArray

        for case let candidate as MTSDevice in devices {
            guard !MTDeviceIsBuiltIn(candidate) else { continue }
            let service = remoteService(candidate)
            guard service != 0 else { continue }
            // The BLE touch service carries ProductID only; VendorID lives on its parent HID device.
            func property(_ key: String) -> Any? {
                IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            }
            guard RemoteIdentity.matches(vendor: property("VendorID") as? Int,
                                         productID: property("ProductID") as? Int,
                                         product: property("Product") as? String) else {
                continue
            }

            if let device, CFEqual(device, candidate) {
                if MTDeviceIsRunning(candidate) {
                    AppLogger.shared.log(
                        "surface",
                        "multitouch device already attached",
                        metadata: ["device": debugDescription(for: candidate)]
                    )
                    stopFastReconnectSweep()
                    return
                }
                detachCurrentDevice(reason: "restart_existing_device")
            } else if device != nil {
                detachCurrentDevice(reason: "switch_device")
            }

            self.device = candidate
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            MTRegisterContactFrameCallbackWithRefcon(candidate, remoteSurfaceCallback, refcon)
            guard MTDeviceStart(candidate, 0) == 0 else {
                MTUnregisterContactFrameCallback(candidate, remoteSurfaceCallback)
                self.device = nil
                continue
            }
            lastTouchActivityAt = Date()
            AppLogger.shared.log("surface", "device attached", metadata: ["device": debugDescription(for: candidate)])
            delegate?.remoteSurfaceMonitorDidChangeConnection(
                isConnected: true,
                deviceDescription: debugDescription(for: candidate)
            )
            stopFastReconnectSweep()
            return
        }

        AppLogger.shared.log("surface", "no external multitouch device found")
        delegate?.remoteSurfaceMonitorDidChangeConnection(isConnected: false, deviceDescription: nil)
        scheduleFastReconnectSweep(reason: "device_not_found")
    }

    fileprivate func handleFrame(touches: [MTSTouch], timestamp: Double) {
        let effectiveRingBehavior = self.effectiveRingBehavior
        lastFrameTimestamp = timestamp
        lastTouchActivityAt = Date()
        guard !touches.isEmpty else {
            emitRingPressIfNeeded()
            activeFingerCount = 0
            lastPoint = nil
            touchStartPoint = nil
            touchStartTimestamp = nil
            lastFrameTimestamp = nil
            maximumDistanceFromStart = 0
            ringCandidate = nil
            emittedRingPressForCurrentTouch = false
            ringCandidateBaselineZ = nil
            ringClickEmittedForCurrentTouch = false
            lastSuppressedRingZone = nil
            motionActivatedForCurrentTouch = false
            motionActivationTimestamp = nil
            framesSinceActivation = 0
            AppLogger.shared.log("surface", "touch session ended")
            emitRingTapIfNeeded()
            delegate?.remoteSurfaceMonitorDidEndTouch()
            return
        }

        activeFingerCount = touches.count
        let primaryTouch = touches[0]
        let point = CGPoint(
            x: CGFloat(primaryTouch.normalizedVector.position.x),
            y: CGFloat(primaryTouch.normalizedVector.position.y)
        )
        let zTotal = CGFloat(primaryTouch.zTotal)

        if touchStartPoint == nil {
            touchStartPoint = point
            touchStartTimestamp = timestamp
            maximumDistanceFromStart = 0
            motionActivatedForCurrentTouch = false
            motionActivationTimestamp = nil
            framesSinceActivation = 0
            ringCandidate = effectiveRingBehavior == .ringActions ? classifyRingZone(for: point) : nil
            if let ringCandidate {
                ringCandidateBaselineZ = zTotal
                AppLogger.shared.log(
                    "surface",
                    "ring candidate started",
                    metadata: [
                        "button": ringCandidate.rawValue,
                        "x": String(format: "%.4f", point.x),
                        "y": String(format: "%.4f", point.y),
                        "state": String(primaryTouch.state.rawValue),
                        "zTotal": String(format: "%.4f", zTotal),
                        "majorAxis": String(format: "%.4f", CGFloat(primaryTouch.majorAxis)),
                        "minorAxis": String(format: "%.4f", CGFloat(primaryTouch.minorAxis))
                    ]
                )
            }
        } else if let touchStartPoint {
            let distance = hypot(point.x - touchStartPoint.x, point.y - touchStartPoint.y)
            maximumDistanceFromStart = max(maximumDistanceFromStart, distance)
            if ringCandidate != nil, maximumDistanceFromStart > ringCandidateTravelThreshold {
                AppLogger.shared.log(
                    "surface",
                    "ring candidate cancelled",
                    metadata: [
                        "travel": String(format: "%.4f", maximumDistanceFromStart)
                    ]
                )
                ringCandidate = nil
            }
        }

        let currentRingZone = classifyRingZone(for: point)
        if effectiveRingBehavior != .trackpad,
           touches.count == 1,
           let currentRingZone,
           currentRingZone != lastSuppressedRingZone {
            AppLogger.shared.log(
                "surface",
                "motion suppressed because touch is in ring zone",
                metadata: [
                    "button": currentRingZone.rawValue,
                    "x": String(format: "%.4f", point.x),
                    "y": String(format: "%.4f", point.y)
                ]
            )
            delegate?.remoteSurfaceMonitorDidSuppressMotionForRingContact(currentRingZone)
            lastSuppressedRingZone = currentRingZone
        } else if touches.count != 1 || currentRingZone == nil || effectiveRingBehavior == .trackpad {
            lastSuppressedRingZone = nil
        }

        if let ringCandidate {
            AppLogger.shared.log(
                "surface",
                "ring candidate sample",
                metadata: [
                    "button": ringCandidate.rawValue,
                    "state": String(primaryTouch.state.rawValue),
                    "zTotal": String(format: "%.4f", zTotal),
                    "majorAxis": String(format: "%.4f", CGFloat(primaryTouch.majorAxis)),
                    "minorAxis": String(format: "%.4f", CGFloat(primaryTouch.minorAxis)),
                    "travel": String(format: "%.4f", maximumDistanceFromStart)
                ]
            )
            maybeEmitRingClick(
                button: ringCandidate,
                point: point,
                zTotal: zTotal,
                state: primaryTouch.state.rawValue
            )
        }

        // `lastPoint` is updated explicitly at each trusted return path below
        // (not via defer) so that rejected spike frames do not corrupt the
        // anchor against which the next real frame computes its delta.
        guard let lastPoint else {
            self.lastPoint = point
            return
        }
        let deltaX = point.x - lastPoint.x
        let deltaY = point.y - lastPoint.y
        let deltaMagnitude = hypot(deltaX, deltaY)
        AppLogger.shared.log(
            "surface",
            "motion",
            metadata: [
                "fingers": String(touches.count),
                "dx": String(format: "%.5f", deltaX),
                "dy": String(format: "%.5f", deltaY)
            ]
        )

        if ringCandidate != nil {
            // Ring candidate gesture — trust the sample so that when the
            // candidate later cancels the next frame computes against a
            // recent position.
            self.lastPoint = point
            return
        }
        if effectiveRingBehavior == .disabled, touches.count == 1, currentRingZone != nil {
            AppLogger.shared.log("surface", "motion skipped because ring is disabled")
            self.lastPoint = point
            return
        }
        if !motionActivatedForCurrentTouch {
            guard maximumDistanceFromStart >= motionActivationDistance else {
                AppLogger.shared.log(
                    "surface",
                    "motion ignored until touch activation threshold is crossed",
                    metadata: [
                        "travel": String(format: "%.5f", maximumDistanceFromStart),
                        "threshold": String(format: "%.5f", motionActivationDistance)
                    ]
                )
                self.lastPoint = point
                return
            }
            let activationTravel = maximumDistanceFromStart
            motionActivatedForCurrentTouch = true
            motionActivationTimestamp = timestamp
            framesSinceActivation = 0
            touchStartPoint = point
            maximumDistanceFromStart = 0
            self.lastPoint = point
            AppLogger.shared.log(
                "surface",
                "touch motion activated",
                metadata: [
                    "travel": String(format: "%.5f", activationTravel)
                ]
            )
            return
        }
        guard deltaMagnitude <= maximumMotionDeltaPerFrame else {
            // Do NOT update lastPoint here. Treat the spike frame as "did not
            // happen" and keep lastPoint anchored at the last good position so
            // the next real frame computes a delta against the last sane point.
            // Previously we updated lastPoint which caused the frame AFTER a
            // spike to dispatch a bogus "correction back to reality" delta —
            // that was the actual source of mid-gesture cursor jumps after
            // multitouch driver glitches.
            AppLogger.shared.log(
                "surface",
                "motion spike ignored",
                metadata: [
                    "dx": String(format: "%.5f", deltaX),
                    "dy": String(format: "%.5f", deltaY),
                    "magnitude": String(format: "%.5f", deltaMagnitude),
                    "threshold": String(format: "%.5f", maximumMotionDeltaPerFrame)
                ]
            )
            return
        }
        if effectiveRingBehavior == .ringActions, touches.count == 1, let currentRingZone {
            AppLogger.shared.log(
                "surface",
                "motion skipped while ring contact is active",
                metadata: [
                    "ringZone": currentRingZone.rawValue
                ]
            )
            self.lastPoint = point
            return
        }

        framesSinceActivation += 1

        // Compute a per-frame dispatch ceiling. Outside the warmup window the
        // ceiling is `maximumDispatchDeltaPerFrame`; during warmup (~100ms
        // right after activation) it starts at the stricter `warmupDispatchCeiling`
        // to prevent a full-scale jump on the first frame after the activation
        // gate opens, and relaxes linearly back to the normal ceiling by the
        // end of the warmup window.
        var dispatchCeiling = maximumDispatchDeltaPerFrame
        var warmupRamp: Double = 1.0
        var warmupElapsed: Double = 0
        if let activationTs = motionActivationTimestamp {
            let elapsed = timestamp - activationTs
            warmupElapsed = elapsed
            if elapsed < motionWarmupDuration {
                warmupRamp = max(0, min(1, elapsed / motionWarmupDuration))
                let range = maximumDispatchDeltaPerFrame - warmupDispatchCeiling
                dispatchCeiling = warmupDispatchCeiling + range * CGFloat(warmupRamp)
            }
        }

        var dispatchDeltaX = deltaX
        var dispatchDeltaY = deltaY
        let magnitude = hypot(dispatchDeltaX, dispatchDeltaY)
        if magnitude > dispatchCeiling, magnitude > 0 {
            let scale = dispatchCeiling / magnitude
            dispatchDeltaX *= scale
            dispatchDeltaY *= scale
            AppLogger.shared.log(
                "surface",
                "motion clamped",
                metadata: [
                    "framesSinceActivation": String(framesSinceActivation),
                    "warmupElapsed": String(format: "%.3f", warmupElapsed),
                    "warmupRamp": String(format: "%.2f", warmupRamp),
                    "ceiling": String(format: "%.5f", dispatchCeiling),
                    "rawMagnitude": String(format: "%.5f", magnitude),
                    "rawDx": String(format: "%.5f", deltaX),
                    "rawDy": String(format: "%.5f", deltaY),
                    "outDx": String(format: "%.5f", dispatchDeltaX),
                    "outDy": String(format: "%.5f", dispatchDeltaY)
                ]
            )
        }

        // Trusted sample — update the anchor for the next frame.
        self.lastPoint = point
        delegate?.remoteSurfaceMonitorDidDetectMotion(deltaX: dispatchDeltaX, deltaY: dispatchDeltaY, fingerCount: touches.count)
    }

    private func detachCurrentDevice(reason: String) {
        guard let device else { return }
        MTUnregisterContactFrameCallback(device, remoteSurfaceCallback)
        _ = MTDeviceStop(device)
        self.device = nil
        AppLogger.shared.log(
            "surface",
            "device detached",
            metadata: [
                "reason": reason,
                "device": debugDescription(for: device)
            ]
        )
        delegate?.remoteSurfaceMonitorDidChangeConnection(isConnected: false, deviceDescription: nil)
    }

    private func installWakeObserver() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.monitoring else { return }
                AppLogger.shared.log("surface", "system wake detected")
                self.detachCurrentDevice(reason: "system_wake")
                self.attachToRemote()
                self.scheduleFastReconnectSweep(reason: "system_wake")
            }
        }
    }

    private func removeWakeObserver() {
        guard let wakeObserver else { return }
        NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        self.wakeObserver = nil
    }

    private func startReconnectTimer() {
        guard reconnectTimer == nil else { return }
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: reconnectInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.performReconnectHealthCheck(reason: "periodic")
            }
        }
    }

    private func stopReconnectTimer() {
        reconnectTimer?.invalidate()
        reconnectTimer = nil
    }

    private func scheduleFastReconnectSweep(reason: String) {
        fastReconnectAttemptsRemaining = fastReconnectAttemptCount
        if fastReconnectTimer == nil {
            fastReconnectTimer = Timer.scheduledTimer(withTimeInterval: fastReconnectInterval, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.performFastReconnectSweep()
                }
            }
        }
        AppLogger.shared.log(
            "surface",
            "scheduled fast reconnect sweep",
            metadata: [
                "reason": reason,
                "attempts": String(fastReconnectAttemptCount)
            ]
        )
    }

    private func stopFastReconnectSweep() {
        fastReconnectTimer?.invalidate()
        fastReconnectTimer = nil
        fastReconnectAttemptsRemaining = 0
    }

    private func performFastReconnectSweep() {
        guard fastReconnectAttemptsRemaining > 0 else {
            stopFastReconnectSweep()
            return
        }
        fastReconnectAttemptsRemaining -= 1
        performReconnectHealthCheck(reason: "fast_sweep")
        if fastReconnectAttemptsRemaining == 0 {
            stopFastReconnectSweep()
        }
    }

    private func performReconnectHealthCheck(reason: String) {
        if let device, !MTDeviceIsRunning(device) {
            AppLogger.shared.log(
                "surface",
                "health check restarting stopped multitouch device",
                metadata: [
                    "reason": reason,
                    "device": debugDescription(for: device)
                ]
            )
            detachCurrentDevice(reason: "health_check_restart")
            attachToRemote()
            return
        }

        guard device == nil else {
            AppLogger.shared.log(
                "surface",
                "health check ok",
                metadata: [
                    "reason": reason,
                    "secondsSinceTouch": String(format: "%.2f", Date().timeIntervalSince(lastTouchActivityAt))
                ]
            )
            return
        }

        AppLogger.shared.log("surface", "health check attempting attach", metadata: ["reason": reason])
        attachToRemote()
    }

    private func emitRingPressIfNeeded() {
        // Release is now informational only. Ring presses are emitted on touch begin
        // because the remote keeps contact alive long enough to make release-based
        // classification unreliable.
        if ringCandidate != nil, !emittedRingPressForCurrentTouch {
            AppLogger.shared.log(
                "surface",
                "ring press rejected",
                metadata: [
                    "reason": "no_begin_emission",
                    "travel": String(format: "%.4f", maximumDistanceFromStart)
                ]
            )
        }
    }

    private func emitRingTapIfNeeded() {
        guard effectiveRingBehavior == .ringActions else { return }
        guard let ringCandidate else { return }
        guard !emittedRingPressForCurrentTouch else { return }
        guard maximumDistanceFromStart <= ringCandidateTravelThreshold else { return }

        AppLogger.shared.log(
            "surface",
            "ring tap detected",
            metadata: [
                "button": ringCandidate.rawValue,
                "travel": String(format: "%.4f", maximumDistanceFromStart)
            ]
        )
        maybeEmitRingPress(button: ringCandidate, timestamp: lastFrameTimestamp ?? 0, point: touchStartPoint ?? .zero)
    }

    private func classifyRingZone(for point: CGPoint) -> RemoteButton? {
        let centeredX = point.x - 0.5
        let centeredY = point.y - 0.5
        let radius = hypot(centeredX, centeredY)
        guard radius >= centerDeadZoneRadius else {
            return nil
        }

        if abs(centeredX) > abs(centeredY) {
            return centeredX < 0 ? .ringLeft : .ringRight
        }

        return centeredY < 0 ? .ringDown : .ringUp
    }

    private func maybeEmitRingPress(button: RemoteButton, timestamp: Double, point: CGPoint) {
        guard !emittedRingPressForCurrentTouch else { return }
        if let lastRingEmissionTimestamp, timestamp - lastRingEmissionTimestamp < ringPressDebounceInterval {
            AppLogger.shared.log(
                "surface",
                "ring press rejected",
                metadata: [
                    "reason": "debounced",
                    "button": button.rawValue
                ]
            )
            return
        }

        emittedRingPressForCurrentTouch = true
        lastRingEmissionTimestamp = timestamp
        AppLogger.shared.log(
            "surface",
            "ring press detected",
            metadata: [
                "button": button.rawValue,
                "x": String(format: "%.4f", point.x),
                "y": String(format: "%.4f", point.y),
                "phase": "begin"
            ]
        )
        delegate?.remoteSurfaceMonitorDidDetectRingPress(button)
    }

    private func maybeEmitRingClick(button: RemoteButton, point: CGPoint, zTotal: CGFloat, state: UInt32) {
        guard effectiveRingBehavior == .ringActions else { return }
        guard !ringClickEmittedForCurrentTouch else { return }
        let baseline = ringCandidateBaselineZ ?? zTotal
        let deltaZ = zTotal - baseline
        guard zTotal >= ringClickAbsoluteZThreshold || deltaZ >= ringClickDeltaZThreshold else {
            return
        }

        ringClickEmittedForCurrentTouch = true
        AppLogger.shared.log(
            "surface",
            "ring click detected",
            metadata: [
                "button": button.rawValue,
                "x": String(format: "%.4f", point.x),
                "y": String(format: "%.4f", point.y),
                "state": String(state),
                "zTotal": String(format: "%.4f", zTotal),
                "baselineZ": String(format: "%.4f", baseline),
                "deltaZ": String(format: "%.4f", deltaZ)
            ]
        )
        maybeEmitRingPress(button: button, timestamp: lastFrameTimestamp ?? 0, point: point)
    }

    private func debugDescription(for device: MTSDevice) -> String {
        "Siri Remote"
    }

    private var effectiveRingBehavior: RingBehavior {
        switch ringBehavior {
        case .auto:
            return ringActionsConfigured ? .ringActions : .trackpad
        case .ringActions:
            return ringActionsConfigured ? .ringActions : .trackpad
        case .trackpad:
            return .trackpad
        case .disabled:
            return .disabled
        }
    }
}

private func remoteSurfaceCallback(device: MTSDevice?, touches: UnsafeMutablePointer<MTSTouch>?, numTouches: Int, timestamp: Double, frame: Int, refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let monitor = Unmanaged<RemoteSurfaceMonitor>.fromOpaque(refcon).takeUnretainedValue()
    let touchSnapshot: [MTSTouch]
    if let touches, numTouches > 0 {
        touchSnapshot = Array(UnsafeBufferPointer(start: touches, count: numTouches))
    } else {
        touchSnapshot = []
    }
    Task { @MainActor in
        guard monitor.acceptingFrames else { return }
        monitor.handleFrame(touches: touchSnapshot, timestamp: timestamp)
    }
}
