import AppKit
import CoreAudio
import EdgePadCore

/// Direct system controls that need NO System & App Protection Override,
/// no Accessibility grant and no synthetic key events:
///
/// - Volume and mute go through public CoreAudio on the default output
///   device.
/// - Screen brightness goes through the private DisplayServices
///   framework, resolved with dlopen/dlsym so a missing symbol is a
///   no-op, not a crash.
/// - Keyboard light goes through CoreBrightness's private
///   KeyboardBrightnessClient, looked up by name at runtime.
/// - Play/pause and track skip go through the private MediaRemote
///   framework's MRMediaRemoteSendCommand.
///
/// None of these post events into other apps, read the screen, or need
/// any TCC grant. The trade-off versus media keys: macOS does not draw
/// its native HUD for direct changes, so Slip draws its own small one.
enum DirectControls {
    private static let step: Float = 1.0 / 16.0

    /// Returns a short HUD label and level (0...1) when the action
    /// changed something Slip can show, nil otherwise.
    @discardableResult
    static func perform(_ action: GestureAction) -> (label: String, level: Float)? {
        switch action {
        case .step(.volume, let direction):
            return adjustVolume(direction: direction)
        case .step(.brightness, let direction):
            return adjustBrightness(direction: direction)
        case .step(.keyboard, let direction):
            return adjustKeyboardLight(direction: direction)
        case .step(.media, _):
            return nil
        case .mute:
            return toggleMute()
        case .playPause:
            return mediaRemote(command: 2) ? ("Play / pause", 0) : nil
        case .nextTrack:
            return mediaRemote(command: 4) ? ("Next track", 0) : nil
        case .previousTrack:
            return mediaRemote(command: 5) ? ("Previous track", 0) : nil
        }
    }

    // MARK: Volume (CoreAudio, public API)

