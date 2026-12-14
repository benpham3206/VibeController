import XCTest
@testable import VibeController

@MainActor
private final class Simulation: ButtonInput, TouchInput, ActionOutput {
    var onButtonEvent: ((RemoteButton, Bool) -> Void)?
    var onConnectionChanged: ((Bool) -> Void)?
    var onDebugDevicesChanged: (([String]) -> Void)?
    weak var delegate: RemoteSurfaceMonitorDelegate?
    var actions = [ButtonActionKind]()
    var starts = 0
    func start() { starts += 1 }
    func stop() { onConnectionChanged?(false) }
    func reattachIfNeeded() {}
    func updateRingBehavior(_ behavior: RingBehavior, ringActionsConfigured: Bool) {}
    func perform(_ mapping: ButtonMapping, cursorController: CursorController) -> ActionDispatchResult {
        actions.append(mapping.kind)
        return .executed
    }
}

final class SimulatedInputTests: XCTestCase {
    @MainActor
    func testButtonSequence() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let sim = Simulation()
        let coordinator = RemoteInputCoordinator(configurationStore: ConfigurationStore(defaults: defaults),
            cursorController: CursorController(), actionDispatcher: sim, hidMonitor: sim, surfaceMonitor: sim)
        XCTAssertFalse(coordinator.isListening)
        sim.onButtonEvent?(.playPause, true)
        sim.onButtonEvent?(.playPause, false)
        XCTAssertTrue(sim.actions.isEmpty)
        XCTAssertEqual(sim.starts, 0)
        coordinator.start()
        coordinator.start()
        XCTAssertEqual(sim.starts, 2)
        sim.onConnectionChanged?(true)
        XCTAssertTrue(coordinator.isConnected)
        for button in [RemoteButton.playPause, .menu, .tv, .siri, .power, .select, .volumeUp, .volumeDown] {
            sim.onButtonEvent?(button, true)
            sim.onButtonEvent?(button, true)
            sim.onButtonEvent?(button, false)
            sim.onButtonEvent?(button, false)
        }
        XCTAssertEqual(sim.actions, [.playPause, .missionControl, .rightClick, .leftClick, .volumeUp, .volumeDown])
        sim.actions.removeAll()
        coordinator.updateMapping(button: .menu, pressType: .longPress, mapping: .preset(.escape))
        coordinator.updateLongPressDuration(0.2)
        sim.onButtonEvent?(.menu, true)
        try await Task.sleep(for: .milliseconds(350))
        sim.onButtonEvent?(.menu, false)
        XCTAssertEqual(sim.actions, [.escape])
        sim.onButtonEvent?(.menu, true)
        sim.onConnectionChanged?(false)
        sim.onButtonEvent?(.menu, false)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(sim.actions, [.escape])
        sim.onConnectionChanged?(true)
        sim.onButtonEvent?(.menu, true)
        coordinator.stop()
        sim.onButtonEvent?(.menu, false)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(sim.actions, [.escape])
        XCTAssertFalse(coordinator.isConnected)
    }

    func testReportDecoding() {
        XCTAssertEqual(HIDRemoteMonitor.identifyButton(page: 12, usage: 0xCD), .playPause)
        XCTAssertEqual(HIDRemoteMonitor.identifyButton(page: 9, usage: 1), .select)
        XCTAssertNil(HIDRemoteMonitor.identifyButton(page: 7, usage: 4))
    }
}
