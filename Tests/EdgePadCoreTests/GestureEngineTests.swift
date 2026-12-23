import XCTest
@testable import EdgePadCore

final class GestureEngineTests: XCTestCase {
    private func slide(
        _ engine: GestureEngine, id: Int32 = 1,
        from: (Float, Float), to: (Float, Float), steps: Int = 10
    ) -> [GestureAction] {
        var actions = engine.handle(touches: [Touch(id: id, x: from.0, y: from.1)], time: 0)
        for step in 1...steps {
            let fraction = Float(step) / Float(steps)
            let x = from.0 + (to.0 - from.0) * fraction
            let y = from.1 + (to.1 - from.1) * fraction
            actions += engine.handle(
                touches: [Touch(id: id, x: x, y: y)],
                time: Double(step) * 0.016
            )
        }
        actions += engine.handle(touches: [], time: 1)
        return actions
    }

    func testRightEdgeSlideUpRaisesVolume() {
        let engine = GestureEngine()
        let actions = slide(engine, from: (0.98, 0.2), to: (0.98, 0.8))
        XCTAssertFalse(actions.isEmpty)
        XCTAssertTrue(actions.allSatisfy { $0 == .step(.volume, direction: 1) })
    }

    func testLeftEdgeSlideDownLowersBrightness() {
        let engine = GestureEngine()
        let actions = slide(engine, from: (0.02, 0.8), to: (0.02, 0.2))
        XCTAssertFalse(actions.isEmpty)
        XCTAssertTrue(actions.allSatisfy { $0 == .step(.brightness, direction: -1) })
    }

    func testTopEdgeSlideRightRaisesKeyboardLight() {
        let engine = GestureEngine()
        let actions = slide(engine, from: (0.2, 0.98), to: (0.8, 0.98))
        XCTAssertFalse(actions.isEmpty)
        XCTAssertTrue(actions.allSatisfy { $0 == .step(.keyboard, direction: 1) })
    }

    func testBottomSwipeRightSkipsTrack() {
        let engine = GestureEngine()
        let actions = slide(engine, from: (0.3, 0.02), to: (0.7, 0.02))
        XCTAssertEqual(actions, [.nextTrack])
    }

    func testDoubleTapTopRightMutes() {
        let engine = GestureEngine()
        var actions: [GestureAction] = []
        for start in [0.0, 0.2] {
            actions += engine.handle(touches: [Touch(id: 1, x: 0.97, y: 0.97)], time: start)
            actions += engine.handle(touches: [], time: start + 0.08)
        }
        XCTAssertEqual(actions, [.mute])
    }

    func testCentreTouchDoesNothing() {
        let engine = GestureEngine()
        let actions = slide(engine, from: (0.5, 0.5), to: (0.5, 0.9))
        XCTAssertTrue(actions.isEmpty)
    }

    func testSecondFingerCancelsSlide() {
        let engine = GestureEngine()
        _ = engine.handle(touches: [Touch(id: 1, x: 0.98, y: 0.2)], time: 0)
        _ = engine.handle(
            touches: [Touch(id: 1, x: 0.98, y: 0.3), Touch(id: 2, x: 0.5, y: 0.5)],
            time: 0.016
        )
        let actions = engine.handle(touches: [Touch(id: 1, x: 0.98, y: 0.9)], time: 0.032)
        XCTAssertTrue(actions.isEmpty)
        XCTAssertFalse(engine.isSliding)
    }

    func testPointerMovementIntoEdgeDoesNotSlide() {
        // Starting in the centre and travelling to the right edge is normal
        // cursor movement, not a volume gesture.
        let engine = GestureEngine()
        let actions = slide(engine, from: (0.5, 0.5), to: (0.98, 0.9), steps: 20)
        XCTAssertTrue(actions.isEmpty)
        XCTAssertFalse(engine.isSliding)
        // After lifting, a finger that starts at the edge still works.
        let retry = slide(engine, from: (0.98, 0.2), to: (0.98, 0.8))
        XCTAssertFalse(retry.isEmpty)
        XCTAssertTrue(retry.allSatisfy { $0 == .step(.volume, direction: 1) })
    }

