import AppKit
import SharedKit
import SwiftUI

@main
struct PalmaVedaHostApp: App {
    @StateObject private var host = HostModel()

    var body: some Scene {
        MenuBarExtra("PalmaVeda", systemImage: host.connections > 0 ? "hand.raised.fill" : "hand.raised") {
            MenuView().environmentObject(host)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class HostModel: ObservableObject {
    @Published var connections = 0
    @Published var port: UInt16?
    @Published var error: String?
    @Published var trustedCount = 0
    @AppStorage("remoteHost") var remoteHost = ""

    private var server: HostServer?
    private let executor = MacCommandExecutor()
    private let streamer = ScreenStreamer()
    private let lidScreen = LidClosedScreen()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)  // menu bar only, also when run via `swift run`
        do {
            let identity = try Keychain.identity()
            let trusted = Set(try Keychain.load("trusted").flatMap { try JSONDecoder().decode([Data].self, from: $0) } ?? [])
            let executor = executor
            let server = HostServer(identity: identity, name: Host.current().localizedName ?? "Mac", trusted: trusted) {
                executor.run($0)
            }
            server.onTrustChange = { [weak self] keys in
                try? Keychain.save(JSONEncoder().encode(Array(keys)), "trusted")
                self?.trustedCount = keys.count
            }
            server.onPairingRequest = { device, code, decide in decide(Self.askToAllow(device, code)) }
            server.onConnectionsChange = { [weak self] in
                self?.connections = $0
                if $0 == 0 { DisplaySize.set(0) }
            }
            server.onReady = { [weak self] in self?.port = $0 }
            server.onError = { [weak self] in self?.error = $0 }
            let streamer = streamer
            streamer.onFrame = { [weak server] in server?.pushFrame($0) }
            streamer.onError = { [weak self] in self?.error = $0 }
            server.onScreenDemandChange = { streamer.setRunning($0) }
            server.onKeyframeNeeded = { streamer.sendKeyframe() }
            try server.start()
            self.server = server
            trustedCount = trusted.count
            lidScreen.enabled = Self.lidSleepDisabled
        } catch {
            self.error = "Could not start: \(error)"
        }
    }

    /// Like Bluetooth pairing: the same number shows on the phone, so you know it's your device.
    /// Modal on purpose: pairing happens once, and the phone waits up to 60 s.
    private static func askToAllow(_ device: String, _ code: String) -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Allow “\(device)” to control this Mac?"
        alert.informativeText = "Check that your device shows the same number:\n\n\(code)\n\n"
            + "It will be able to see your screen and use your keyboard and mouse. You can remove it later with Unpair all."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Don’t Allow")
        DispatchQueue.main.asyncAfter(deadline: .now() + 55) {  // the phone gives up at 60 s; don't leave a dead prompt
            if NSApp.modalWindow == alert.window { NSApp.abortModal() }
        }
        return alert.runModal() == .alertFirstButtonReturn
    }

    func unpairAll() { server?.unpairAll() }

    /// `pmset -a disablesleep` is the only switch that keeps a closed MacBook awake. Needs the admin password.
    static var lidSleepDisabled: Bool {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return output.split(separator: "\n").contains { $0.contains("SleepDisabled") && $0.hasSuffix("1") }
    }

    func setLidSleepDisabled(_ on: Bool) {
        var failure: NSDictionary?
        NSAppleScript(source: "do shell script \"/usr/bin/pmset -a disablesleep \(on ? 1 : 0)\" with administrator privileges")?
            .executeAndReturnError(&failure)
        if let failure, failure[NSAppleScript.errorNumber] as? Int != -128 {  // -128: user cancelled
            error = failure[NSAppleScript.errorMessage] as? String
        }
        lidScreen.enabled = Self.lidSleepDisabled
    }
}

struct MenuView: View {
    @EnvironmentObject private var host: HostModel
    @State private var accessibility = AXIsProcessTrusted()
    @State private var screenRecording = CGPreflightScreenCaptureAccess()
    @State private var lidAwake = HostModel.lidSleepDisabled

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                PalmaVedaMark(mood: host.connections > 0 ? .awake : .asleep, size: 44)
                VStack(alignment: .leading) {
                    Text("PalmaVeda").font(.headline)
                    Text(host.connections > 0 ? "iPhone connected" : host.port.map { "Listening on port \($0)" } ?? "Starting…")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let error = host.error { Text(error).font(.caption).foregroundStyle(.red) }

            if !accessibility {
                Button("Allow Accessibility (needed for input control)") {
                    let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                    accessibility = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
                }
            }

            if !screenRecording {
                Button("Allow Screen Recording (needed for mirroring)") {
                    screenRecording = CGRequestScreenCaptureAccess()
                }
            }

            Text("To pair, open PalmaVeda on your iPhone or iPad on the same Wi‑Fi and tap this Mac.")
                .font(.caption).foregroundStyle(.secondary)

            if let found = MacCommandExecutor.tailscaleAddress(), host.remoteHost.isEmpty {
                Text("Away from home: ready through Tailscale (\(found)).").font(.caption).foregroundStyle(.green)
            } else if host.remoteHost.isEmpty {
                Text("To use it away from home, install Tailscale on this Mac and your iPhone or iPad, signed in to the same account.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Toggle("Stay awake with lid closed", isOn: Binding(get: { lidAwake }, set: {
                host.setLidSleepDisabled($0)
                lidAwake = HostModel.lidSleepDisabled
            }))
            if lidAwake {
                Text("Keep the Mac plugged in, and turn this off before you put it in a bag. With no monitor attached, "
                     + "PalmaVeda adds a screen for your iPad while the lid is closed.")
                    .font(.caption).foregroundStyle(.orange)
            }

            Divider()
            HStack {
                Button("Unpair all (\(host.trustedCount))", role: .destructive) { host.unpairAll() }
                    .disabled(host.trustedCount == 0)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            Text("ANANTA System™").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding()
        .frame(width: 280)
        .onAppear {
            accessibility = AXIsProcessTrusted()
            screenRecording = CGPreflightScreenCaptureAccess()
        }
    }
}
