import Foundation

/// One finger in one MultitouchSupport frame.
/// Coordinates are normalised: x 0 = left, 1 = right, y 0 = bottom, 1 = top.
public struct Touch: Equatable {
    public var id: Int32
    public var x: Float
    public var y: Float
    /// Contact area and longest axis from the trackpad, 0 when unknown.
    /// A fingertip is small; a palm or wrist resting while typing is not.
    public var size: Float
    public var majorAxis: Float

    public init(id: Int32, x: Float, y: Float, size: Float = 0, majorAxis: Float = 0) {
        self.id = id
        self.x = x
        self.y = y
        self.size = size
        self.majorAxis = majorAxis
    }
}

public enum Zone: Equatable {
    case volume      // right edge, slide up/down
    case brightness  // left edge, slide up/down
    case keyboard    // top edge, slide left/right
    case media       // bottom edge, swipe left/right
}

/// What a physical edge controls. Customisable from the menu bar UI.
public enum EdgeTarget: Equatable {
    case volume
    case brightness
    case keyboard
    case off
}

/// What a double-tap does.
public enum TapAction: Equatable {
    case mute
    case playPause
    case off
}

public enum GestureAction: Equatable {
    /// direction is +1 (up/right) or -1 (down/left), one system step.
    case step(Zone, direction: Int)
    case nextTrack
    case previousTrack
    case playPause
    case mute
}

public struct GestureConfig {
    /// How much of the pad counts as an edge strip, as a fraction of its size.
    public var edgeWidth: Float = 0.055
    /// Movement along the edge before a candidate becomes a slide.
    public var slideStart: Float = 0.015
    /// Travel per system step. 0.045 gives roughly 16 steps over most of the pad.
    public var stepDistance: Float = 0.045
    /// Bottom-edge travel that counts as a track swipe.
    public var swipeDistance: Float = 0.12
    /// Sideways drift allowed before we decide it was a scroll or a palm.
    public var maxDrift: Float = 0.05
    public var tapMaxDuration: Double = 0.25
    public var tapMaxMovement: Float = 0.02
    public var doubleTapWindow: Double = 0.35
    /// How far a finger may travel before reaching an edge strip and still
    /// count as starting there. Beyond this it is ordinary pointer movement
    /// that happened to end at an edge, so it must not change volume etc.
    public var maxEntryTravel: Float = 0.12
    public var rightEdgeTarget: EdgeTarget = .volume
    public var leftEdgeTarget: EdgeTarget = .brightness
    public var topEdgeTarget: EdgeTarget = .keyboard
    public var bottomSwipeEnabled = true
    public var topRightDoubleTap: TapAction = .mute
    public var bottomDoubleTap: TapAction = .playPause
    public var palmProtection: Bool = true

    public init() {}
}

/// Pure state machine: frames in, actions out. No system calls, so it is
/// unit-testable with synthetic frames.
///
/// States:
/// - idle: waiting for one finger to land in an edge strip
/// - candidate: one finger landed in a strip, not yet a slide or a tap
/// - sliding: confirmed slide, emitting a step every `stepDistance`
/// - spent: this touch belongs to something else (scroll, palm, second
///   finger). Ignore everything until all fingers lift.
public final class GestureEngine {
    public var config: GestureConfig
    public private(set) var isSliding = false

    private enum State {
        /// No gesture yet. The origin, when present, is where the current
        /// single finger first appeared outside an edge strip.
        case idle(Origin?)
        case candidate(Candidate)
        case sliding(Slide)
        case spent
    }

    private struct Origin {
        var id: Int32
        var startX: Float
        var startY: Float
    }

    private struct Candidate {
        var zone: Zone
        var target: EdgeTarget
        var id: Int32
        var startX: Float
        var startY: Float
        var lastX: Float
        var lastY: Float
        var startedAt: Double
        var corner: Corner?
    }

    private struct Slide {
        var zone: Zone
        var target: EdgeTarget
        var id: Int32
        var lastX: Float
        var lastY: Float
        var accumulated: Float = 0
        var totalTravel: Float = 0
    }

    private enum Corner: Equatable {
        case topRight   // double-tap: mute
        case bottom     // double-tap: play/pause
    }

    private var state: State = .idle(nil)
    private var lastTap: (corner: Corner, time: Double)?

    public init(config: GestureConfig = GestureConfig()) {
        self.config = Self.sanitised(config)
    }

