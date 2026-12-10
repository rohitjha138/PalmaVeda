import CryptoKit
import LocalAuthentication
import SharedKit
import SwiftUI

@main
struct PalmaVedaApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model).preferredColorScheme(.dark)
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var unlocked = false
    @Published var mac: PairedMac?
    @Published var error: String?
    let connection = ConnectionManager()
    private var identity: Curve25519.Signing.PrivateKey?

    init() {
        do {
            identity = try Keychain.identity()
            mac = try Keychain.load("mac").flatMap { try JSONDecoder().decode(PairedMac.self, from: $0) }
        } catch {
            self.error = "Keychain error: \(error)"
        }
    }

    func unlock() async {
        unlocked = await Self.authenticate("Unlock PalmaVeda")
        if unlocked { connect() }
    }

    func lock() {
        unlocked = false
        connection.stop()
    }

    func pair(with found: DiscoveredMac) {
        guard let identity else { return }
        connection.pair(with: found, identity: identity, deviceName: UIDevice.current.name) { [weak self] in self?.save($0) }
    }

    func forget() {
        connection.stop()
        Keychain.delete("mac")
        MacPassword.delete()
        mac = nil
    }

    /// After pairing, every launch reconnects on its own: same Wi‑Fi, peer-to-peer, or Tailscale.
    private func connect() {
        guard let mac, let identity else { return }
        connection.start(mac: mac, identity: identity, deviceName: UIDevice.current.name) { [weak self] in self?.save($0) }
    }

    private func save(_ paired: PairedMac) {
        mac = paired
        try? Keychain.save(JSONEncoder().encode(paired), "mac")
    }

    /// Face ID / Touch ID with passcode fallback.
    static func authenticate(_ reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode means anyone holding the phone can open it anyway; refusing would only lock the owner out.
            return (error as? LAError)?.code == .passcodeNotSet
        }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

struct RootView: View {
    private static let unlockLabel: String = {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)  // fills biometryType
        switch context.biometryType {
        case .faceID: return "Unlock with Face ID"
        case .touchID: return "Unlock with Touch ID"
        default: return "Unlock"
        }
    }()
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if !DeviceSupport.isSupported {
                VStack(spacing: 20) {
                    PalmaVedaMark(mood: .asleep, size: 120)
                    Text("PalmaVeda needs an iPad with an M1 chip or newer.").font(.title3.bold()).multilineTextAlignment(.center)
                    Text("It works on iPhone 11 and newer, and on iPad Pro and iPad Air with M1, M2, M3, M4 or M5.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .padding()
            } else if !model.unlocked {
                VStack(spacing: 24) {
                    PalmaVedaMark(mood: .asleep, size: 140)
                    Button(Self.unlockLabel) { Task { await model.unlock() } }.buttonStyle(.borderedProminent).tint(PalmaVedaMark.coral)
                    if let error = model.error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .task { await model.unlock() }
            } else if model.mac == nil {
                PairingView(connection: model.connection) { model.pair(with: $0) }
            } else {
                ControllerDashboardView(connection: model.connection) { model.forget() }
            }
        }
        .overlay { if phase != .active { Color.black.ignoresSafeArea() } }  // keeps the Mac screen out of the app switcher
        .onChange(of: phase) { _, new in if new == .background { model.lock() } }  // Face ID again on return
    }
}
