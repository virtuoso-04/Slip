import Darwin
import Foundation
import EdgePadCore

// Raw trackpad contacts come from Apple's private MultitouchSupport
// framework. NSEvent gestures cannot tell you a finger is resting a few
// millimetres from an edge, because macOS has already classified the gesture
// by then. Symbols are resolved with dlopen/dlsym so a missing symbol turns
// the feature off instead of crashing. Private API: fine for a personal
// build, not for the App Store, and it may change in a macOS update.

private struct MTPoint {
    var x: Float = 0
    var y: Float = 0
}

private struct MTVector {
    var position = MTPoint()
    var velocity = MTPoint()
}

/// Layout reverse-engineered by the community; only the fields we read are
/// named, the rest keep the offsets honest.
private struct MTTouch {
    var frame: Int32 = 0
    var timestamp: Double = 0
    var identifier: Int32 = 0
    var state: Int32 = 0
    var reserved1: Int32 = 0
    var reserved2: Int32 = 0
    var normalized = MTVector()
    var size: Float = 0
    var reserved3: Int32 = 0
    var angle: Float = 0
    var majorAxis: Float = 0
    var minorAxis: Float = 0
    var absolute = MTVector()
    var reserved4: Int32 = 0
    var reserved5: Int32 = 0
    var zDensity: Float = 0
}

private typealias MTDeviceRef = UnsafeMutableRawPointer
private typealias MTContactCallback = @convention(c) (
    MTDeviceRef?, UnsafeMutableRawPointer?, Int32, Double, Int32
) -> Int32

/// Set by the app before starting. The C callback cannot capture context,
/// so it reaches the controller through this global.
var multitouchHandler: (([Touch], Double) -> Void)?

private let contactCallback: MTContactCallback = { _, rawTouches, count, timestamp, _ in
    var touches: [Touch] = []
    // Cap the count before trusting it as a buffer length.
    if let rawTouches, count > 0, count <= 32 {
        let buffer = rawTouches.assumingMemoryBound(to: MTTouch.self)
        touches = (0..<Int(count)).compactMap { index in
            let touch = buffer[index]
            guard touch.normalized.position.x.isFinite,
                  touch.normalized.position.y.isFinite else { return nil }
            return Touch(
                id: touch.identifier,
                x: touch.normalized.position.x,
                y: touch.normalized.position.y,
                size: touch.size,
                majorAxis: touch.majorAxis
            )
        }
    }
    // The callback runs on an internal framework thread.
    multitouchHandler?(touches, timestamp)
    return 0
}

final class MultitouchReader {
    private var devices: [MTDeviceRef] = []
    private var deviceList: CFArray?

    /// Returns false if the private framework or its symbols are unavailable.
    func start() -> Bool {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL),
              let createListSymbol = dlsym(handle, "MTDeviceCreateList"),
              let registerSymbol = dlsym(handle, "MTRegisterContactFrameCallback"),
              let startSymbol = dlsym(handle, "MTDeviceStart")
        else { return false }

        typealias CreateList = @convention(c) () -> UnsafeMutableRawPointer?
        typealias Register = @convention(c) (MTDeviceRef, MTContactCallback) -> Void
        typealias Start = @convention(c) (MTDeviceRef, Int32) -> Void

        let createList = unsafeBitCast(createListSymbol, to: CreateList.self)
        let register = unsafeBitCast(registerSymbol, to: Register.self)
        let startDevice = unsafeBitCast(startSymbol, to: Start.self)

        guard let listPointer = createList() else { return false }
        // Create rule: we own the returned array. Keep it alive for the
        // life of the app so the devices stay valid.
        let list = Unmanaged<CFArray>.fromOpaque(listPointer).takeRetainedValue()
        guard CFArrayGetCount(list) > 0 else { return false }
        deviceList = list

        for index in 0..<min(CFArrayGetCount(list), 16) {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            devices.append(device)
            register(device, contactCallback)
            startDevice(device, 0)
        }
        return !devices.isEmpty
    }
}
