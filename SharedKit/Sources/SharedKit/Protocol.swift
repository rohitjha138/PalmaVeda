import Foundation

public enum PalmaVedaProtocol {
    public static let version = 3
    public static let serviceType = "_palmaveda._tcp"
    public static let defaultPort: UInt16 = 52777
    static let maxHandshakeFrame = 4096
    static let maxFrame = 8 << 20  // a native-resolution keyframe, base64 in JSON
}

public enum PowerAction: String, Codable, CaseIterable, Sendable { case sleep, restart, shutdown, lock }
public enum MediaKey: String, Codable, Sendable { case volumeUp, volumeDown, mute, playPause, next, previous, brightnessUp, brightnessDown }
public enum MouseButton: String, Codable, Sendable { case left, right }
public enum AppAction: String, Codable, Sendable { case launch, quit, forceQuit, hide, activate }
/// `grab`: a one-finger drag started here. The Mac decides: over a tab, title bar, slider or icon it presses and
/// the following smoothScroll deltas drag it, like a touch screen; anywhere else they scroll.
public enum PointerPhase: String, Codable, Sendable { case move, down, drag, up, click, rightClick, grab }
/// Trackpad-style scrolling, so Mac apps scroll smoothly, bounce at the edges and glide after a flick.
public enum ScrollPhase: String, Codable, Sendable { case began, changed, ended, momentum, momentumEnded }

public struct Modifiers: OptionSet, Codable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = Modifiers(rawValue: 1)
    public static let option = Modifiers(rawValue: 2)
    public static let control = Modifiers(rawValue: 4)
    public static let shift = Modifiers(rawValue: 8)
    public static let function = Modifiers(rawValue: 16)
}

public enum Command: Codable, Equatable, Sendable {
    case status
    case power(PowerAction)
    case keepAwake(Bool)
    case media(MediaKey)
    case mouseMove(dx: Double, dy: Double)
    case click(MouseButton)
    case scroll(dx: Int32, dy: Int32)
    case type(String)
    case key(code: UInt16, modifiers: Modifiers)
    case listApps
    case app(AppAction, bundleID: String)
    /// x and y are 0...1 across the main display, so the phone needs no screen geometry.
    case pointer(PointerPhase, x: Double, y: Double)
    case smoothScroll(dx: Double, dy: Double, phase: ScrollPhase)  // Mac points
    /// Apple Pencil: like pointer, with pressure 0...1 for drawing apps.
    case pen(PointerPhase, x: Double, y: Double, pressure: Double)
    case screen(Bool)       // start / stop mirroring for this connection
    case frameAck           // phone received a frame (no reply); the host keeps only a few in flight
    /// How big things are on the Mac while mirroring: 0 = the Mac's own setting, 1 and up = bigger, -1 = more space.
    case screenSize(level: Int)
    case keyframe           // phone lost its picture (for example after the app was in the background)
    /// Wakes the screen and types the Mac's login password at the lock screen. Sent only after Face ID / Touch ID.
    case unlock(password: String)
}

public struct MacStatus: Codable, Equatable, Sendable {
    public var cpu: Double          // 0...1
    public var memory: Double       // 0...1
    public var battery: Int?        // percent; nil on desktops
    public var charging: Bool
    public var thermal: String
    public var ssid: String?        // nil without Location permission
    public var keepingAwake: Bool
    public var locked: Bool         // lock screen showing: mirroring input won't reach it
    public var remoteHost: String?  // the Mac's Tailscale address, so the phone learns it without setup

    public init(cpu: Double, memory: Double, battery: Int?, charging: Bool, thermal: String, ssid: String?,
                keepingAwake: Bool, locked: Bool, remoteHost: String?) {
        self.cpu = cpu; self.memory = memory; self.battery = battery; self.charging = charging
        self.thermal = thermal; self.ssid = ssid; self.keepingAwake = keepingAwake; self.locked = locked
        self.remoteHost = remoteHost
    }
}

public struct AppInfo: Codable, Equatable, Identifiable, Sendable {
    public var id: String           // bundle identifier
    public var name: String
    public var running: Bool
    public init(id: String, name: String, running: Bool) { self.id = id; self.name = name; self.running = running }
}

public enum Reply: Codable, Equatable, Sendable {
    case ok
    case status(MacStatus)
    case apps([AppInfo])
    case frame(VideoFrame)  // HEVC from the Mac's main display
    case error(String)
}

/// What the phone remembers about its Mac after pairing. Stored in the phone's Keychain.
public struct PairedMac: Codable, Equatable, Sendable {
    public var name: String
    public var hostIdentity: Data
    public var remoteHost: String?  // Tailscale / Headscale address, learned from the Mac
    public var port: UInt16

    public init(name: String, hostIdentity: Data, remoteHost: String? = nil, port: UInt16 = PalmaVedaProtocol.defaultPort) {
        self.name = name; self.hostIdentity = hostIdentity; self.remoteHost = remoteHost; self.port = port
    }
}
