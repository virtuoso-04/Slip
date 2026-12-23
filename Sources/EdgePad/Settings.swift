import AppKit
import ApplicationServices
import Combine
import EdgePadCore
import SwiftUI

/// Everything the menu bar UI can customise, persisted in UserDefaults.
/// No accounts, no network, no files beyond these preferences.
final class Settings: ObservableObject {
    var onChange: (() -> Void)?

    @Published var enabled: Bool { didSet { save(enabled, "enabled") } }
    @Published var hapticsEnabled: Bool { didSet { save(hapticsEnabled, "hapticsEnabled") } }
    @Published var hapticStrength: Double { didSet { save(hapticStrength, "hapticStrength") } }
    @Published var pointerFreezeEnabled: Bool { didSet { save(pointerFreezeEnabled, "pointerFreezeEnabled") } }
    @Published var palmProtection: Bool { didSet { save(palmProtection, "palmProtection") } }
    @Published var noOverrideMode: Bool { didSet { save(noOverrideMode, "noOverrideMode") } }
    private var syncingLaunchAtLogin = false
    @Published var launchAtLogin: Bool {
        didSet {
            guard !syncingLaunchAtLogin, launchAtLogin != oldValue else { return }
            LaunchAtLogin.setEnabled(launchAtLogin)
            onChange?()
        }
    }
    @Published var edgeWidth: Double { didSet { save(edgeWidth, "edgeWidth") } }
    @Published var sensitivity: Double { didSet { save(sensitivity, "sensitivity") } }
    @Published var rightEdge: String { didSet { save(rightEdge, "rightEdge") } }
    @Published var leftEdge: String { didSet { save(leftEdge, "leftEdge") } }
    @Published var topEdge: String { didSet { save(topEdge, "topEdge") } }
    @Published var bottomSwipe: Bool { didSet { save(bottomSwipe, "bottomSwipe") } }
    @Published var topRightDoubleTap: String { didSet { save(topRightDoubleTap, "topRightDoubleTap") } }
    @Published var bottomDoubleTap: String { didSet { save(bottomDoubleTap, "bottomDoubleTap") } }
    @Published var permissionGranted = false

    init() {
        let defaults = UserDefaults.standard
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        hapticsEnabled = defaults.object(forKey: "hapticsEnabled") as? Bool ?? true
        hapticStrength = Self.clamp(defaults.object(forKey: "hapticStrength") as? Double ?? 2, 1...3, 2)
        pointerFreezeEnabled = defaults.object(forKey: "pointerFreezeEnabled") as? Bool ?? true
        palmProtection = defaults.object(forKey: "palmProtection") as? Bool ?? true
        noOverrideMode = defaults.object(forKey: "noOverrideMode") as? Bool ?? true
        launchAtLogin = LaunchAtLogin.isEnabled
        edgeWidth = Self.clamp(defaults.object(forKey: "edgeWidth") as? Double ?? 0.055, 0.03...0.10, 0.055)
        sensitivity = Self.clamp(defaults.object(forKey: "sensitivity") as? Double ?? 1.0, 0.5...1.8, 1.0)
        rightEdge = defaults.string(forKey: "rightEdge") ?? "Volume"
        leftEdge = defaults.string(forKey: "leftEdge") ?? "Brightness"
        topEdge = defaults.string(forKey: "topEdge") ?? "Keyboard light"
        bottomSwipe = defaults.object(forKey: "bottomSwipe") as? Bool ?? true
        topRightDoubleTap = defaults.string(forKey: "topRightDoubleTap") ?? "Mute"
        bottomDoubleTap = defaults.string(forKey: "bottomDoubleTap") ?? "Play / pause"
        refreshPermission()
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }

    private func save(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        onChange?()
    }

    /// The one permission Slip uses. Checked without prompting:
    /// the app never asks for access it is not using, and never reads
    /// the accessibility tree, files, clipboard or network.
    func refreshPermission() {
        permissionGranted = CGPreflightPostEventAccess() && AXIsProcessTrusted()
        let actualLaunch = LaunchAtLogin.isEnabled
        if launchAtLogin != actualLaunch {
            // Reflect System Settings without re-registering.
            syncingLaunchAtLogin = true
            launchAtLogin = actualLaunch
            syncingLaunchAtLogin = false
        }
    }

