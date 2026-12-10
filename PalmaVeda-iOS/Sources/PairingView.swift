import SharedKit
import SwiftUI

/// First run: pick your Mac from the list, then click Allow on the Mac. No codes to type.
struct PairingView: View {
    @ObservedObject var connection: ConnectionManager
    let onPick: (DiscoveredMac) -> Void
    @StateObject private var browser = MacBrowser()

    var body: some View {
        VStack(spacing: 20) {
            PalmaVedaMark(mood: .scanning, size: 90)
            if let code = connection.pairingCode {
                Text("Click Allow on your Mac").font(.title2.bold())
                Text("Check that your Mac shows the same number:").foregroundStyle(.secondary)
                Text(code).font(.system(size: 44, weight: .semibold, design: .monospaced))
                    .accessibilityLabel("Number \(code)")
                ProgressView()
            } else {
                Text("Choose your Mac").font(.title2.bold())
                Text("Open PalmaVeda on your Mac. It must be on the same Wi‑Fi the first time.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                if let error = connection.lastError { Text(error).foregroundStyle(.orange) }
                if browser.macs.isEmpty {
                    ProgressView("Looking for Macs…")
                } else {
                    ForEach(browser.macs) { mac in
                        Button { onPick(mac) } label: {
                            Label(mac.name, systemImage: "laptopcomputer").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).tint(PalmaVedaMark.coral).controlSize(.large)
                        .disabled(connection.state != .idle)
                    }
                }
            }
            Text("ANANTA System™").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding()
        .frame(maxWidth: 500)
        .onAppear { browser.start() }
        .onDisappear { browser.stop() }
    }
}
