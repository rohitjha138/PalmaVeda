import CoreGraphics

/// Makes everything on the Mac bigger or smaller while an iPad mirrors it (the Mac's own "Larger Text … More Space"
/// display setting), so windows, tabs and buttons are big enough to touch. `.forAppOnly`: if PalmaVeda quits,
/// macOS puts the Mac's own setting back by itself.
enum DisplaySize {
    private static var original: CGDisplayMode?

    /// 0 = the Mac's own setting, 1 = one step bigger, 2 = two steps, -1 = more space.
    static func set(_ level: Int) {
        let display = CGMainDisplayID()
        guard let current = CGDisplayCopyDisplayMode(display) else { return }
        let base = original ?? current
        guard level != 0 else {
            if original != nil, current.width != base.width { apply(base, display) }
            original = nil
            return
        }
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        let aspect = Double(base.width) / Double(base.height)
        let modes = (CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []).filter {
            $0.isUsableForDesktopGUI() && $0.pixelWidth > $0.width && abs(Double($0.width) / Double($0.height) - aspect) < 0.05
        }
        let widths = Array(Set(modes.map(\.width) + [base.width])).sorted(by: >)  // more space first
        guard let start = widths.firstIndex(of: base.width) else { return }
        let width = widths[min(max(start + level, 0), widths.count - 1)]  // bigger things = fewer points across
        guard width != current.width,
              let mode = modes.filter({ $0.width == width }).max(by: { $0.pixelWidth < $1.pixelWidth }) else { return }
        if original == nil { original = current }
        apply(mode, display)
    }

    private static func apply(_ mode: CGDisplayMode, _ display: CGDirectDisplayID) {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return }
        CGConfigureDisplayWithDisplayMode(config, display, mode, nil)
        CGCompleteDisplayConfiguration(config, .forAppOnly)
    }
}
