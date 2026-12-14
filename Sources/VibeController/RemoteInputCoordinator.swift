import AppKit
import Foundation

@MainActor
final class RemoteInputCoordinator: RemoteSurfaceMonitorDelegate {
    private let configurationStore: ConfigurationStore
    private let cursorController: CursorController
    private let actionDispatcher: any ActionOutput
    private let hidMonitor: any ButtonInput
    private let surfaceMonitor: any TouchInput
    private let overrideProvider: RadialLabelsOverrideProvider?

    private(set) var configuration: AppConfiguration
    private(set) var isListening = false
    var isConnected: Bool { hidConnected || surfaceConnected }
    private var pressedButtons = Set<RemoteButton>()
    private var selectPressDate: Date?
    private var dragThreshold: TimeInterval = 0.25
    private var dragStarted = false
    private var hidConnected = false
    private var surfaceConnected = false
    private var longPressWorkItems: [RemoteButton: DispatchWorkItem] = [:]
    private var longPressTriggered = Set<RemoteButton>()
    private var radialOverlayController: RadialOverlayController?
    private var radialOverlayActive = false
    // Buttons whose press was consumed by the radial overlay; their release
    // must be swallowed so the configured mapping does not also fire.
    private var overlayConsumedButtons = Set<RemoteButton>()

    var onConnectionChanged: ((Bool) -> Void)?
    var onHIDDebugDevicesChanged: (([String]) -> Void)?
    var onSurfaceDebugChanged: ((String?) -> Void)?
    var onTouchActivityChanged: ((String) -> Void)?
    var onButtonActivityChanged: ((String) -> Void)?
    var onButtonStateChanged: ((RemoteButton, Bool) -> Void)?
    var onConfigurationChanged: ((AppConfiguration) -> Void)?

    init(
        configurationStore: ConfigurationStore,
        cursorController: CursorController,
        actionDispatcher: any ActionOutput,
        hidMonitor: any ButtonInput,
        surfaceMonitor: any TouchInput,
        overrideProvider: RadialLabelsOverrideProvider? = nil
    ) {
        self.configurationStore = configurationStore
        self.cursorController = cursorController
        self.actionDispatcher = actionDispatcher
        self.hidMonitor = hidMonitor
        self.surfaceMonitor = surfaceMonitor
        self.overrideProvider = overrideProvider
        self.configuration = configurationStore.load()

        self.hidMonitor.onButtonEvent = { [weak self] button, pressed in
            guard self?.isListening == true else { return }
            self?.handleButton(button, pressed: pressed)
        }
        self.hidMonitor.onConnectionChanged = { [weak self] connected in
            if !connected { self?.cancelPendingInput() }
            self?.hidConnected = connected
            self?.publishConnectionState()
            if connected {
                self?.surfaceMonitor.reattachIfNeeded()
            }
        }
        self.hidMonitor.onDebugDevicesChanged = { [weak self] devices in
            self?.onHIDDebugDevicesChanged?(devices)
        }
        self.surfaceMonitor.delegate = self
        updateSurfaceMonitorConfiguration()
    }

    func start() {
        guard !isListening else { return }
        isListening = true
        AppLogger.shared.log("coordinator", "starting input coordinator")
        hidMonitor.start()
        surfaceMonitor.start()
    }

    private func cancelPendingInput() {
        for work in longPressWorkItems.values { work.cancel() }
        longPressWorkItems.removeAll()
        longPressTriggered.removeAll()
        for button in pressedButtons { onButtonStateChanged?(button, false) }
        pressedButtons.removeAll()
        selectPressDate = nil
        if dragStarted { cursorController.endDrag() }
        dragStarted = false
        cursorController.resetMotionAccumulation()
    }

    func stop() {
        guard isListening else { return }
        isListening = false
        cancelPendingInput()
        AppLogger.shared.log("coordinator", "stopping input coordinator")
        surfaceMonitor.stop()
        hidMonitor.stop()
    }

