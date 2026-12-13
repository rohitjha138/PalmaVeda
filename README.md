<p align="center"><img src="PalmaVeda-iOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="140" alt="PalmaVeda palm mark"></p>

# PalmaVeda™

Your Mac, in your hand. Use your Mac from your iPhone or iPad: see its screen live and sharp, scroll and tap it
like an iPad, write and draw on it with Apple Pencil, unlock it with Face ID, from the sofa or from anywhere.
No accounts, no cloud, no analytics. Your devices only talk to each other. Made by ANANTA System™.

<p align="center"><a href="docs/media/palmaveda-promo.mp4"><img src="docs/media/preview.png" alt="PalmaVeda: scroll, grab tabs, write with Apple Pencil, unlock with Face ID"></a><br>
<sub>▶︎ <a href="docs/media/palmaveda-promo.mp4">Watch the 24-second video</a></sub></p>

## What it does

- **Sharp live screen:** your Mac at its native resolution (up to 4K), hardware HEVC video at 30 fps.
- **Touch it like an iPad:**
  - Tap to click.
  - Drag a tab, a window's title bar, a slider or a Dock icon to move it, like a touch screen.
  - Drag anywhere else to scroll, with glide. Two fingers always scroll.
  - Touch and hold, then drag, to select or move things.
  - Two-finger tap to right-click.
  - Pinch to zoom the picture.
  - Make the Mac's windows and text bigger or smaller with the magnifier buttons, so everything is easy to touch.
    Your Mac goes back to its own size when you stop mirroring.
  - Three-finger swipes to switch desktops.
- **Apple Pencil:**
  - By default it scrolls and taps like a finger.
  - Turn on **Draw** to write and draw with pressure, with palm rejection.
  - Hover moves the pointer on iPads that support it.
  - Double-tap or squeeze the Pencil for a right-click.
- **Unlock your Mac from the iPad:** Face ID or Touch ID releases your Mac password, saved only on the iPad,
  and PalmaVeda types it at the Mac's lock screen.
- **Anywhere:**
  - Same Wi-Fi, or peer-to-peer with no router at all.
  - From any other network through Tailscale. The Mac finds its Tailscale address by itself.
- **Lid closed:** keeps going on an external monitor, or on a virtual screen with no monitor attached.
- **Control centre:**
  - CPU, memory, battery and temperature.
  - Sleep, restart, shut down and lock.
  - Media and volume keys, typing and shortcuts.
  - Launch and quit apps.
- **Private by design:**
  - End-to-end encryption: Ed25519, X25519, ChaCha20-Poly1305 with replay protection.
  - Pairing needs a click on Allow on the Mac and a matching number on both screens.

## Install it (about 10 minutes)

PalmaVeda is free to install and use on your own devices. You build it with Xcode and a free Apple account.

1. On your Mac, install Xcode from the App Store, then `brew install xcodegen`.
2. Download this repository and run `xcodegen` in it.
3. Open `PalmaVeda.xcodeproj`. In Signing & Capabilities, pick your own team for both targets. Xcode →
   Settings → Accounts lets you add your Apple ID. This is the only change the licence allows.
4. Start the Mac app: `cd PalmaVeda-macOS && swift run`. A palm appears in the menu bar. Allow Screen
   Recording and Accessibility when it asks.
5. Plug in your iPhone or iPad, choose it at the top of Xcode and press ▶︎.
6. On the device:
   1. Turn on Developer Mode in Settings → Privacy & Security. The device restarts.
   2. In Settings → General → VPN & Device Management, trust your Apple ID.
7. Open PalmaVeda, tap your Mac, and click **Allow** on the Mac.

With a free Apple account the app stops opening after 7 days. Press ▶︎ in Xcode again to renew it.

**Away from home:** install [Tailscale](https://tailscale.com) on the Mac and on the iPhone or iPad, signed in
to the same account. PalmaVeda then reconnects on its own from any network. If the Mac is asleep or switched off,
nothing can reach it. Use *Stay awake with lid closed* in the Mac menu, and keep the Mac plugged in.

## Supported devices

| Device | Supported |
|---|---|
| iPhone | iPhone 11 and newer, including iPhone SE (2nd gen and later), on iOS 26+ |
| iPad | M-series only: iPad Pro and iPad Air with M1 or later, on iPadOS 26+ |
| Mac | Any Mac on macOS 14 Sonoma or later |

## How it's built

| Folder | What it is |
|---|---|
| `SharedKit/` | Swift package: wire protocol, end-to-end encryption, HEVC video, connection logic, the palm mark |
| `PalmaVeda-macOS/` | Menu-bar app on the Mac: screen capture, input, Allow prompt, virtual screen |
| `PalmaVeda-iOS/` | iPhone and iPad app: dashboard, live screen with touch and Pencil, Face ID, Mac picker |
| `docs/` | [Architecture & protocol](docs/ARCHITECTURE.md) · [Setup & permissions](docs/SETUP.md) |

`./scripts/test.sh` runs the encryption, video and real-network tests.

## Privacy

PalmaVeda collects nothing. See [PRIVACY.md](PRIVACY.md).

## Licence and trademarks

© 2026 Rohit Jha, trading as ANANTA System. All rights reserved.

You may build PalmaVeda unchanged and use it on your own devices. You may not change it, redistribute it or use
it in another product. See [LICENSE](LICENSE). PalmaVeda™, ANANTA System™ and the palm mark are trademarks of
Rohit Jha. See [TRADEMARK.md](TRADEMARK.md).
