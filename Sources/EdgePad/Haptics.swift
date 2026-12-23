import AppKit
import Darwin

/// A small tick through the trackpad's Taptic Engine for every step, so a
/// slide feels like it has detents. Uses the private MultitouchSupport
/// actuator, resolved with dlopen/dlsym like the touch reader, and falls
/// back to the public haptic API if the private symbols are unavailable.
final class Haptics {
    private typealias CreateList = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias GetDeviceID = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias IsBuiltIn = @convention(c) (UnsafeMutableRawPointer) -> Bool
    private typealias ActuatorCreate = @convention(c) (UInt64) -> UnsafeMutableRawPointer?
    private typealias ActuatorOpen = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias ActuatorActuate = @convention(c) (UnsafeMutableRawPointer, Int32, UInt32, Float, Float) -> Int32

    private var actuator: UnsafeMutableRawPointer?
    private var actuate: ActuatorActuate?
    private var lastTick: TimeInterval = 0

    init() {
        setUpActuator()
    }

    /// Actuation IDs are the actuator's own waveforms: 3 minimal, 5 weak,
    /// 4 medium, 6 strong. A step tick wants to be felt, not heard, so
    /// medium is the default. Throttled so a fast slide does not buzz.
    func tick(strength: Double = 2) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastTick >= 0.03 else { return }
        lastTick = now
        if let actuator, let actuate {
            _ = actuate(actuator, strength < 1.5 ? 3 : strength > 2.5 ? 6 : 4, 0, 0, 0)
        } else {
            NSHapticFeedbackManager.defaultPerformer.perform(
                .alignment, performanceTime: .now
            )
        }
    }

    private func setUpActuator() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL),
              let createListSymbol = dlsym(handle, "MTDeviceCreateList"),
              let getIDSymbol = dlsym(handle, "MTDeviceGetDeviceID"),
              let createSymbol = dlsym(handle, "MTActuatorCreateFromDeviceID"),
              let openSymbol = dlsym(handle, "MTActuatorOpen"),
              let actuateSymbol = dlsym(handle, "MTActuatorActuate")
        else { return }

        let createList = unsafeBitCast(createListSymbol, to: CreateList.self)
        let getDeviceID = unsafeBitCast(getIDSymbol, to: GetDeviceID.self)
        let createActuator = unsafeBitCast(createSymbol, to: ActuatorCreate.self)
        let openActuator = unsafeBitCast(openSymbol, to: ActuatorOpen.self)
        actuate = unsafeBitCast(actuateSymbol, to: ActuatorActuate.self)

        let isBuiltIn: IsBuiltIn? = dlsym(handle, "MTDeviceIsBuiltIn").map {
            unsafeBitCast($0, to: IsBuiltIn.self)
        }

        guard let listPointer = createList() else { return }
        let list = Unmanaged<CFArray>.fromOpaque(listPointer).takeRetainedValue()

        // Prefer the built-in trackpad, fall back to the first device.
        var fallbackID: UInt64?
        for index in 0..<min(CFArrayGetCount(list), 16) {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            var deviceID: UInt64 = 0
            guard getDeviceID(device, &deviceID) == 0 else { continue }
            if fallbackID == nil { fallbackID = deviceID }
            if isBuiltIn?(device) == true {
                fallbackID = deviceID
                break
            }
        }

        guard let deviceID = fallbackID,
              let created = createActuator(deviceID),
              openActuator(created) == 0
        else { return }
        actuator = created
    }
}