    func updateMapping(button: RemoteButton, pressType: ButtonPressType, mapping: ButtonMapping) {
        switch pressType {
        case .shortPress:
            configuration.buttonMappings[button] = mapping
        case .longPress:
            configuration.longPressMappings[button] = mapping
        }
        configurationStore.save(configuration)
        updateSurfaceMonitorConfiguration()
        onConfigurationChanged?(configuration)
        AppLogger.shared.log(
            "coordinator",
            "mapping updated",
            metadata: [
                "button": button.rawValue,
                "pressType": pressType.rawValue,
                "mappingKind": mapping.kind.rawValue,
                "mappingTitle": mapping.title
            ]
        )
    }

    func updateCursorMultiplier(_ multiplier: Double) {
        let clampedMultiplier = min(
            max(multiplier, AppConfiguration.minimumCursorMultiplier),
            AppConfiguration.maximumCursorMultiplier
        )
        configuration.cursorScale = AppConfiguration.baseCursorScale * CGFloat(clampedMultiplier)
        configurationStore.save(configuration)
        onConfigurationChanged?(configuration)
        AppLogger.shared.log(
            "coordinator",
            "cursor multiplier updated",
            metadata: [
                "multiplier": String(format: "%.2f", clampedMultiplier),
                "cursorScale": String(format: "%.2f", configuration.cursorScale)
            ]
        )
    }

    func updateScrollScale(_ scale: Double) {
        let clampedScale = max(scale, 1.0)
        configuration.scrollScale = CGFloat(clampedScale)
        configurationStore.save(configuration)
        onConfigurationChanged?(configuration)
        AppLogger.shared.log(
            "coordinator",
            "scroll scale updated",
            metadata: ["scrollScale": String(format: "%.2f", clampedScale)]
        )
    }

    func updateLongPressDuration(_ duration: Double) {
        let clampedDuration = min(
            max(duration, AppConfiguration.minimumLongPressDuration),
            AppConfiguration.maximumLongPressDuration
        )
        configuration.longPressDuration = clampedDuration
        configurationStore.save(configuration)
        onConfigurationChanged?(configuration)
        AppLogger.shared.log(
            "coordinator",
            "long press duration updated",
            metadata: [
                "duration": String(format: "%.2f", clampedDuration)
            ]
        )
    }

    func setRadialOverlayController(_ controller: RadialOverlayController) {
        self.radialOverlayController = controller
        // Mouse click on the overlay's centre circle should behave exactly
        // like pressing the physical Siri Remote Select button while the
        // overlay is visible: left click at the cursor and dismiss.
        controller.onCenterClicked = { [weak self] in
            self?.simulateSelectPressFromMouse()
        }
    }

    /// Public entry for the debug harness to invoke the same center-click
    /// behaviour the overlay fires when the user clicks its centre circle.
    /// Spawns the overlay at the cursor first if it is not already active.
    func debugSimulateOverlayCenterClick() {
        if !radialOverlayActive {
            spawnRadialOverlayAtCursor()
        }
        simulateSelectPressFromMouse()
    }

    /// Called when the user clicks the centre of the radial overlay with the
    /// mouse. Mirrors the `handleSelect(pressed: true)` path for the case
    /// where `radialOverlayActive` is true, without going through the HID
    /// button plumbing.
    private func simulateSelectPressFromMouse() {
        guard radialOverlayActive else { return }
        cursorController.leftClick()
        radialOverlayController?.dismiss()
        radialOverlayActive = false
        selectPressDate = nil
        dragStarted = false
        AppLogger.shared.log("coordinator", "overlay centre click simulated select press")
    }

    func spawnRadialOverlayAtCursor() {
        radialOverlayActive = true
        radialOverlayController?.show(
            at: NSEvent.mouseLocation,
            labels: effectiveRadialLabels(),
            size: configuration.radialOverlaySize
        )
        AppLogger.shared.log("coordinator", "radial overlay spawned from playground")
    }

    /// Returns the labels to use for the next overlay show. The dynamic
    /// override file takes precedence over the user's stored manual config
    /// when present and decodable; otherwise the stored labels are used.
    /// Read-through only — never persists the override into `configuration`.
    private func effectiveRadialLabels() -> RadialLabels {
        let inherited = configuration.radialLabels.pressReturnAfterPaste
        if let override = overrideProvider?.currentOverride(inheritedPressReturn: inherited) {
            AppLogger.shared.log(
                "coordinator",
                "using radial labels override",
                metadata: [
                    "source": override.source,
                    "pressReturnAfterPaste": String(override.labels.pressReturnAfterPaste)
                ]
            )
            return override.labels
        }
        return configuration.radialLabels
    }