    private static func defaultOutputDevice() -> AudioObjectID? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func volumeAddress(element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element)
    }

    private static func readVolume(device: AudioObjectID) -> Float? {
        for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1] {
            var address = volumeAddress(element: element)
            guard AudioObjectHasProperty(device, &address) else { continue }
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr {
                return value
            }
        }
        return nil
    }

    private static func writeVolume(device: AudioObjectID, value: Float) -> Bool {
        var wrote = false
        // Master element when present, otherwise left and right channels.
        for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1, 2] {
            var address = volumeAddress(element: element)
            var settable: DarwinBoolean = false
            guard AudioObjectHasProperty(device, &address),
                  AudioObjectIsPropertySettable(device, &address, &settable) == noErr,
                  settable.boolValue else { continue }
            var v = Float32(min(max(value, 0), 1))
            if AudioObjectSetPropertyData(
                device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr {
                wrote = true
                if element == kAudioObjectPropertyElementMain { break }
            }
        }
        return wrote
    }

    private static func adjustVolume(direction: Int) -> (String, Float)? {
        guard let device = defaultOutputDevice(),
              let current = readVolume(device: device) else { return nil }
        let next = min(max(current + step * Float(direction), 0), 1)
        guard writeVolume(device: device, value: next) else { return nil }
        return ("Volume", next)
    }

    private static func toggleMute() -> (String, Float)? {
        guard let device = defaultOutputDevice() else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr
        else { return nil }
        var next: UInt32 = muted == 0 ? 1 : 0
        guard AudioObjectSetPropertyData(device, &address, 0, nil, size, &next) == noErr
        else { return nil }
        return (next == 1 ? "Muted" : "Unmuted", next == 1 ? 0 : (readVolume(device: device) ?? 0))
    }

    // MARK: Brightness (DisplayServices, private, dlopen)

    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let displayServices: (get: GetBrightness, set: SetBrightness)? = {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL),
              let getSym = dlsym(handle, "DisplayServicesGetBrightness"),
              let setSym = dlsym(handle, "DisplayServicesSetBrightness") else { return nil }
        return (unsafeBitCast(getSym, to: GetBrightness.self),
                unsafeBitCast(setSym, to: SetBrightness.self))
    }()

    private static func adjustBrightness(direction: Int) -> (String, Float)? {
        guard let ds = displayServices else { return nil }
        let display = CGMainDisplayID()
        var current: Float = 0
        guard ds.get(display, &current) == 0 else { return nil }
        let next = min(max(current + step * Float(direction), 0), 1)
        guard ds.set(display, next) == 0 else { return nil }
        return ("Brightness", next)
    }

    // MARK: Keyboard light (CoreBrightness, private, by name)

    private static func adjustKeyboardLight(direction: Int) -> (String, Float)? {
        let path = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
        guard dlopen(path, RTLD_NOW | RTLD_LOCAL) != nil,
              let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type
        else { return nil }
        let client = cls.init()
        let idsSel = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard client.responds(to: idsSel),
              let ids = client.perform(idsSel)?.takeRetainedValue() as? [NSNumber],
              let keyboard = ids.first else { return nil }
        let getSel = NSSelectorFromString("brightnessForKeyboard:")
        let setSel = NSSelectorFromString("setBrightness:fadeSpeed:commit:forKeyboard:")
        guard client.responds(to: getSel), client.responds(to: setSel) else { return nil }
        typealias GetFn = @convention(c) (AnyObject, Selector, UInt64) -> Float
        typealias SetFn = @convention(c) (AnyObject, Selector, Float, Int32, Bool, UInt64) -> Bool
        let get = unsafeBitCast(client.method(for: getSel), to: GetFn.self)
        let set = unsafeBitCast(client.method(for: setSel), to: SetFn.self)
        let id = keyboard.uint64Value
        let current = get(client, getSel, id)
        let next = min(max(current + step * Float(direction), 0), 1)
        guard set(client, setSel, next, 0, true, id) else { return nil }
        return ("Keyboard light", next)
    }

    // MARK: Media transport (MediaRemote, private, dlopen)

    private typealias SendCommand = @convention(c) (UInt32, UnsafeRawPointer?) -> Bool

    private static let mediaRemoteSend: SendCommand? = {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL),
              let sym = dlsym(handle, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(sym, to: SendCommand.self)
    }()

    private static func mediaRemote(command: UInt32) -> Bool {
        mediaRemoteSend?(command, nil) ?? false
    }
}

/// Slip's own small HUD, shown because direct changes do not trigger
/// the native macOS one. Minimal: dark pill, label, amber level bar.
final class SlipHUD {
    private var panel: NSPanel?
    private var hideTimer: Timer?
    private let label = NSTextField(labelWithString: "")
    private let barBackground = NSView()
    private let barFill = NSView()

    func show(_ text: String, level: Float) {
        let panel = panel ?? makePanel()
        self.panel = panel
        label.stringValue = text
        let width: CGFloat = 180
        let fillWidth = width * CGFloat(min(max(level, 0), 1))
        barFill.frame = NSRect(x: 0, y: 0, width: fillWidth, height: 4)
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: frame.midX - panel.frame.width / 2,
                y: frame.minY + 90))
        }
        panel.orderFrontRegardless()
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
            self?.panel?.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let content = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 0.92).cgColor
        content.layer?.cornerRadius = 14

        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 20, y: 34, width: 180, height: 18)
        content.addSubview(label)

        barBackground.wantsLayer = true
        barBackground.layer?.backgroundColor = NSColor(calibratedWhite: 0.3, alpha: 1).cgColor
        barBackground.layer?.cornerRadius = 2
        barBackground.frame = NSRect(x: 20, y: 18, width: 180, height: 4)
        content.addSubview(barBackground)

        barFill.wantsLayer = true
        barFill.layer?.backgroundColor = NSColor(
            calibratedRed: 0.96, green: 0.62, blue: 0.16, alpha: 1).cgColor
        barFill.layer?.cornerRadius = 2
        barFill.frame = NSRect(x: 0, y: 0, width: 0, height: 4)
        barBackground.addSubview(barFill)

        panel.contentView = content
        return panel
    }
}
