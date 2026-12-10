// Usage: scripts/render-icon.sh  (renders BlinkingEyesLogoView to a 1024 px PNG)
import AppKit
import SharedKit
import SwiftUI

@MainActor func render() {
    let view = BlinkingEyesLogoView(mood: .awake, size: 1024).background(Color.black)  // iOS icons must be opaque
    let renderer = ImageRenderer(content: view)
    guard let image = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { fatalError("render failed") }
    try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
@main struct RenderIcon { @MainActor static func main() { render() } }
