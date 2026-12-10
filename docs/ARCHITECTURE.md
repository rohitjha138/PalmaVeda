# PalmaVeda architecture and protocol (v1)

## System

```mermaid
flowchart LR
  subgraph iPhone["PalmaVeda (iOS)"]
    UI[ControllerDashboardView] --> CM[ConnectionManager]
    FaceID[LocalAuthentication] --> UI
    KC1[(Keychain: identity, pairing)] --> CM
  end
  subgraph Mac["PalmaVeda Host (macOS menu bar)"]
    HS[HostServer] --> EX[MacCommandExecutor]
    EX --> OS[CGEvent · NSWorkspace · AppleScript · IOKit · pmset]
    KC2[(Keychain: identity, trusted phones)] --> HS
  end
  CM -- "Bonjour _palmaveda._tcp over Wi‑Fi or AWDL (no internet)" --> HS
  CM -- "TCP to Tailscale/Headscale address (anywhere)" --> HS
```

Everything is in `SharedKit`, so the two apps cannot disagree about the protocol.

## Keys

| Key | Type | Where | Purpose |
|---|---|---|---|
| Identity | Ed25519 (`Curve25519.Signing`) | Keychain, `WhenUnlockedThisDeviceOnly` | Proves who each device is |
| Ephemeral | X25519 (`Curve25519.KeyAgreement`) | Memory, new per connection | Forward secrecy |
| Session | 2 × 256-bit ChaCha20‑Poly1305 | Memory | One key per direction |

The spec asked for the Secure Enclave. The Secure Enclave only holds P‑256 keys, so the Curve25519 keys
live in the Keychain, marked this-device-only so they never sync to iCloud or restore to another device.

## Pairing

Nothing to type or scan, like Bluetooth pairing:

1. The phone lists Macs on the same network (Bonjour TXT record `name`). You tap yours.
2. The handshake runs. Both sides derive a 6-digit number from `SHA256("palmaveda-code" ‖ T)`.
3. The Mac shows **Allow “iPhone” to control this Mac? 123 456**. The phone shows the same number.
   A man in the middle would make the transcripts differ, so the numbers would not match.
4. On **Allow**, the Mac stores the phone's identity key and the phone stores the Mac's (`PairedMac`).
   Later connections are checked against those keys and need no prompt. The phone learns the Mac's
   Tailscale address from status replies, so remote mode needs no setup on the phone.

One prompt at a time, 60 s timeout, so the network can't spam the owner. **Unpair all** in the Mac menu revokes every phone.

## Handshake

All frames are `UInt32 big-endian length || body`. Handshake bodies are JSON and capped at 4 KiB; session frames are capped at 1 MiB.

```mermaid
sequenceDiagram
  participant P as iPhone
  participant M as Mac
  P->>M: ClientHello {version, identityP, ephemeralP}
  Note over M: T = "palmaveda-v1" ‖ idP ‖ ephP ‖ idM ‖ ephM
  M->>P: HostHello {identityM, ephemeralM, sign_idM("host" ‖ T)}
  Note over P: verify signature; once paired, idM must equal the saved key
  Note over P,M: secret = X25519(ephP, ephM)<br/>salt = SHA256(T)<br/>kC2H = HKDF(secret, salt, "palmaveda c2h")<br/>kH2C = HKDF(secret, salt, "palmaveda h2c")
  P->>M: seal_kC2H(ClientAuth {sign_idP("client" ‖ T), deviceName})
  Note over M: verify signature, then idP is trusted OR the owner clicks Allow
  M->>P: seal_kH2C(Reply.ok)
  P-->>M: seal(Command) …
  M-->>P: seal(Reply) …
```

- Both signatures cover the whole transcript, so a man in the middle cannot swap ephemeral keys.
- The role prefix (`"host"`/`"client"`) stops one side's signature from being replayed as the other's.
- Separate keys per direction mean the two sides can never reuse a nonce under the same key.

## Session frames

```
nonce (implicit, not sent) = 0x00000000 ‖ counter (UInt64 big-endian), one counter per direction
frame body                 = ChaCha20-Poly1305 ciphertext ‖ 16-byte tag
plaintext                  = JSON of Command (phone→Mac) or Reply (Mac→phone)
```

