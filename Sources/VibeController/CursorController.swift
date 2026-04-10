import AppKit
import CoreGraphics

final class CursorController {
    private var dragActive = false
    private var pendingMovement = CGPoint.zero
    private let movementEmissionThreshold: CGFloat = 0.5
    private let discreteScrollStep: Int32 = 48

    func move(deltaX: CGFloat, deltaY: CGFloat) {
        pendingMovement.x += deltaX
        pendingMovement.y += deltaY

        let stepX = emittedStep(for: &pendingMovement.x)
        let stepY = emittedStep(for: &pendingMovement.y)

        guard stepX != 0 || stepY != 0 else {
            AppLogger.shared.log(
                "cursor",
                "movement accumulated",
                metadata: [
                    "pendingX": String(format: "%.3f", pendingMovement.x),
                    "pendingY": String(format: "%.3f", pendingMovement.y)
                ]
            )
            return
        }

        let current = CGEvent(source: nil)?.location ?? .zero
        let target = CGPoint(x: current.x + stepX, y: current.y - stepY)
        let eventType: CGEventType = dragActive ? .leftMouseDragged : .mouseMoved

        guard let event = CGEvent(
            mouseEventSource: nil,
            mouseType: eventType,
            mouseCursorPosition: target,
            mouseButton: .left
        ) else {
            return
        }

        AppLogger.shared.log(
            "cursor",
            "move posted",
            metadata: [
                "stepX": String(format: "%.3f", stepX),
                "stepY": String(format: "%.3f", stepY),
                "pendingX": String(format: "%.3f", pendingMovement.x),
                "pendingY": String(format: "%.3f", pendingMovement.y)
            ]
        )
        event.post(tap: .cghidEventTap)
    }

    func scroll(deltaX: Int32, deltaY: Int32) {
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: deltaY,
            wheel2: deltaX,
            wheel3: 0
        ) else {
            return
        }

        event.post(tap: .cghidEventTap)
    }

    func scrollUp() {
        scroll(deltaX: 0, deltaY: discreteScrollStep)
    }

    func scrollDown() {
        scroll(deltaX: 0, deltaY: -discreteScrollStep)
    }

    func leftClick() {
        let point = CGEvent(source: nil)?.location ?? .zero
        postMouse(type: .leftMouseDown, point: point, button: .left)
        usleep(10_000)
        postMouse(type: .leftMouseUp, point: point, button: .left)
    }

    func rightClick() {
        let point = CGEvent(source: nil)?.location ?? .zero
        postMouse(type: .rightMouseDown, point: point, button: .right)
        usleep(10_000)
        postMouse(type: .rightMouseUp, point: point, button: .right)
    }

    func beginDrag() {
        dragActive = true
        let point = CGEvent(source: nil)?.location ?? .zero
        postMouse(type: .leftMouseDown, point: point, button: .left)
    }

    func endDrag() {
        let point = CGEvent(source: nil)?.location ?? .zero
        postMouse(type: .leftMouseUp, point: point, button: .left)
        dragActive = false
    }

    func resetMotionAccumulation() {
        pendingMovement = .zero
        AppLogger.shared.log("cursor", "motion accumulation reset")
    }

    private func postMouse(type: CGEventType, point: CGPoint, button: CGMouseButton) {
        guard let event = CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: button
        ) else {
            return
        }

        event.post(tap: .cghidEventTap)
    }

    private func emittedStep(for value: inout CGFloat) -> CGFloat {
        guard abs(value) >= movementEmissionThreshold else {
            return 0
        }

        let emitted = value.rounded(.toNearestOrAwayFromZero)
        value -= emitted
        return emitted
    }
}
