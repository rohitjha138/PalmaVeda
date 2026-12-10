// Usage: scripts/render-icon.sh  (renders PalmaVedaMark to a 1024 px PNG)
import AppKit
import SharedKit
import SwiftUI

@MainActor func render() {
    // Full bleed and opaque: iOS rounds the corners itself.
    let view = PalmaVedaMark(mood: .awake, size: 1024)
        .background(LinearGradient(colors: [PalmaVedaMark.indigo, PalmaVedaMark.navy], startPoint: .top, endPoint: .bottom))
    let renderer = ImageRenderer(content: view)
    guard let image = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { fatalError("render failed") }
    try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
@main struct RenderIcon { @MainActor static func main() { render() } }
