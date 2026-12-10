import SwiftUI

/// The PalmaVeda mascot: two eyes in a dark squircle with an amber rim.
public struct BlinkingEyesLogoView: View {
    public enum Mood: Sendable {
        case awake, asleep, scanning

        var label: String {
            switch self {
            case .awake: "connected"
            case .asleep: "not connected"
            case .scanning: "connecting"
            }
        }
    }

    private let mood: Mood
    private let size: CGFloat
    @State private var blinking = false
    @State private var lookRight = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(mood: Mood = .awake, size: CGFloat = 120) {
        self.mood = mood
        self.size = size
    }

    public var body: some View {
        let amber = Color(red: 1.0, green: 0.68, blue: 0.26)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.06)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(amber.opacity(0.55), lineWidth: size * 0.025)
            HStack(spacing: size * 0.18) {
                ForEach(0..<2, id: \.self) { _ in
                    Capsule()
                        .fill(amber)
                        .frame(width: size * 0.15, height: closed ? size * 0.04 : size * 0.30)
                }
            }
            .offset(x: mood == .scanning && !reduceMotion ? (lookRight ? 1 : -1) * size * 0.1 : 0)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("PalmaVeda, \(mood.label)")
        .task(id: mood) { await animate() }
    }

    private var closed: Bool { mood == .asleep || blinking }

    private func animate() async {
        blinking = false
        guard !reduceMotion, mood != .asleep else { return }
        // `try` ends the loop as soon as the view disappears or the mood changes.
        do {
            while true {
                if mood == .scanning {
                    withAnimation(.easeInOut(duration: 0.6)) { lookRight.toggle() }
                    try await Task.sleep(for: .seconds(0.7))
                } else {
                    try await Task.sleep(for: .seconds(.random(in: 2.5...5)))
                    withAnimation(.easeIn(duration: 0.08)) { blinking = true }
                    try await Task.sleep(for: .seconds(0.12))
                    withAnimation(.easeOut(duration: 0.12)) { blinking = false }
                }
            }
        } catch {}
    }
}
