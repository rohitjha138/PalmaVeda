// Renders the vertical (1080x1920, 30 fps) PalmaVeda explainer video for Instagram / TikTok / Shorts.
// Run: ./scripts/render-promo.sh  →  docs/media/palmaveda-promo.mp4
import AVFoundation
import SharedKit
import SwiftUI

let W: CGFloat = 1080, H: CGFloat = 1920, fps = 30.0, length = 24.0

func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double {
    let x = min(max((t - a) / (b - a), 0), 1)
    return x * x * (3 - 2 * x)  // smoothstep
}

/// A drawn Mac desktop: a browser window with tabs and a page that can scroll.
struct MacDesktop: View {
    var scroll: CGFloat = 0
    var tabX: CGFloat? = nil  // the dragged tab's x, if a tab is being moved
    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.25, green: 0.2, blue: 0.55), Color(red: 0.9, green: 0.45, blue: 0.5)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    Color(white: 0.16)
                    HStack(spacing: 8) {
                        ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12, height: 12) }
                    }.padding(.leading, 14)
                    ForEach(0..<3) { index in
                        let x = index == 0 && tabX != nil ? tabX! : CGFloat(90 + index * 150)
                        RoundedRectangle(cornerRadius: 8).fill(index == 0 ? PalmaVedaMark.coral.opacity(0.9) : Color(white: 0.3))
                            .frame(width: 140, height: 30)
                            .overlay(Text(["Notes", "Lab report", "Music"][index]).font(.system(size: 15, weight: .medium)).foregroundStyle(.white))
                            .offset(x: x, y: tabX != nil && index == 0 ? -3 : 0)
                            .shadow(radius: tabX != nil && index == 0 ? 8 : 0)
                            .zIndex(index == 0 ? 1 : 0)  // the dragged tab rides on top
                    }
                }
                .frame(height: 44)
                ZStack(alignment: .top) {
                    Color(white: 0.96)
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(0..<14) { row in
                            RoundedRectangle(cornerRadius: 5)
                                .fill(row % 5 == 0 ? PalmaVedaMark.violet.opacity(0.7) : Color(white: 0.8))
                                .frame(width: row % 5 == 0 ? 300 : CGFloat(520 - (row * 37) % 180), height: row % 5 == 0 ? 22 : 12)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(y: -scroll)
                }
                .clipped()
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 40).padding(.top, 50).padding(.bottom, 70)
            HStack(spacing: 10) {  // the Dock
                ForEach(0..<6) { index in
                    RoundedRectangle(cornerRadius: 9)
                        .fill([PalmaVedaMark.saffron, PalmaVedaMark.coral, PalmaVedaMark.violet, .blue, .green, .gray][index])
                        .frame(width: 36, height: 36)
                }
            }
            .padding(8).background(.white.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 10)
        }
    }
}

/// An iPad in landscape showing the Mac.
struct IPad<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(width: 880, height: 612)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .padding(26)
            .background(RoundedRectangle(cornerRadius: 46).fill(Color(white: 0.08)))
            .overlay(RoundedRectangle(cornerRadius: 46).stroke(Color(white: 0.35), lineWidth: 3))
            .shadow(color: PalmaVedaMark.violet.opacity(0.5), radius: 60)
    }
}

struct Finger: View {
    var body: some View {
        Circle().fill(.white.opacity(0.85)).frame(width: 64, height: 64)
            .overlay(Circle().stroke(.white, lineWidth: 4).scaleEffect(1.35).opacity(0.5))
            .shadow(radius: 10)
    }
}

/// A white Apple Pencil, its point at the bottom centre, leaning like it does in a hand.
struct ApplePencil: View {
    struct Cone: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14).fill(Color(white: 0.97))
                .frame(width: 30, height: 220)
            ZStack(alignment: .bottom) {
                Cone().fill(Color(white: 0.88))
                Cone().fill(Color(white: 0.25)).frame(width: 9, height: 11)
            }
            .frame(width: 30, height: 36)
        }
        .rotationEffect(.degrees(28), anchor: .bottom)
        .shadow(color: .black.opacity(0.35), radius: 10, x: 8, y: 8)
    }
}

struct Caption: View {
    let title: String, detail: String
    var body: some View {
        VStack(spacing: 18) {
            Text(title).font(.system(size: 76, weight: .heavy, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [PalmaVedaMark.saffron, PalmaVedaMark.coral, PalmaVedaMark.violet],
                                                startPoint: .leading, endPoint: .trailing))
            Text(detail).font(.system(size: 40, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.85))
        }
        .multilineTextAlignment(.center).padding(.horizontal, 70)
    }
}

/// One scene that fades and rises in, then fades out.
struct Scene<Content: View>: View {
    let t: Double, start: Double, end: Double
    @ViewBuilder var content: Content
    var body: some View {
        let shown = ramp(t, start, start + 0.5) * (1 - ramp(t, end - 0.4, end))
        content.opacity(shown).offset(y: (1 - ramp(t, start, start + 0.6)) * 60)
    }
}