    func updateRadialLabels(_ labels: RadialLabels) {
        configuration.radialLabels = labels
        configurationStore.save(configuration)
        onConfigurationChanged?(configuration)
        AppLogger.shared.log(
            "coordinator",
            "radial labels updated",
            metadata: ["pressReturnAfterPaste": String(labels.pressReturnAfterPaste)]
        )
    }

    func updateRadialOverlaySize(_ size: CGFloat) {
        let clamped = min(
            max(size, AppConfiguration.minimumRadialOverlaySize),
            AppConfiguration.maximumRadialOverlaySize
        )
        configuration.radialOverlaySize = clamped
        configurationStore.save(configuration)
        onConfigurationChanged?(configuration)
        AppLogger.shared.log(
            "coordinator",
            "radial overlay size updated",
            metadata: ["size": String(format: "%.0f", clamped)]
        )
    }

    func updateRingBehavior(_ behavior: RingBehavior) {
        configuration.ringBehavior = behavior
        configurationStore.save(configuration)
        updateSurfaceMonitorConfiguration()
        onConfigurationChanged?(configuration)
        AppLogger.shared.log(
            "coordinator",
            "ring behavior updated",
            metadata: [
                "behavior": behavior.rawValue,
                "ringActionsConfigured": String(hasActiveRingMappings)
            ]
        )
    }

    private func handleButton(_ button: RemoteButton, pressed: Bool) {
        if pressed {
            guard pressedButtons.insert(button).inserted else { return }
        } else {
            guard pressedButtons.remove(button) != nil else { return }
        }
        surfaceMonitor.reattachIfNeeded()
        onButtonActivityChanged?("\(button.rawValue): \(pressed ? "down" : "up")")
        onButtonStateChanged?(button, pressed)
        AppLogger.shared.log("coordinator", "button activity", metadata: ["button": button.rawValue, "pressed": String(pressed)])

        if button == .select {
            handleSelect(pressed: pressed)
            return
        }

        // Menu (back) dismisses the radial overlay without performing any action.
        if radialOverlayActive, button == .menu, pressed {
            radialOverlayController?.dismiss()
            radialOverlayActive = false
            overlayConsumedButtons.insert(.menu)
            AppLogger.shared.log("coordinator", "menu press dismissed radial overlay")
            return
        }

        if radialOverlayActive, [.ringUp, .ringDown, .ringLeft, .ringRight].contains(button), pressed {
            radialOverlayController?.selectDirection(button)
            radialOverlayActive = false
            overlayConsumedButtons.insert(button)
            AppLogger.shared.log("coordinator", "ring press consumed by radial overlay", metadata: ["button": button.rawValue])
            return
        }

        // If the overlay is already up and the user re-presses any button that
        // is itself mapped to .radialOverlay (short press), treat that press as
        // a dismiss. Without this guard, dispatchConfiguredMapping would just
        // re-show the overlay, which makes the "toggle with the same button"
        // gesture impossible. Mark the button consumed so the release edge
        // does not fall through into the short-press dispatch below.
        if radialOverlayActive,
           pressed,
           mapping(for: button, pressType: .shortPress).kind == .radialOverlay {
            radialOverlayController?.dismiss()
            radialOverlayActive = false
            overlayConsumedButtons.insert(button)
            cancelLongPress(for: button)
            AppLogger.shared.log(
                "coordinator",
                "radial-overlay button press dismissed active overlay",
                metadata: ["button": button.rawValue]
            )
            return
        }

        // Swallow the release edge of any button whose press was consumed by
        // the overlay — otherwise the configured short-press mapping would
        // fire on release (e.g. ring-up opens an app after selecting a label).
        if !pressed, overlayConsumedButtons.remove(button) != nil {
            cancelLongPress(for: button)
            AppLogger.shared.log(
                "coordinator",
                "release swallowed because press was consumed by radial overlay",
                metadata: ["button": button.rawValue]
            )
            return
        }

        if pressed {
            scheduleLongPressIfNeeded(for: button)
            return
        }

        cancelLongPress(for: button)
        if longPressTriggered.remove(button) != nil {
            AppLogger.shared.log(
                "coordinator",
                "short press skipped because long press already fired",
                metadata: ["button": button.rawValue]
            )
            return
        }

        dispatchConfiguredMapping(for: button, pressType: .shortPress, source: "button")
    }

