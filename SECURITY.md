# Slip security and edge cases

Audit of v4, 2026-12-23.

## What Slip can access

- Trackpad finger positions, from the private MultitouchSupport framework.
- Pointer movement events, only while "Hold pointer still" is on, and
  only mouse-moved and drag events. No keyboard events are tapped.
- Sending media keys (volume, brightness, keyboard light, track, mute,
  play/pause). The key codes are a fixed allowlist in MediaKeys.swift.
- Its own UserDefaults settings. Nothing else is stored.

No network, no files, no clipboard, no screen or accessibility-tree
reading, no analytics, no auto-update. The one macOS grant it needs is
broad because macOS bundles it that way, not because Slip uses the
broad parts. Revoke it in System Settings at any time.

## Hardening in place

- Private framework symbols resolved with dlopen (RTLD_LOCAL) and dlsym
  from an absolute system path. Missing symbols disable the feature.
- Touch frames are untrusted input: finger count capped, non-finite
  coordinates dropped, coordinates clamped, duplicate IDs rejected.
- Settings are clamped on load and on apply. A corrupted preference
  cannot hang the app or turn the whole pad into an edge.
- Steps capped per frame and media keys rate-limited per second, so a
  bug cannot slam volume or fire keys in a loop.
- Pointer holding has a watchdog: if touch frames stop, the pointer
  unfreezes within 2 seconds. Turning it off disables the event tap.
- The event tap only re-enables itself while the user wants it and the
  grant is still present.
- Single instance only, so a login launch plus a manual open cannot
  double every step.
- Gestures pause on sleep, screen lock and fast user switching, and
  reset cleanly so nothing resumes mid-slide.
- Build script verifies the code signature and prints a SHA-256 of the
  binary.

## Known limits

- Ad-hoc signed personal build. Each rebuild changes the signature, so
  macOS may ask for the grant again. Sign with a Developer ID identity
  for a stable grant.
- MultitouchSupport is private. A macOS update can change or remove
  it; Slip then shows an alert and gestures stop, nothing worse.
- Two trackpads at once (built-in plus Magic Trackpad) share one
  gesture state machine. Simultaneous touches on both cancel out,
  which is safe but not magical.
- Secure input fields and the login window block synthetic events by
  design. Slip does not try to work around that.
