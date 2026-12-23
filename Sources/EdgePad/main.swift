import AppKit
import EdgePadCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let engine = GestureEngine()
    private let reader = MultitouchReader()
    private let pointerFreeze = PointerFreeze()
    private let haptics = Haptics()
    private let hud = SlipHUD()
    private let settings = Settings()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var freezeRetryTimer: Timer?
    private var actionWindowStart: TimeInterval = 0
    private var actionsInWindow = 0
    private var sessionActive = true
    private var lastKeyTime: TimeInterval = 0
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One copy only. A second launch (login item plus manual open)
        // would double every volume step.
        if let bundleID = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).count > 1 {
            NSApplication.shared.terminate(nil)
            return
        }
        observeSessionChanges()
        observeTyping()
        // No permission prompt at launch. Slip checks the one grant it
        // uses and explains it in its own UI; granting happens in System
        // Settings, by the user, when they choose.
        LaunchAtLogin.enableOnFirstLaunchIfNeeded()
        settings.refreshPermission()
        settings.onChange = { [weak self] in self?.applySettings() }
        applySettings()
        setUpMenuBar()

        multitouchHandler = { [weak self] touches, timestamp in
            guard let self else { return }
            // Frames arrive on a framework thread; actions and UI go to main.
            DispatchQueue.main.async {
                guard self.settings.enabled, self.sessionActive else { return }
                // Typing guard: no gestures for a moment after a key
                // press, so palms resting on the pad while typing
                // cannot change volume or brightness.
                if self.settings.palmProtection,
                   ProcessInfo.processInfo.systemUptime - self.lastKeyTime < 0.7 {
                    self.engine.reset()
                    PointerFreeze.isFrozen = false
                    return
                }
                let actions = self.engine.handle(touches: touches, time: timestamp)
                PointerFreeze.isFrozen = !self.settings.noOverrideMode && self.settings.pointerFreezeEnabled && self.engine.isSliding
                for action in actions {
                    // Rate limit: even if something upstream goes wrong,
                    // Slip cannot fire media keys in a runaway loop.
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - self.actionWindowStart >= 1 {
                        self.actionWindowStart = now
                        self.actionsInWindow = 0
                    }
                    self.actionsInWindow += 1
                    guard self.actionsInWindow <= 60 else { break }
                    if self.settings.noOverrideMode {
                        if let shown = DirectControls.perform(action) {
                            self.hud.show(shown.label, level: shown.level)
                        }
                    } else {
                        MediaKeys.perform(action)
                    }
                    if self.settings.hapticsEnabled {
                        self.haptics.tick(strength: self.settings.hapticStrength)
                    }
                }
            }
        }

        if !reader.start() {
            showAlert(
                title: "Slip could not read the trackpad",
                message: "The private MultitouchSupport framework was unavailable, "
                    + "so edge gestures are off. This can happen after a macOS update."
            )
        }
    }

    /// No gestures while the Mac is asleep, the screen is locked, or
    /// another user session is active. Reset cleanly on the way out so
    /// nothing resumes mid-slide on wake.
    private func observeSessionChanges() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        let deactivate: (Notification) -> Void = { [weak self] _ in
            self?.sessionActive = false
            self?.engine.reset()
            PointerFreeze.isFrozen = false
        }
        let activate: (Notification) -> Void = { [weak self] _ in
            self?.sessionActive = true
            self?.settings.refreshPermission()
        }
        workspace.addObserver(forName: NSWorkspace.willSleepNotification,
                              object: nil, queue: .main, using: deactivate)
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification,
                              object: nil, queue: .main, using: deactivate)
        workspace.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification,
                              object: nil, queue: .main, using: deactivate)
        distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"),
                                object: nil, queue: .main, using: deactivate)
        workspace.addObserver(forName: NSWorkspace.didWakeNotification,
                              object: nil, queue: .main, using: activate)
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification,
                              object: nil, queue: .main, using: activate)
        workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification,
                              object: nil, queue: .main, using: activate)
        distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"),
                                object: nil, queue: .main, using: activate)
    }

    /// Records only when a key was pressed, never which key. The
    /// timestamp feeds the typing guard above.
    private func observeTyping() {
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            self?.lastKeyTime = ProcessInfo.processInfo.systemUptime
        }
    }

    private func applySettings() {
        settings.apply(to: engine)
        if !settings.enabled {
            PointerFreeze.isFrozen = false
            engine.reset()
        }
        if settings.pointerFreezeEnabled && !settings.noOverrideMode {
            startPointerFreezeWhenAllowed()
        } else {
            freezeRetryTimer?.invalidate()
            freezeRetryTimer = nil
            pointerFreeze.stop()
        }
    }

    /// The event tap behind pointer holding cannot be created until
    /// access is granted, which on first launch happens after the app
    /// has already started. Keep retrying for a while so granting
    /// access takes effect without relaunching Slip.
    private func startPointerFreezeWhenAllowed() {
        if pointerFreeze.start() { return }
        guard freezeRetryTimer == nil else { return }
        var attempts = 0
        freezeRetryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            attempts += 1
            if self.pointerFreeze.start() || attempts >= 90 {
                timer.invalidate()
                self.freezeRetryTimer = nil
            }
        }
    }

    private func setUpMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.title = "◧"
        item.button?.toolTip = "Slip"
        item.button?.target = self
        item.button?.action = #selector(togglePopover(_:))
        statusItem = item

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: SettingsView(settings: settings) { [weak self] in
                self?.quitApp()
            }
        )
        self.popover = popover
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            settings.refreshPermission()
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
app.run()