    /// Settings come from UserDefaults, which can be edited or corrupted.
    /// Clamp every value so a bad preference can never hang the app
    /// (a zero step distance would loop forever) or make the whole pad
    /// an edge.
    public static func sanitised(_ config: GestureConfig) -> GestureConfig {
        var config = config
        func clamp(_ value: Float, _ range: ClosedRange<Float>, _ fallback: Float) -> Float {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
        }
        config.edgeWidth = clamp(config.edgeWidth, 0.02...0.15, 0.055)
        config.slideStart = clamp(config.slideStart, 0.002...0.08, 0.015)
        config.stepDistance = clamp(config.stepDistance, 0.01...0.20, 0.045)
        config.swipeDistance = clamp(config.swipeDistance, 0.04...0.40, 0.12)
        config.maxDrift = clamp(config.maxDrift, 0.01...0.20, 0.05)
        config.maxEntryTravel = clamp(config.maxEntryTravel, 0.02...0.40, 0.12)
        config.tapMaxMovement = clamp(config.tapMaxMovement, 0.002...0.08, 0.02)
        if !config.tapMaxDuration.isFinite { config.tapMaxDuration = 0.25 }
        config.tapMaxDuration = min(max(config.tapMaxDuration, 0.05), 1.0)
        if !config.doubleTapWindow.isFinite { config.doubleTapWindow = 0.35 }
        config.doubleTapWindow = min(max(config.doubleTapWindow, 0.1), 1.5)
        return config
    }

    /// Forget any gesture in progress, e.g. when the app is disabled
    /// mid-slide so re-enabling does not resume a stale touch.
    public func reset() {
        state = .idle(nil)
        isSliding = false
        lastTap = nil
    }

    /// Feed one frame. Returns the actions that frame produced.
    @discardableResult
    public func handle(touches rawTouches: [Touch], time: Double) -> [GestureAction] {
        // The private framework is not a trusted input source. Drop
        // non-finite coordinates, clamp to the pad, cap the finger count
        // and reject duplicate IDs before any state changes.
        guard time.isFinite else { return [] }
        let touches = rawTouches.prefix(10).compactMap { touch -> Touch? in
            guard touch.x.isFinite, touch.y.isFinite else { return nil }
            return Touch(id: touch.id,
                         x: min(max(touch.x, 0), 1),
                         y: min(max(touch.y, 0), 1),
                         size: touch.size.isFinite ? touch.size : 0,
                         majorAxis: touch.majorAxis.isFinite ? touch.majorAxis : 0)
        }
        // Palm protection: a big contact, three or more contacts, or a
        // contact resting in a bottom corner (where palms sit while
        // typing) cancels the gesture until everything lifts.
        if config.palmProtection, !touches.isEmpty {
            let palmLike = touches.count >= 3 || touches.contains {
                $0.size > 2.2 || $0.majorAxis > 22
            }
            if palmLike {
                state = .spent
                isSliding = false
                return []
            }
        }
        if Set(touches.map(\.id)).count != touches.count {
            state = .spent
            isSliding = false
            return []
        }
        switch state {
        case .idle(let origin):
            if touches.isEmpty {
                state = .idle(nil)
                return []
            }
            guard touches.count == 1, let touch = touches.first else {
                state = .spent
                return []
            }
            // A finger that has already travelled across the pad is moving
            // the pointer, even if it ends up in an edge strip. Only a
            // finger that starts in (or just beside) the strip can begin a
            // gesture. This stops normal cursor movement to the right side
            // of the pad from turning into a volume slide.
            if let origin, origin.id == touch.id {
                let dx = touch.x - origin.startX
                let dy = touch.y - origin.startY
                if (dx * dx + dy * dy).squareRoot() > config.maxEntryTravel {
                    state = .spent
                    return []
                }
            }
            guard let zone = zone(for: touch) else {
                if origin?.id != touch.id {
                    state = .idle(Origin(id: touch.id, startX: touch.x, startY: touch.y))
                }
                return []
            }
            state = .candidate(Candidate(
                zone: zone, target: target(for: zone), id: touch.id,
                startX: touch.x, startY: touch.y,
                lastX: touch.x, lastY: touch.y,
                startedAt: time,
                corner: corner(for: touch)
            ))
            return []

        case .candidate(let candidate):
            if touches.isEmpty {
                state = .idle(nil)
                return tapAction(for: candidate, liftedAt: time)
            }
            guard touches.count == 1, let touch = touches.first, touch.id == candidate.id else {
                state = .spent
                return []
            }
            // A touch in the top-right corner can become a volume slide
            // (vertical), a keyboard-light slide (horizontal), or a mute
            // double-tap. Let the first clear movement decide.
            var candidate = candidate
            if candidate.corner == .topRight {
                let dx = touch.x - candidate.startX
                let dy = touch.y - candidate.startY
                if abs(dx) > config.slideStart && abs(dx) > abs(dy) {
                    candidate.zone = .keyboard
                    candidate.target = config.topEdgeTarget
                }
            }
            let along = axisDelta(zone: candidate.zone,
                                  fromX: candidate.startX, fromY: candidate.startY,
                                  toX: touch.x, toY: touch.y)
            let drift = driftDelta(zone: candidate.zone,
                                   fromX: candidate.startX, fromY: candidate.startY,
                                   toX: touch.x, toY: touch.y)
            if abs(drift) > config.maxDrift && abs(drift) > abs(along) {
                state = .spent
                return []
            }
            guard abs(along) >= config.slideStart else {
                var updated = candidate
                updated.lastX = touch.x
                updated.lastY = touch.y
                state = .candidate(updated)
                return []
            }
            lastTap = nil
            var slide = Slide(zone: candidate.zone, target: candidate.target, id: candidate.id,
                              lastX: touch.x, lastY: touch.y)
            isSliding = true
            let actions = advance(&slide, by: along)
            state = actions.contains(where: isTerminalMediaAction) ? .spent : .sliding(slide)
            if case .spent = state { isSliding = false }
            return actions

        case .sliding(var slide):
            if touches.isEmpty {
                state = .idle(nil)
                isSliding = false
                return []
            }
            guard touches.count == 1, let touch = touches.first, touch.id == slide.id else {
                state = .spent
                isSliding = false
                return []
            }
            let delta = axisDelta(zone: slide.zone,
                                  fromX: slide.lastX, fromY: slide.lastY,
                                  toX: touch.x, toY: touch.y)
            slide.lastX = touch.x
            slide.lastY = touch.y
            let actions = advance(&slide, by: delta)
            if actions.contains(where: isTerminalMediaAction) {
                state = .spent
                isSliding = false
            } else {
                state = .sliding(slide)
            }
            return actions

        case .spent:
            if touches.isEmpty { state = .idle(nil) }
            return []
        }
    }

