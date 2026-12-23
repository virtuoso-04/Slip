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

## Download

Grab the latest `Slip.dmg` from
[Releases](https://github.com/virtuoso-04/Slip/releases), open it, drag
Slip into Applications, and launch it. Setup is automated: no permission
grant in no-override mode, and Slip starts at login by itself. The DMG is
built and published automatically by GitHub Actions on every version tag.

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
never becomes a slide. Volume and brightness are changed by posting the
system directly and shows its own minimal HUD, so no permission grant
is required. An optional media-key mode is available in settings.

Because it uses a private framework, Slip is a personal build rather than
App Store material, and a macOS update could break touch reading.

## Privacy

No network, no files, no clipboard, no analytics, no auto-update.
Settings live in UserDefaults. The typing guard records only when a key
was pressed, never which key.

## License

MIT. See [LICENSE](LICENSE).