    private func handleSelect(pressed: Bool) {
        if pressed {
            // If overlay is currently showing, Select performs a regular left
            // click at the cursor and dismisses the overlay. The matching
            // release is swallowed below by the `selectPressDate == nil` guard.
            if radialOverlayActive {
                cursorController.leftClick()
                radialOverlayController?.dismiss()
                radialOverlayActive = false
                selectPressDate = nil
                dragStarted = false
                AppLogger.shared.log("coordinator", "select click dismissed radial overlay")
                return
            }

            let pressDate = Date()
            selectPressDate = pressDate
            dragStarted = false
            scheduleLongPressIfNeeded(for: .select)

            if longPressMapping(for: .select).kind == .none, mapping(for: .select, pressType: .shortPress).kind == .leftClick {
                DispatchQueue.main.asyncAfter(deadline: .now() + dragThreshold) { [weak self] in
                    guard let self else {
                        return
                    }
                    guard self.selectPressDate == pressDate, !self.dragStarted else { return }

                    self.dragStarted = true
                    self.cursorController.beginDrag()
                }
            }
            return
        }

        guard selectPressDate != nil else { return }
        selectPressDate = nil
        cancelLongPress(for: .select)

        if longPressTriggered.remove(.select) != nil {
            // Long press already opened the radial overlay - releasing Select
            // must NOT dismiss it. The overlay stays open until the user
            // either picks a ring direction or presses Select again to cancel.
            dragStarted = false
            AppLogger.shared.log(
                "coordinator",
                "select released after long press; radial overlay remains visible"
            )
            return
        }

        if dragStarted {
            cursorController.endDrag()
            dragStarted = false
            return
        }

        dispatchConfiguredMapping(for: .select, pressType: .shortPress, source: "button")
    }

    func remoteSurfaceMonitorDidDetectMotion(deltaX: CGFloat, deltaY: CGFloat, fingerCount: Int) {
        guard isListening, deltaX.isFinite, deltaY.isFinite, fingerCount > 0 else { return }
        onTouchActivityChanged?(
            String(
                format: "fingers: %d, dx: %.4f, dy: %.4f",
                fingerCount,
                deltaX,
                deltaY
            )
        )
        if fingerCount >= 2 {
            AppLogger.shared.log("coordinator", "dispatching scroll gesture")
            cursorController.scroll(
                deltaX: Int32(-deltaX * configuration.scrollScale),
                deltaY: Int32(deltaY * configuration.scrollScale)
            )
            return
        }

        let scaledDeltaX = deltaX * configuration.cursorScale
        let scaledDeltaY = deltaY * configuration.cursorScale
        AppLogger.shared.log(
            "coordinator",
            "dispatching cursor movement",
            metadata: [
                "rawDx": String(format: "%.5f", deltaX),
                "rawDy": String(format: "%.5f", deltaY),
                "scaledDx": String(format: "%.3f", scaledDeltaX),
                "scaledDy": String(format: "%.3f", scaledDeltaY)
            ]
        )
        cursorController.move(
            deltaX: scaledDeltaX,
            deltaY: scaledDeltaY
        )
    }

    func remoteSurfaceMonitorDidDetectRingPress(_ button: RemoteButton) {
        guard isListening else { return }
        if radialOverlayActive {
            radialOverlayController?.selectDirection(button)
            radialOverlayActive = false
            AppLogger.shared.log("coordinator", "ring press routed to radial overlay", metadata: ["button": button.rawValue])
            return
        }

        onButtonActivityChanged?("\(button.rawValue): synthetic")
        onButtonStateChanged?(button, true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.onButtonStateChanged?(button, false)
        }
        AppLogger.shared.log("coordinator", "synthetic ring button", metadata: ["button": button.rawValue])
        dispatchConfiguredMapping(for: button, pressType: .shortPress, source: "syntheticRing")
    }

    func remoteSurfaceMonitorDidSuppressMotionForRingContact(_ button: RemoteButton) {
        cursorController.resetMotionAccumulation()
        AppLogger.shared.log(
            "coordinator",
            "ring contact engaged motion clutch",
            metadata: ["button": button.rawValue]
        )
    }