The receiver uses its own expected counter, so a replayed, reordered, dropped or tampered frame fails
authentication and the connection closes. This relies on TCP's ordering.

`Command` and `Reply` are Swift `Codable` enums in [`Protocol.swift`](../SharedKit/Sources/SharedKit/Protocol.swift).
The Mac only runs typed commands: there is no "run this string" command.

## Connection state machine

```mermaid
stateDiagram-v2
  [*] --> discovering: start(pairing)
  discovering --> connecting_local: Bonjour finds service named fingerprint(idM)
  discovering --> connecting_remote: 2 s with no match
  connecting_local --> connecting_remote: failed or 5 s timeout
  connecting_local --> connected_local: handshake ok
  connecting_remote --> connected_remote: handshake ok
  connecting_remote --> waiting: failed, timeout, or no remote address
  connected_local --> waiting: connection drops
  connected_remote --> waiting: connection drops
  waiting --> discovering: backoff 2, 4, 8 … 30 s
  connected_remote --> discovering: network changed (NWPathMonitor)
  connected_local --> discovering: network changed
```

- The Bonjour service name is the first 8 bytes of SHA‑256 of the Mac's identity key, so the phone finds
  *its* Mac among several. Names are not secret; the handshake is what proves identity.
- `includePeerToPeer = true` lets the connection run over AWDL, so it works with no router.
- Remote mode is a plain TCP connection to the Mac's Tailscale/Headscale address. The WireGuard tunnel is
  run by the Tailscale app on both devices; PalmaVeda's own encryption still runs inside it. Headscale keeps
  the coordination server under your control. No PalmaVeda server exists anywhere.

## Screen mirroring

```mermaid
sequenceDiagram
  participant P as iPhone
  participant M as Mac
  P->>M: screen(true)
  Note over M: first watcher → ScreenCaptureKit starts (main display, native pixels, ≤4K wide, ≤30 fps)
  M-->>P: frame(HEVC keyframe + VPS/SPS/PPS)
  M-->>P: frame(HEVC delta) …  ≤6 in flight
  P->>M: frameAck
  P->>M: smoothScroll / pen / pointer
  P->>M: screen(false)
  Note over M: last watcher gone → capture stops
```

- Frames are `Reply.frame(VideoFrame)` messages on the same encrypted channel as everything else: hardware HEVC
  (VideoToolbox, real time, no B-frames), AVCC payload, parameter sets only on keyframes.
- Each delta needs the frame before it. A viewer that falls behind (6 frames in flight) skips frames until the next
  keyframe, and keyframes are requested at most once a second, so a slow link shows a lower frame rate, never a
  growing delay. A new viewer, or a phone back from the background (`Command.keyframe`), gets a keyframe re-encoded
  from the last captured picture, so a still screen still shows up.
- ScreenCaptureKit only produces frames when the screen changes, so an idle screen costs nothing. When displays
  change (lid closed on a monitor, monitor unplugged) capture restarts on the new main display.
- `pointer` / `pen` coordinates are 0…1 across the Mac's main display, so the phone needs no screen geometry.
  Quick presses in the same place become double and triple clicks; `pen` adds pressure.
- `smoothScroll` carries trackpad gesture and momentum phases, so Mac apps scroll, bounce and glide natively.

## Roadmap

Each feature is a new `Command`/`Reply` case plus a handler. Bump `PalmaVedaProtocol.version` when the wire format changes.

| Feature | Plan |
|---|---|
| Files | `listDirectory(path)`, chunked `read`/`write` (≤ 512 KiB per frame), confirmation + Face ID for delete |
| Clipboard | `getClipboard` / `setClipboard(Data, type)` using `NSPasteboard` |
| Terminal | `openPTY` with `forkpty`, streamed bytes both ways; Face ID before opening |
| Shortcuts | User-defined list stored on the **Mac**, run by name, so the phone can never send arbitrary script text |
| Wake | Wake-on-LAN magic packet from another device on the LAN. Needs "Wake for network access" on; unreliable over Wi‑Fi and impossible from outside the LAN without a relay |
