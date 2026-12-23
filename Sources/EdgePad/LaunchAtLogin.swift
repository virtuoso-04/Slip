import Foundation
import ServiceManagement

/// Launch at login through SMAppService (macOS 13+). The system status is
/// the source of truth, because the user can also flip the login item in
/// System Settings behind the app's back.
enum LaunchAtLogin {
    private static let preferenceKey = "launchAtLoginPreference"

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    /// First launch of a version with this feature turns it on, since that
    /// is what was asked for. After that, the menu toggle and System
    /// Settings are in charge and we never re-register on our own.
    static func enableOnFirstLaunchIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: preferenceKey) == nil else { return }
        defaults.set(true, forKey: preferenceKey)
        setEnabled(true)
    }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: preferenceKey)
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else if SMAppService.mainApp.status == .enabled
                        || SMAppService.mainApp.status == .requiresApproval {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Already registered, approval needed, or running unbundled via
            // `swift run`. The menu state is re-read from the system, so a
            // failure here shows up honestly instead of pretending.
            NSLog("Slip launch at login change failed: \(error.localizedDescription)")
        }
    }

    static func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
