import Combine
import SharedKit
import SwiftUI

struct ControllerDashboardView: View {
    @ObservedObject var connection: ConnectionManager
    let onForget: () -> Void
    @State private var text = ""
    @State private var appFilter = ""
    @State private var confirm: PowerAction?
    @State private var mirroring = false

    private let poll = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    if isConnected {
                        if connection.status?.locked == true { UnlockMacButton(connection: connection).controlSize(.large) }
                        Button { mirroring = true } label: {
                            Label("Mirror & control screen", systemImage: "display").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).tint(PalmaVedaMark.coral).controlSize(.large)
                        telemetry
                        power
                        media
                        trackpad
                        keyboard
                        apps
                    }
                    Text("PalmaVeda™ · ANANTA System™").font(.caption2).foregroundStyle(.tertiary)
                }
                .padding()
            }
            .background(LinearGradient(colors: [PalmaVedaMark.indigo, PalmaVedaMark.navy, .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .navigationTitle("PalmaVeda")
            .toolbar {
                Menu {
                    Button("Forget this Mac", role: .destructive, action: onForget)
                } label: { Image(systemName: "ellipsis.circle") }
            }
            .confirmationDialog("Are you sure?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                                presenting: confirm) { action in
                Button(action.rawValue.capitalized, role: .destructive) { sensitive(.power(action), "\(action.rawValue.capitalized) the Mac") }
            }
        }
        .fullScreenCover(isPresented: $mirroring) { ScreenMirrorView(connection: connection) }
        .onReceive(poll) { _ in if isConnected { connection.send(.status) } }
    }

    private var isConnected: Bool { if case .connected = connection.state { true } else { false } }

    // MARK: Sections

    private var header: some View {
        let (mood, label): (PalmaVedaMark.Mood, String) = switch connection.state {
        case .connected(let route): (.awake, route == .local ? "Connected · Local" : "Connected · Remote")
        case .connecting(let route): (.scanning, route == .local ? "Connecting on this network…" : "Connecting remotely…")
        case .discovering: (.scanning, "Looking for your Mac…")
        case .waiting: (.asleep, "Mac asleep or out of reach. Retrying… For use with the lid closed, keep the Mac plugged in and turn on Stay awake with lid closed in its PalmaVeda menu.")
        case .idle: (.asleep, "Not connected")
        }
        return card {
            HStack(spacing: 16) {
                PalmaVedaMark(mood: mood, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(label).font(.headline)
                    if let error = connection.lastError { Text(error).font(.caption).foregroundStyle(.orange) }
                }
                Spacer()
            }
        }
    }

    private var telemetry: some View {
        card {
            if let s = connection.status {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow { Text("CPU"); ProgressView(value: s.cpu); Text(s.cpu.formatted(.percent.precision(.fractionLength(0)))) }
                    GridRow { Text("Memory"); ProgressView(value: s.memory); Text(s.memory.formatted(.percent.precision(.fractionLength(0)))) }
                    if let battery = s.battery {
                        GridRow {
                            Text("Battery"); ProgressView(value: Double(battery), total: 100)
                            Text("\(battery)%\(s.charging ? " ⚡︎" : "")")
                        }
                    }
                }
                .tint(PalmaVedaMark.coral)
                HStack {
                    Label(s.thermal.capitalized, systemImage: "thermometer.medium")
                    Spacer()
                    if let ssid = s.ssid { Label(ssid, systemImage: "wifi") }
                }
                .font(.caption).foregroundStyle(.secondary)
                Toggle("Keep Mac awake", isOn: Binding(get: { s.keepingAwake }, set: { send(.keepAwake($0)) }))
            } else {
                ProgressView()
            }
        }
    }

    private var power: some View {
        card {
            HStack {
                ForEach(PowerAction.allCases, id: \.self) { action in
                    Button { action == .sleep || action == .lock ? send(.power(action)) : (confirm = action) } label: {
                        Label(action.rawValue.capitalized, systemImage: icon(action)).labelStyle(.verticalCompact)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var media: some View {
        card {
            HStack {
                ForEach([(MediaKey.previous, "backward.fill"), (.playPause, "playpause.fill"), (.next, "forward.fill"),
                         (.volumeDown, "speaker.wave.1.fill"), (.volumeUp, "speaker.wave.3.fill"), (.mute, "speaker.slash.fill")],
                        id: \.0) { key, symbol in
                    Button { send(.media(key)) } label: { Image(systemName: symbol) }.frame(maxWidth: .infinity)
                }
            }
            .font(.title3)
        }
    }

    @State private var lastDrag: CGSize = .zero
    @State private var longPressed = false
    private var trackpad: some View {
        card {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white.opacity(0.05))
                .frame(height: 220)
                .overlay(Text("Drag to move · tap to click · hold for right-click").font(.caption).foregroundStyle(.secondary))
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let dx = value.translation.width - lastDrag.width, dy = value.translation.height - lastDrag.height
                        lastDrag = value.translation
                        connection.send(.mouseMove(dx: dx * 1.8, dy: dy * 1.8))
                    }
                    .onEnded { value in
                        lastDrag = .zero
                        if longPressed { longPressed = false } else if hypot(value.translation.width, value.translation.height) < 4 { send(.click(.left)) }
                    })
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in longPressed = true; send(.click(.right)) })
                .accessibilityLabel("Trackpad")
                .accessibilityAction(named: "Click") { send(.click(.left)) }
                .accessibilityAction(named: "Right-click") { send(.click(.right)) }
        }
    }

    private var keyboard: some View {
        card {
            HStack {
                TextField("Type on the Mac", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .onSubmit { send(.type(text)); text = "" }
                Button { send(.key(code: 36, modifiers: [])) } label: { Image(systemName: "return") }
                    .accessibilityLabel("Return")
            }
            HStack {
                // macOS virtual key codes: 48 tab, 53 escape, 49 space, 0x04 h
                shortcut("⌘Tab", 48, .command)
                shortcut("Esc", 53, [])
                shortcut("Spotlight", 49, .command)
                shortcut("⌘H", 4, .command)
            }
        }
    }

    private var apps: some View {
        card {
            HStack {
                Text("Apps").font(.headline)
                Spacer()
                Button("Refresh") { send(.listApps) }
            }
            TextField("Filter", text: $appFilter).textFieldStyle(.roundedBorder)
            let shown = connection.apps.filter { appFilter.isEmpty || $0.name.localizedCaseInsensitiveContains(appFilter) }.prefix(40)
            ForEach(shown) { app in
                HStack {
                    Circle().fill(app.running ? .green : .gray).frame(width: 8, height: 8)
                    Text(app.name)
                    Spacer()
                    Menu {
                        if app.running {
                            Button("Bring to front") { send(.app(.activate, bundleID: app.id)) }
                            Button("Hide") { send(.app(.hide, bundleID: app.id)) }
                            Button("Quit") { send(.app(.quit, bundleID: app.id)) }
                            Button("Force quit", role: .destructive) { sensitive(.app(.forceQuit, bundleID: app.id), "Force quit \(app.name)") }
                        } else {
                            Button("Launch") { send(.app(.launch, bundleID: app.id)) }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Actions for \(app.name)")
                }
            }
        }
        .onAppear { send(.listApps) }
    }

    // MARK: Helpers

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func shortcut(_ title: String, _ code: UInt16, _ modifiers: Modifiers) -> some View {
        Button(title) { send(.key(code: code, modifiers: modifiers)) }.buttonStyle(.bordered).frame(maxWidth: .infinity)
    }

    private func send(_ command: Command) {
        haptic()
        connection.send(command)
    }

    private func sensitive(_ command: Command, _ reason: String) {
        Task { if await AppModel.authenticate(reason) { send(command) } }
    }

    private func haptic() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    private func icon(_ action: PowerAction) -> String {
        switch action {
        case .sleep: "moon.fill"
        case .restart: "arrow.clockwise"
        case .shutdown: "power"
        case .lock: "lock.fill"
        }
    }
}

private extension LabelStyle where Self == VerticalCompactLabelStyle { static var verticalCompact: Self { .init() } }

struct VerticalCompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 4) { configuration.icon.font(.title3); configuration.title.font(.caption2) }
    }
}
