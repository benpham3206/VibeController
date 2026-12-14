@MainActor
protocol ButtonInput: AnyObject {
    var onButtonEvent: ((RemoteButton, Bool) -> Void)? { get set }
    var onConnectionChanged: ((Bool) -> Void)? { get set }
    var onDebugDevicesChanged: (([String]) -> Void)? { get set }
    func start()
    func stop()
}

@MainActor
protocol TouchInput: AnyObject {
    var delegate: RemoteSurfaceMonitorDelegate? { get set }
    func updateRingBehavior(_ behavior: RingBehavior, ringActionsConfigured: Bool)
    func reattachIfNeeded()
    func start()
    func stop()
}

@MainActor
protocol ActionOutput {
    func perform(_ mapping: ButtonMapping, cursorController: CursorController) -> ActionDispatchResult
}

extension HIDRemoteMonitor: ButtonInput {}
extension RemoteSurfaceMonitor: TouchInput {}
extension SystemActionDispatcher: ActionOutput {}