struct Frame: View {
    let t: Double
    var body: some View {
        ZStack {
            LinearGradient(colors: [PalmaVedaMark.indigo, PalmaVedaMark.navy, .black], startPoint: .top, endPoint: .bottom)

            Scene(t: t, start: 0, end: 3.4) {  // logo
                VStack(spacing: 60) {
                    PalmaVedaMark(mood: t < 1.2 ? .asleep : .awake, size: 360)
                        .scaleEffect(0.8 + 0.2 * ramp(t, 0.2, 1.4))
                    Caption(title: "PalmaVeda™", detail: "Your Mac, in your hand.")
                }
            }

            Scene(t: t, start: 3.4, end: 7.4) {  // scroll
                VStack(spacing: 110) {
                    Caption(title: "Touch it like an iPad", detail: "Swipe to scroll. Tap to click.")
                    ZStack {
                        IPad { MacDesktop(scroll: 260 * ramp(t, 4.4, 6.4)) }
                        Finger().offset(x: 60, y: 160 - 260 * ramp(t, 4.4, 6.4)).opacity(ramp(t, 4.0, 4.4) * (1 - ramp(t, 6.4, 6.8)))
                    }
                }
            }

            Scene(t: t, start: 7.4, end: 11.4) {  // drag a tab
                let drag = ramp(t, 8.4, 10.2)
                VStack(spacing: 110) {
                    Caption(title: "Grab anything", detail: "Drag tabs, windows and sliders with one finger.")
                    ZStack {
                        IPad { MacDesktop(tabX: 90 + 330 * drag) }
                        Finger().offset(x: -240 + 330 * drag, y: -306 + 50 + 22)
                            .opacity(ramp(t, 8.0, 8.4) * (1 - ramp(t, 10.4, 10.8)))
                    }
                }
            }

            Scene(t: t, start: 11.4, end: 15.4) {  // Pencil
                let drawn = ramp(t, 12.2, 14.6)
                let stroke = Path { path in
                    path.move(to: CGPoint(x: 140, y: 380))
                    path.addCurve(to: CGPoint(x: 440, y: 250), control1: CGPoint(x: 230, y: 120), control2: CGPoint(x: 330, y: 470))
                    path.addCurve(to: CGPoint(x: 740, y: 260), control1: CGPoint(x: 540, y: 40), control2: CGPoint(x: 640, y: 460))
                }
                let tip = stroke.trimmedPath(from: 0, to: max(drawn, 0.001)).currentPoint ?? .zero
                VStack(spacing: 110) {
                    Caption(title: "Write with Apple Pencil", detail: "Draw mode: pressure, palm rejection, smooth lines.")
                    ZStack {
                        IPad {
                            ZStack {
                                Color.white
                                stroke.trim(from: 0, to: drawn)
                                    .stroke(LinearGradient(colors: [PalmaVedaMark.saffron, PalmaVedaMark.coral, PalmaVedaMark.violet],
                                                           startPoint: .leading, endPoint: .trailing),
                                            style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
                            }
                        }
                        // The tip of the pencil.tip symbol is its bottom centre: put it on the end of the line.
                        ApplePencil().offset(x: tip.x - 440, y: tip.y - 306 - 128)
                            .opacity(ramp(t, 11.8, 12.2))
                    }
                }
            }

            Scene(t: t, start: 15.4, end: 19.4) {  // lid closed + Face ID
                let unlocked = t > 17.6
                VStack(spacing: 90) {
                    Caption(title: "Locked? Lid closed?", detail: "Unlock with Face ID. Keep it plugged in and it keeps working.")
                    HStack(spacing: 70) {
                        Image(systemName: "laptopcomputer").font(.system(size: 220)).foregroundStyle(.white.opacity(0.8))
                            .overlay(Image(systemName: unlocked ? "lock.open.fill" : "lock.fill").font(.system(size: 70))
                                .foregroundStyle(unlocked ? PalmaVedaMark.saffron : .white).offset(y: -20))
                        Image(systemName: "faceid").font(.system(size: 200))
                            .foregroundStyle(unlocked ? .green : .white)
                            .scaleEffect(1 + 0.08 * sin(t * 8) * (unlocked ? 0 : 1))
                    }
                }
            }

            Scene(t: t, start: 19.4, end: 24.1) {  // end card
                VStack(spacing: 56) {
                    PalmaVedaMark(mood: .awake, size: 300)
                    Caption(title: "Free to use", detail: "Private. End-to-end encrypted. Home Wi-Fi or anywhere.")
                    Text("github.com/rohitjha138/PalmaVeda").font(.system(size: 40, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                    Text("PalmaVeda™ · ANANTA System™").font(.system(size: 30)).foregroundStyle(.white.opacity(0.5))
                }
            }
        }
        .frame(width: W, height: H)
        .environment(\.colorScheme, .dark)
    }
}

@main
struct Render {
    @MainActor static func main() async throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: W,
            kCVPixelBufferHeightKey as String: H,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for index in 0..<Int(length * fps) {
            let renderer = ImageRenderer(content: Frame(t: Double(index) / fps))
            renderer.scale = 1
            guard let image = renderer.cgImage, let pool = adaptor.pixelBufferPool else { continue }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(W), height: Int(H), bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: W, height: H))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        print("Wrote \(url.path)", writer.status == .completed ? "" : "FAILED: \(String(describing: writer.error))")
    }
}