    // MARK: - Internals

    private func advance(_ slide: inout Slide, by delta: Float) -> [GestureAction] {
        slide.accumulated += delta
        slide.totalTravel += delta

        if slide.zone == .media {
            guard config.bottomSwipeEnabled else { return [] }
            if slide.totalTravel >= config.swipeDistance { return [.nextTrack] }
            if slide.totalTravel <= -config.swipeDistance { return [.previousTrack] }
            return []
        }

        let targetZone: Zone
        switch slide.target {
        case .volume: targetZone = .volume
        case .brightness: targetZone = .brightness
        case .keyboard: targetZone = .keyboard
        case .off: return []
        }

        var actions: [GestureAction] = []
        // Cap steps per frame so one corrupt frame cannot slam the
        // volume from one end to the other.
        while slide.accumulated >= config.stepDistance, actions.count < 8 {
            actions.append(.step(targetZone, direction: 1))
            slide.accumulated -= config.stepDistance
        }
        while slide.accumulated <= -config.stepDistance, actions.count < 8 {
            actions.append(.step(targetZone, direction: -1))
            slide.accumulated += config.stepDistance
        }
        if actions.count >= 8 { slide.accumulated = 0 }
        return actions
    }

    private func tapAction(for candidate: Candidate, liftedAt time: Double) -> [GestureAction] {
        guard let corner = candidate.corner,
              time - candidate.startedAt <= config.tapMaxDuration,
              abs(candidate.lastX - candidate.startX) <= config.tapMaxMovement,
              abs(candidate.lastY - candidate.startY) <= config.tapMaxMovement
        else {
            lastTap = nil
            return []
        }
        if let previous = lastTap, previous.corner == corner,
           time >= previous.time,
           time - previous.time <= config.doubleTapWindow {
            lastTap = nil
            switch corner == .topRight ? config.topRightDoubleTap : config.bottomDoubleTap {
            case .mute: return [.mute]
            case .playPause: return [.playPause]
            case .off: return []
            }
        }
        lastTap = (corner, time)
        return []
    }

    private func zone(for touch: Touch) -> Zone? {
        let edge = config.edgeWidth
        if touch.x >= 1 - edge { return .volume }
        if touch.x <= edge { return .brightness }
        if touch.y >= 1 - edge { return .keyboard }
        if touch.y <= edge { return .media }
        return nil
    }

    private func target(for zone: Zone) -> EdgeTarget {
        switch zone {
        case .volume: return config.rightEdgeTarget
        case .brightness: return config.leftEdgeTarget
        case .keyboard: return config.topEdgeTarget
        case .media: return .off
        }
    }

    private func corner(for touch: Touch) -> Corner? {
        let edge = config.edgeWidth * 1.8
        if touch.x >= 1 - edge && touch.y >= 1 - edge { return .topRight }
        if touch.y <= config.edgeWidth && touch.x > 0.35 && touch.x < 0.65 { return .bottom }
        return nil
    }

    /// Movement along the edge: vertical for left/right, horizontal for top/bottom.
    private func axisDelta(zone: Zone, fromX: Float, fromY: Float, toX: Float, toY: Float) -> Float {
        switch zone {
        case .volume, .brightness: return toY - fromY
        case .keyboard, .media: return toX - fromX
        }
    }

    private func driftDelta(zone: Zone, fromX: Float, fromY: Float, toX: Float, toY: Float) -> Float {
        switch zone {
        case .volume, .brightness: return toX - fromX
        case .keyboard, .media: return toY - fromY
        }
    }

    private func isTerminalMediaAction(_ action: GestureAction) -> Bool {
        action == .nextTrack || action == .previousTrack
    }
}
