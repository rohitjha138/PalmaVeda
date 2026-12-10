# Setup, permissions and packaging

## 1. Requirements

| To | You need |
|---|---|
| Build and run the Mac host | macOS 14+, Command Line Tools (`xcode-select --install`) |
| Build the iPhone app | Full Xcode 26+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) |
| Install on an iPhone | A free Apple ID (Xcode, AltStore or SideStore). No paid or Enterprise account needed |
| Remote mode | [Tailscale](https://tailscale.com) or self-hosted [Headscale](https://github.com/juanfont/headscale) on both devices |

## 2. Generate the Xcode project

```bash
xcodegen          # creates PalmaVeda.xcodeproj from project.yml (iOS app + Mac app + SharedKit)
open PalmaVeda.xcodeproj
```

Set your Team under **Signing & Capabilities** for each target. With a free Apple ID, change the bundle
identifiers in `project.yml` to something unique to you (for example `io.github.yourname.palmaveda`).

## 3. Info.plist keys

**iOS** (`PalmaVeda-iOS/Info.plist`)

| Key | Why |
|---|---|
| `NSLocalNetworkUsageDescription` | iOS asks before any local network access |
| `NSBonjourServices` = `_palmaveda._tcp` | Without it, Bonjour browsing silently finds nothing |
| `NSFaceIDUsageDescription` | Face ID unlock |

**macOS** (`PalmaVeda-macOS/Resources/Info.plist`)

| Key | Why |
|---|---|
| `LSUIElement` = true | Menu bar only, no Dock icon |
| `NSAppleEventsUsageDescription` | Restart / shut down through System Events |
| `NSLocalNetworkUsageDescription` | Shown on macOS 15+ when the listener starts |

## 4. Entitlements

The Mac host is **not sandboxed**: the App Sandbox blocks posting keyboard and mouse events. It is signed
with the hardened runtime and one entitlement, `com.apple.security.automation.apple-events`, so it may send
Apple Events. The iOS app needs no special entitlements.

## 5. macOS privacy permissions (TCC)

Open **System Settings → Privacy & Security** and allow PalmaVeda under:

| Setting | Needed for | Prompted? |
|---|---|---|
| **Accessibility** | Trackpad, typing, shortcut keys, media and brightness keys | The menu shows an **Allow Accessibility** button |
| **Automation → System Events** | Restart and shut down | macOS asks on first use |
| **Local Network** (macOS 15+) | Accepting connections | macOS asks at launch |
| **Screen Recording** | Screen mirroring | The menu shows an **Allow Screen Recording** button. Quit and reopen PalmaVeda after allowing it |
| Full Disk Access | File browser outside your home folder (not built yet) | — |

macOS ties these permissions to the app's code signature. An ad-hoc signed build gets a new signature on
every rebuild, so you may have to remove and re-add PalmaVeda in Accessibility after updating. A Developer ID
signature avoids that.

To reset during development:

```bash
tccutil reset Accessibility io.github.rohitjha138.palmaveda.host
```

**Wi‑Fi name:** macOS only reveals the SSID to apps with Location permission. Without it the dashboard just hides the Wi‑Fi row.

**Lock:** "Lock" turns the display off. It locks only if *Require password after screen saver begins or display is turned off* is set to *Immediately* (System Settings → Lock Screen).

## 6. Remote mode

1. Install Tailscale (or join your Headscale server) on the Mac and the iPhone, same account/tailnet.
2. In the Mac menu, enter the Mac's Tailscale address (`100.x.y.z` or its MagicDNS name) **before** you click Pair.
3. The phone learns the address on its next connection. When it can't find the Mac on the local network, it connects there.

The Mac must be awake. Lid closed works only in clamshell mode (power + external display). Use **Keep Mac awake** in the app.

## 7. Using PalmaVeda with the lid closed

The Mac has to be **awake**, **showing a screen** and **unlocked** for mirroring to work. A closed MacBook
is none of those by default: it goes to sleep, its Wi‑Fi switches off, and nothing can reach it.

| Setup | Works? |
|---|---|
| Lid closed + power + external monitor (clamshell mode) | **Yes.** Fully supported by macOS |
| Lid closed + power + HDMI "dummy plug" (about £5, pretends to be a monitor) | **Yes**, same as clamshell |
| Lid closed + **Stay awake with lid closed** toggle in the PalmaVeda menu | Mac stays reachable (status, power, apps, typing). **Mirroring untested**: macOS may switch off the only display |
| Lid closed, nothing else | No. The Mac is asleep |

The toggle runs `pmset -a disablesleep 1` and asks for your admin password. Keep the Mac plugged in, and
**turn it off before putting the Mac in a bag**: a closed Mac that never sleeps can overheat.

**Locked screen:** closing the lid locks the Mac. macOS does not accept typed input from apps like PalmaVeda
on the lock screen, so you can't type your password from the phone. The mirror view shows "Your Mac is
locked" when that happens. If you need to unlock remotely, turn on **System Settings → General → Sharing →
Screen Sharing** and use any VNC app on the iPhone or iPad; Apple's own Screen Sharing works at the lock screen.

## 8. Packaging

### Mac `.app` and `.dmg`

```bash
./scripts/build-mac.sh                                   # ad-hoc signed, universal (Apple silicon + Intel)
SIGN_IDENTITY="Developer ID Application: You (TEAMID)" ./scripts/build-mac.sh
```

Output goes to `dist/`. Users opening an ad-hoc build must right-click → **Open** the first time (or run
`xattr -dr com.apple.quarantine /Applications/PalmaVeda.app`). To remove that step, sign with Developer ID and notarize:

```bash
xcrun notarytool submit dist/PalmaVeda.dmg --apple-id you@example.com --team-id TEAMID --wait
xcrun stapler staple dist/PalmaVeda.dmg
```

### iPhone `.ipa`

```bash
./scripts/build-ios.sh     # unsigned dist/PalmaVeda.ipa
```

Install it with **AltStore** or **SideStore**, which re-sign it with your Apple ID. Free Apple IDs must
refresh the app every 7 days (AltStore does it automatically). Or run it straight from Xcode on a cable-connected iPhone.

### GitHub Actions

`.github/workflows/build.yml` runs the tests, builds the `.dmg` and the unsigned `.ipa` on every push, and
attaches both to a GitHub Release when you push a tag like `v0.1.0`.

## 9. Troubleshooting

| Symptom | Fix |
|---|---|
| Phone stuck on "Looking for your Mac…" | Allow Local Network for PalmaVeda on the iPhone (Settings → Privacy & Security → Local Network) |
| "The Mac didn't allow this device" | Nobody clicked **Allow** within 60 s, or **Don't Allow** was clicked. Tap the Mac again |
| "This Mac no longer trusts this device" | **Unpair all** was used. Forget the Mac on the phone and pair again |
| Buttons work but the mouse does nothing | Accessibility permission is missing or stale. Remove PalmaVeda from the list and add it again |
| Restart does nothing | Allow PalmaVeda under Automation → System Events |
