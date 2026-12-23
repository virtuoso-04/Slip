import AppKit
import ApplicationServices

/// While an edge slide is live, swallow pointer movement so the cursor
/// stays where it was instead of drifting across the screen with your
/// finger. Needs the same grant as posting media keys.
final class PointerFreeze {
    /// Set by the app on every touch frame while sliding. The deadline
    /// is a watchdog: if frames stop arriving (missed lift, device
    /// disconnect, app hiccup) the pointer unfreezes on its own instead
    /// of staying stuck.
    static var isFrozen = false {
        didSet {
            if isFrozen {
                freezeDeadline = ProcessInfo.processInfo.systemUptime + 2.0
            }
        }
    }
    private static var freezeDeadline: TimeInterval = 0
    private static var isEnabled = false
    private static var tap: CFMachPort?

    private static let callback: CGEventTapCallBack = { _, type, event, _ in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Only re-enable if the user still wants pointer holding and
            // the grant is still there. Otherwise this would spin
            // re-enabling a tap macOS keeps disabling.
            if PointerFreeze.isEnabled, AXIsProcessTrusted(),
               let tap = PointerFreeze.tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        if PointerFreeze.isFrozen {
            if ProcessInfo.processInfo.systemUptime > PointerFreeze.freezeDeadline {
                PointerFreeze.isFrozen = false
            } else {
                switch type {
                case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
                    return nil
                default:
                    break
                }
            }
        }
        return Unmanaged.passUnretained(event)
    }

    /// Returns true once the event tap exists. Creating the tap fails
    /// until access is granted, so callers should retry: on first launch
    /// the grant usually happens after this first attempt, and without a
    /// retry the pointer would keep drifting until relaunch.
    @discardableResult
    func start() -> Bool {
        PointerFreeze.isEnabled = true
        if let tap = PointerFreeze.tap {
            CGEvent.tapEnable(tap: tap, enable: true)
            return true
        }
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: PointerFreeze.callback,
            userInfo: nil
        ) else { return false }
        PointerFreeze.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Stop intercepting pointer movement entirely, for when the user
    /// turns pointer holding off in the UI. The tap is disabled, not
    /// just unfrozen, so Slip stops seeing pointer events at all.
    func stop() {
        PointerFreeze.isEnabled = false
        PointerFreeze.isFrozen = false
        if let tap = PointerFreeze.tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
    }
}
