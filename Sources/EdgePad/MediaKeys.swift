import AppKit
import EdgePadCore

/// Posts the same system-defined events the physical media keys send, so
/// macOS changes the value and draws its own HUD. Needs Accessibility access.
enum MediaKeys {
    // NX_KEYTYPE_* values from IOKit/hidsystem/ev_keymap.h
    private static let soundUp: Int32 = 0
    private static let soundDown: Int32 = 1
    private static let brightnessUp: Int32 = 2
    private static let brightnessDown: Int32 = 3
    private static let mute: Int32 = 7
    private static let play: Int32 = 16
    private static let next: Int32 = 17
    private static let previous: Int32 = 18
    private static let illuminationUp: Int32 = 21
    private static let illuminationDown: Int32 = 22

    static func perform(_ action: GestureAction) {
        switch action {
        case .step(.volume, let direction):
            post(direction > 0 ? soundUp : soundDown)
        case .step(.brightness, let direction):
            post(direction > 0 ? brightnessUp : brightnessDown)
        case .step(.keyboard, let direction):
            post(direction > 0 ? illuminationUp : illuminationDown)
        case .step(.media, _):
            break // media is swipe-based, handled below
        case .nextTrack:
            post(next)
        case .previousTrack:
            post(previous)
        case .playPause:
            post(play)
        case .mute:
            post(mute)
        }
    }

    private static func post(_ key: Int32) {
        post(key, down: true)
        post(key, down: false)
    }

    private static func post(_ key: Int32, down: Bool) {
        // Subtype 8 = NX_SUBTYPE_AUX_CONTROL_BUTTONS. The key type sits in
        // the high 16 bits of data1, 0x0a (down) / 0x0b (up) in bits 8-15.
        let state: Int32 = down ? 0x0a00 : 0x0b00
        let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state)),
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: Int((key << 16) | state),
            data2: -1
        )
        event?.cgEvent?.post(tap: .cghidEventTap)
    }
}
