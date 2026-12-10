import SwiftUI

/// The PalmaVeda™ mark: an open palm drawn as five rays, saffron to violet, on deep navy.
/// Awake: open hand. Asleep: folded and dimmed. Scanning: the rays light up one after another.
public struct PalmaVedaMark: View {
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

    /// Brand colours: navy ground, saffron → coral → violet rays.
    public static let navy = Color(red: 0.04, green: 0.06, blue: 0.15)
    public static let indigo = Color(red: 0.11, green: 0.08, blue: 0.27)
    public static let saffron = Color(red: 1.00, green: 0.69, blue: 0.13)
    public static let coral = Color(red: 1.00, green: 0.31, blue: 0.48)
    public static let violet = Color(red: 0.55, green: 0.42, blue: 1.00)

    private let mood: Mood
    private let size: CGFloat
    @State private var lit = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(mood: Mood = .awake, size: CGFloat = 120) {
        self.mood = mood
        self.size = size
    }

    private static let rays: [(angle: Double, length: CGFloat, color: Color)] = [
        (-60, 0.17, saffron), (-30, 0.23, Color(red: 1.0, green: 0.5, blue: 0.3)), (0, 0.26, coral),
        (30, 0.23, Color(red: 0.78, green: 0.36, blue: 0.74)), (60, 0.17, violet),
    ]

    public var body: some View {
        let folded = mood == .asleep
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [Self.indigo, Self.navy],
                                     startPoint: .top, endPoint: .bottom))
            ZStack {
                ForEach(Self.rays.indices, id: \.self) { index in
                    let ray = Self.rays[index]
                    // The capsule sits a gap above the pivot, so each finger stands apart from the palm.
                    VStack(spacing: 0) {
                        Capsule()
                            .fill(ray.color)
                            .frame(width: size * 0.10, height: size * ray.length)
                        Color.clear.frame(width: size * 0.10, height: size * (0.17 + ray.length + 0.17))
                    }
                    .rotationEffect(.degrees(ray.angle * (folded ? 0.12 : 1)))
                    .opacity(mood == .scanning && !reduceMotion ? (lit == index ? 1 : 0.45) : (folded ? 0.5 : 1))
                }
                Circle()  // the palm
                    .fill(LinearGradient(colors: [Self.coral, Self.violet], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: size * 0.26, height: size * 0.26)
                    .opacity(folded ? 0.5 : 1)
            }
            .offset(y: size * 0.12)
        }
        .frame(width: size, height: size)
        .animation(.spring(duration: 0.5), value: mood)
        .animation(.easeInOut(duration: 0.25), value: lit)
        .accessibilityElement()
        .accessibilityLabel("PalmaVeda, \(mood.label)")
        .task(id: mood) { await animate() }
    }

    private func animate() async {
        lit = -1
        guard !reduceMotion, mood == .scanning else { return }
        do {  // `try` ends the loop as soon as the view disappears or the mood changes
            while true {
                for index in Self.rays.indices {
                    lit = index
                    try await Task.sleep(for: .seconds(0.18))
                }
            }
        } catch {}
    }
}
