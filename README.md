# PalmaVeda

Use your Mac from your iPhone or iPad. See its screen live, tap to click, type, skip a song, check the battery or
restart it, without getting up. It works on the same Wi‑Fi with no internet at all, or from anywhere through your own
Tailscale or Headscale network. There are no accounts, no cloud and no analytics. Made by ANANTA System.

## Getting it

Free and open source under the MIT licence. You build it with Xcode on your own Mac and put it on your own
iPhone or iPad with a free Apple account. No App Store needed.

### Install on your iPhone or iPad (about 10 minutes)

1. On your Mac, install Xcode from the App Store, then `brew install xcodegen`.
2. Clone this repo and run `xcodegen` in it. In `project.yml`, set `DEVELOPMENT_TEAM` to your own team
   first (Xcode → Settings → Accounts → add your Apple ID; the team ID is shown there), or pick your team in
   Xcode's Signing & Capabilities tab.
3. Start the Mac side: `cd PalmaVeda-macOS && swift run`. An eye appears in the menu bar. Allow Screen Recording
   and Accessibility when it asks.
4. Plug in your iPhone or iPad, open `PalmaVeda.xcodeproj`, pick your device at the top and press ▶︎.
5. On the device: Settings → Privacy & Security → Developer Mode → on (it restarts), then
   Settings → General → VPN & Device Management → trust your Apple ID.
6. Open PalmaVeda, tap your Mac, click Allow on the Mac. Done.

With a free Apple account the app stops opening after 7 days; press ▶︎ in Xcode again to renew it.

| Folder | What it is |
|---|---|
| `SharedKit/` | Swift package: wire protocol, end-to-end encryption, connection logic, `BlinkingEyesLogoView` |
| `PalmaVeda-macOS/` | Menu-bar host app (`MacCommandExecutor`, Allow prompt) |
| `PalmaVeda-iOS/` | iPhone / iPad controller (`ControllerDashboardView`, `ScreenMirrorView`, Face ID gate, Mac picker) |
| `docs/` | [Architecture & protocol](docs/ARCHITECTURE.md) · [Setup, permissions & packaging](docs/SETUP.md) |
| `scripts/` | `build-mac.sh` (.app + .dmg), `build-ios.sh` (unsigned .ipa), `render-icon.sh` |

## Supported devices

| Device | Supported |
|---|---|
| iPhone | iPhone 11 and newer, including iPhone SE (2nd gen and later), on iOS 26+ |
| iPad | M-series only: iPad Pro and iPad Air with M1, M2, M3, M4, M5 (and later), on iPadOS 26+ |
| Mac | Any Mac on macOS 14 Sonoma or later |

Other iPads can install the app but it shows a "needs an M1 iPad" screen.

## Quick start

```bash
./scripts/test.sh                   # crypto + real loopback test
cd PalmaVeda-macOS && swift run      # host appears in the menu bar
brew install xcodegen && xcodegen   # then open PalmaVeda.xcodeproj and run the PalmaVeda scheme on your iPhone
```

## What works today

- Tap your Mac, check the matching number, click Allow on the Mac. After that it reconnects by itself every time.
- End-to-end encryption: Ed25519 identities, Curve25519 key agreement, ChaCha20‑Poly1305 with replay protection
- Bonjour + peer-to-peer Wi‑Fi (AWDL) discovery, automatic fallback to a Tailscale address, reconnect on network change
- Sharp screen mirroring: native resolution (up to 4K) as hardware HEVC video at 30 fps
- Touch it like an iPad: tap to click, drag to scroll with glide, touch and hold then drag to select or move,
  two-finger tap to right-click, pinch to zoom the picture, three-finger swipes to switch desktops
- Apple Pencil: write and draw with pressure, palm rejection, hover moves the pointer on iPads that support it,
  double-tap or squeeze for right-click
- Lid closed: keeps going on an external monitor, or on a virtual screen with no monitor attached
- Telemetry: CPU, memory, battery, thermal state, Wi‑Fi name
- Sleep, restart, shut down, lock, keep awake
- Trackpad, typing, shortcut keys, media and volume keys
- List, launch, quit, force-quit, hide and focus apps
- Face ID to open the app, and again for restart, shut down and force quit

## Planned (not built yet)

File browser and transfer, clipboard sync, remote terminal, custom
ANANTA Shortcuts, Wake-on-LAN. See [ARCHITECTURE.md](docs/ARCHITECTURE.md#roadmap) for how each fits the protocol.

## Privacy

PalmaVeda collects nothing. Your two devices talk only to each other. See [PRIVACY.md](PRIVACY.md).

## Licence and names

The code is MIT licensed ([LICENSE](LICENSE)). The PalmaVeda name, the ANANTA System name and the logo are not;
if you ship your own build, give it your own name and icon. See [TRADEMARK.md](TRADEMARK.md).
Putting a build on the App Store: [docs/APP_STORE.md](docs/APP_STORE.md).