    func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func apply(to engine: GestureEngine) {
        engine.config.edgeWidth = Float(edgeWidth)
        engine.config.stepDistance = Float(0.045 / max(sensitivity, 0.1))
        engine.config.rightEdgeTarget = Self.target(rightEdge)
        engine.config.leftEdgeTarget = Self.target(leftEdge)
        engine.config.topEdgeTarget = Self.target(topEdge)
        engine.config.bottomSwipeEnabled = bottomSwipe
        engine.config.topRightDoubleTap = Self.tap(topRightDoubleTap)
        engine.config.bottomDoubleTap = Self.tap(bottomDoubleTap)
        engine.config.palmProtection = palmProtection
        engine.config = GestureEngine.sanitised(engine.config)
    }

    private static func target(_ name: String) -> EdgeTarget {
        switch name {
        case "Volume": return .volume
        case "Brightness": return .brightness
        case "Keyboard light": return .keyboard
        default: return .off
        }
    }

    private static func tap(_ name: String) -> TapAction {
        switch name {
        case "Mute": return .mute
        case "Play / pause": return .playPause
        default: return .off
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    var onQuit: () -> Void

    private let edgeOptions = ["Volume", "Brightness", "Keyboard light", "Off"]
    private let tapOptions = ["Mute", "Play / pause", "Off"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Slip").font(.headline)
                    Spacer()
                    Toggle("", isOn: $settings.enabled).labelsHidden()
                }
                Text(settings.enabled ? "Edge gestures are on." : "Edge gestures are off.")
                    .font(.caption).foregroundStyle(.secondary)

                Divider()
                Text("Edges").font(.subheadline).bold()
                picker("Right edge", selection: $settings.rightEdge, options: edgeOptions)
                picker("Left edge", selection: $settings.leftEdge, options: edgeOptions)
                picker("Top edge", selection: $settings.topEdge, options: edgeOptions)
                Toggle("Bottom swipe: previous / next track", isOn: $settings.bottomSwipe)
                picker("Double-tap top-right", selection: $settings.topRightDoubleTap, options: tapOptions)
                picker("Double-tap bottom centre", selection: $settings.bottomDoubleTap, options: tapOptions)

                Divider()
                Text("Feel").font(.subheadline).bold()
                slider("Edge width", value: $settings.edgeWidth, range: 0.03...0.10,
                       label: settings.edgeWidth < 0.045 ? "Narrow" : settings.edgeWidth > 0.07 ? "Wide" : "Medium")
                slider("Sensitivity", value: $settings.sensitivity, range: 0.5...1.8,
                       label: settings.sensitivity < 0.8 ? "Slow" : settings.sensitivity > 1.3 ? "Fast" : "Medium")
                Toggle("Haptic ticks", isOn: $settings.hapticsEnabled)
                if settings.hapticsEnabled {
                    slider("Haptic strength", value: $settings.hapticStrength, range: 1...3,
                           label: settings.hapticStrength < 1.5 ? "Light" : settings.hapticStrength > 2.5 ? "Strong" : "Medium")
                }
                Toggle("Hold pointer still while sliding", isOn: $settings.pointerFreezeEnabled)
                Toggle("Palm protection while typing", isOn: $settings.palmProtection)
                Toggle("No-override mode (recommended)", isOn: $settings.noOverrideMode)
                Text("Slip controls volume, brightness, keyboard light and media directly, with its own HUD. No System & App Protection Override, no Accessibility grant. Pointer holding and the typing guard need that grant, so they stay off in this mode.")
                    .font(.caption2).foregroundStyle(.secondary)
                Toggle("Launch at login", isOn: $settings.launchAtLogin)

                Divider()
                Text("Permission").font(.subheadline).bold()
                if settings.permissionGranted {
                    Label("Access granted. Used only to send media keys and hold the pointer still.",
                          systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Label("Access not granted. In no-override mode Slip still works fully; the grant only adds pointer holding and the typing guard.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Open Privacy Settings") { settings.openPermissionSettings() }
                }
                Text("On macOS 27.3 and later this lives in System & App Protection Override. Choose Apps cannot deliver system-wide media keys, so Slip needs Override System Protections there. You can remove it any time.")
                    .font(.caption2).foregroundStyle(.secondary)

                Divider()
                HStack {
                    Button("Refresh status") { settings.refreshPermission() }
                    Spacer()
                    Button("Quit Slip") { onQuit() }
                }
            }
            .padding(16)
        }
        .frame(width: 320, height: 560)
        .onAppear { settings.refreshPermission() }
    }

    private func picker(_ title: String, selection: Binding<String>, options: [String]) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker("", selection: selection) {
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 150)
        }
    }

    private func slider(_ title: String, value: Binding<Double>,
                        range: ClosedRange<Double>, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }
}
