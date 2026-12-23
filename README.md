# Slip

<p align="center"><img src="docs/assets/icon.png" width="128" alt="Slip icon"></p>

**Your trackpad edges are controls now.**

Slip is a tiny macOS menu bar app that turns the edges of your MacBook
trackpad into sliders. Slide one finger along an edge, feel a haptic tick
per step, and never reach for the keyboard.

| Gesture | Action |
| --- | --- |
| Right edge slide | Volume |
| Left edge slide | Screen brightness |
| Top edge slide | Keyboard light |
| Bottom edge swipe | Previous / next track |
| Double-tap top-right corner | Mute |
| Double-tap bottom centre | Play / pause |

Every edge can be remapped or switched off from the menu bar panel.

## Features

- Haptic tick per step, with adjustable strength
- Palm protection while typing: palm-sized contacts and bottom-corner
  rests are ignored, and gestures pause briefly after key presses
- Pointer stays still while you slide
- Adjustable edge width and sensitivity
- Launches at login, starts itself on every restart
- Minimal icon, simple name, no account, no tracking, no network

## Download and setup

Setup is automated. No terminal, no permission grant, no account.

1. Download the latest `Slip-vX.Y.Z.dmg` from
   [Releases](https://github.com/virtuoso-04/Slip/releases).
2. Open the DMG and drag **Slip** into **Applications**.
3. Launch Slip from Applications. First launch only: if macOS blocks it,
   right-click Slip and choose **Open**, or allow it in System Settings,
   Privacy & Security. This is because the build is ad-hoc signed rather
   than notarised.
4. Look for the **◧** icon in the menu bar. Slip has no window and no
   Dock icon. Click ◧ to customise edges, sensitivity, haptics and more.
5. Slide one finger along the right edge for volume or the left edge for
   brightness. That is it.

Slip starts at login by itself, so it is ready after every restart.
Default no-override mode needs no System & App Protection Override and
no Accessibility grant. Pointer holding and the typing guard are the only
features that use that optional grant, and they stay off until you turn
no-override mode off in the panel.

To uninstall: quit Slip from the ◧ panel, drag Slip from Applications to
the Trash, and remove it from System Settings, General, Login Items if
it is listed there.

## Install from source

Requires macOS 13 or later and a MacBook trackpad. Build from source:

```sh
git clone https://github.com/virtuoso-04/Slip.git
cd slip
swift test
./scripts/build-app.sh
cp -R Slip.app /Applications/
open /Applications/Slip.app
```

No permission grant is needed. Slip's default no-override mode controls
volume through CoreAudio, brightness and keyboard light through the same
private frameworks the system keys use, and media transport through
MediaRemote, with its own small HUD. No System & App Protection Override,
no Accessibility grant, and it never reads your screen, files, clipboard
or network. The optional grant only adds pointer holding and the typing
guard. See [SECURITY.md](SECURITY.md) for the full audit.

## How it works

macOS has no public API for raw trackpad finger positions, so Slip reads
contact frames from Apple's private MultitouchSupport framework, resolved
with `dlopen`/`dlsym` so a missing symbol disables the feature instead of
crashing. A gesture must start at the edge, so normal pointer movement
never becomes a slide. In no-override mode Slip changes volume through
CoreAudio, brightness and keyboard light through the same private
frameworks the system keys use, and media transport through MediaRemote,
showing its own minimal HUD. An optional media-key mode is available in
settings for people who prefer the native HUD.

Because it uses a private framework, Slip is a personal build rather than
App Store material, and a macOS update could break touch reading.

## Releasing a new version (maintainer)

The DMG is built and published automatically by GitHub Actions:

1. Bump the version in `scripts/build-app.sh` and push to `main`.
2. On GitHub, open **Actions**, choose **Build and release Slip.dmg**,
   click **Run workflow**, and enter the version, for example `v0.7.0`.
   Pushing a `v*` tag does the same thing.
3. GitHub's Mac runner runs the tests, builds `Slip.app`, packages
   `Slip-vX.Y.Z.dmg` with drag-to-Applications setup plus a SHA-256
   checksum, and publishes both under
   [Releases](https://github.com/virtuoso-04/Slip/releases).

## Privacy

No network, no files, no clipboard, no analytics, no auto-update.
Settings live in UserDefaults. The typing guard records only when a key
was pressed, never which key.

## License

MIT. See [LICENSE](LICENSE).