    func testLandingJustBesideEdgeStillSlides() {
        // Landing a little inside the strip, then moving into it, counts
        // as starting at the edge.
        let engine = GestureEngine()
        var actions = engine.handle(touches: [Touch(id: 1, x: 0.93, y: 0.2)], time: 0)
        actions += engine.handle(touches: [Touch(id: 1, x: 0.98, y: 0.2)], time: 0.016)
        for step in 1...10 {
            let y = 0.2 + 0.6 * Float(step) / 10
            actions += engine.handle(touches: [Touch(id: 1, x: 0.98, y: y)],
                                     time: 0.016 + Double(step) * 0.016)
        }
        actions += engine.handle(touches: [], time: 1)
        XCTAssertFalse(actions.isEmpty)
        XCTAssertTrue(actions.allSatisfy { $0 == .step(.volume, direction: 1) })
    }

    func testCustomEdgeMapping() {
        var config = GestureConfig()
        config.rightEdgeTarget = .brightness
        config.leftEdgeTarget = .volume
        let engine = GestureEngine(config: config)
        let actions = slide(engine, from: (0.98, 0.2), to: (0.98, 0.8))
        XCTAssertFalse(actions.isEmpty)
        XCTAssertTrue(actions.allSatisfy { $0 == .step(.brightness, direction: 1) })
    }

    func testEdgeTurnedOffDoesNothing() {
        var config = GestureConfig()
        config.rightEdgeTarget = .off
        let engine = GestureEngine(config: config)
        let actions = slide(engine, from: (0.98, 0.2), to: (0.98, 0.8))
        XCTAssertTrue(actions.isEmpty)
    }

    func testNonFiniteCoordinatesIgnored() {
        let engine = GestureEngine()
        let actions = engine.handle(
            touches: [Touch(id: 1, x: .nan, y: .infinity)], time: 0)
        XCTAssertTrue(actions.isEmpty)
        XCTAssertFalse(engine.isSliding)
    }

    func testInvalidConfigCannotHangOrTakeOverPad() {
        var config = GestureConfig()
        config.stepDistance = 0
        config.edgeWidth = 5
        let engine = GestureEngine(config: config)
        XCTAssertGreaterThanOrEqual(engine.config.stepDistance, 0.01)
        XCTAssertLessThanOrEqual(engine.config.edgeWidth, 0.15)
        let actions = slide(engine, from: (0.98, 0.0), to: (0.98, 1.0), steps: 2)
        XCTAssertLessThanOrEqual(actions.count, 16)
    }

    func testDuplicateTouchIDsCancelGesture() {
        let engine = GestureEngine()
        let actions = engine.handle(touches: [
            Touch(id: 1, x: 0.98, y: 0.2),
            Touch(id: 1, x: 0.98, y: 0.8),
        ], time: 0)
        XCTAssertTrue(actions.isEmpty)
    }

    func testBottomSwipeCanBeDisabled() {
        var config = GestureConfig()
        config.bottomSwipeEnabled = false
        let engine = GestureEngine(config: config)
        let actions = slide(engine, from: (0.3, 0.02), to: (0.7, 0.02))
        XCTAssertTrue(actions.isEmpty)
    }

    func testPalmSizedContactIgnored() {
        let engine = GestureEngine()
        var actions = engine.handle(
            touches: [Touch(id: 1, x: 0.98, y: 0.2, size: 3.5, majorAxis: 30)], time: 0)
        actions += engine.handle(
            touches: [Touch(id: 1, x: 0.98, y: 0.8, size: 3.5, majorAxis: 30)], time: 0.1)
        XCTAssertTrue(actions.isEmpty)
    }

    func testBottomCornerRestIgnored() {
        let engine = GestureEngine()
        let actions = slide(engine, from: (0.05, 0.02), to: (0.45, 0.02))
        XCTAssertTrue(actions.isEmpty)
    }
}