    func remoteSurfaceMonitorDidEndTouch() {
        onTouchActivityChanged?("idle")
        cursorController.resetMotionAccumulation()
        AppLogger.shared.log("coordinator", "touch idle")
    }

    func remoteSurfaceMonitorDidChangeConnection(isConnected: Bool, deviceDescription: String?) {
        surfaceConnected = isConnected
        onSurfaceDebugChanged?(deviceDescription)
        AppLogger.shared.log(
            "coordinator",
            "surface connection changed",
            metadata: [
                "connected": String(isConnected),
                "device": deviceDescription ?? "none"
            ]
        )
        publishConnectionState()
    }

    private func publishConnectionState() {
        AppLogger.shared.log(
            "coordinator",
            "overall connection changed",
            metadata: [
                "hid": String(hidConnected),
                "surface": String(surfaceConnected)
            ]
        )
        onConnectionChanged?(hidConnected || surfaceConnected)
    }

    private func updateSurfaceMonitorConfiguration() {
        surfaceMonitor.updateRingBehavior(configuration.ringBehavior, ringActionsConfigured: hasActiveRingMappings)
    }

    private var hasActiveRingMappings: Bool {
        let ringButtons: [RemoteButton] = [.ringUp, .ringDown, .ringLeft, .ringRight]
        for button in ringButtons {
            if (configuration.buttonMappings[button] ?? .none).kind != .none {
                return true
            }
            if (configuration.longPressMappings[button] ?? .none).kind != .none {
                return true
            }
        }
        return false
    }

    private func mapping(for button: RemoteButton, pressType: ButtonPressType) -> ButtonMapping {
        switch pressType {
        case .shortPress:
            return configuration.buttonMappings[button] ?? .none
        case .longPress:
            return longPressMapping(for: button)
        }
    }

    private func longPressMapping(for button: RemoteButton) -> ButtonMapping {
        configuration.longPressMappings[button] ?? .none
    }

    private func scheduleLongPressIfNeeded(for button: RemoteButton) {
        cancelLongPress(for: button)
        let mapping = longPressMapping(for: button)
        guard mapping.kind != .none else {
            AppLogger.shared.log("coordinator", "long press not scheduled because mapping is none", metadata: ["button": button.rawValue])
            return
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.longPressWorkItems[button] = nil
            self.longPressTriggered.insert(button)
            self.dispatchConfiguredMapping(for: button, pressType: .longPress, source: "button")
        }
        longPressWorkItems[button] = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + configuration.longPressDuration, execute: workItem)
        AppLogger.shared.log(
            "coordinator",
            "scheduled long press",
            metadata: [
                "button": button.rawValue,
                "duration": String(format: "%.2f", configuration.longPressDuration)
            ]
        )
    }

    private func cancelLongPress(for button: RemoteButton) {
        longPressWorkItems[button]?.cancel()
        longPressWorkItems[button] = nil
    }

    private func dispatchConfiguredMapping(for button: RemoteButton, pressType: ButtonPressType, source: String) {
        let mapping = mapping(for: button, pressType: pressType)

        if mapping.kind == .radialOverlay {
            radialOverlayActive = true
            radialOverlayController?.show(
                at: NSEvent.mouseLocation,
                labels: effectiveRadialLabels(),
                size: configuration.radialOverlaySize
            )
            AppLogger.shared.log("coordinator", "radial overlay activated", metadata: ["button": button.rawValue])
            return
        }

        guard mapping.kind != .none else {
            AppLogger.shared.log(
                "coordinator",
                "mapping dispatch skipped because mapping is none",
                metadata: [
                    "button": button.rawValue,
                    "pressType": pressType.rawValue,
                    "source": source
                ]
            )
            return
        }

        let result = actionDispatcher.perform(mapping, cursorController: cursorController)
        AppLogger.shared.log(
            "coordinator",
            "mapping dispatched",
            metadata: [
                "button": button.rawValue,
                "pressType": pressType.rawValue,
                "source": source,
                "mappingKind": mapping.kind.rawValue,
                "mappingTitle": mapping.title,
                "result": result.rawValue
            ]
        )
    }
}
