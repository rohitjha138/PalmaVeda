import AVFoundation
import SharedKit
import SwiftUI
import UIKit

/// Full-screen live view of the Mac, used like an iPad app.
/// Finger: tap = click, drag = scroll (with glide), press-and-hold then drag = select / move things,
/// two-finger tap = right-click, pinch = zoom the picture, three-finger swipe = switch desktops / Mission Control.
/// Apple Pencil: works like a finger. With Draw on, it writes and draws exactly where it touches, with pressure,
/// and your palm is ignored while it's down.
struct ScreenMirrorView: View {
    @ObservedObject var connection: ConnectionManager
    @Environment(\.dismiss) private var dismiss
    @State private var rightClickNext = false
    @State private var drawMode = false
    @State private var text = ""
    /// How big the Mac's windows and text are while mirroring; remembered for next time.
    @AppStorage("macScreenSize") private var screenSize = 1
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                // The surface always exists, so the first keyframe has somewhere to go.
                let rect = connection.screenSize.map { fitted($0, in: geo.size) } ?? CGRect(origin: .zero, size: geo.size)
                MacScreen(connection: connection, rightClickNext: $rightClickNext, drawMode: drawMode)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .accessibilityLabel("Mac screen")
                    .accessibilityHint("Tap to click. Drag to scroll. Touch and hold, then drag, to select or move things.")
                    .overlay {
                        if connection.screenSize == nil {
                            VStack(spacing: 12) {
                                PalmaVedaMark(mood: .scanning, size: 64)
                                Text(connection.lastError ?? "Waiting for the Mac screen…").foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.black)
                            .allowsHitTesting(false)
                        } else if connection.status?.locked == true {
                            VStack(spacing: 10) {
                                Label("Your Mac is locked.", systemImage: "lock.fill")
                                UnlockMacButton(connection: connection)
                            }
                            .padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
            }
            controls
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear {
            connection.mirroring = true
            connection.send(.screenSize(level: screenSize))
        }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in connection.send(.status) }
        .onDisappear {
            connection.mirroring = false
            connection.onVideo = nil
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Close")

            Button { setSize(screenSize - 1) } label: { Image(systemName: "minus.magnifyingglass") }
                .accessibilityLabel("Smaller Mac screen, more space")
            Button { setSize(screenSize + 1) } label: { Image(systemName: "plus.magnifyingglass") }
                .accessibilityLabel("Bigger Mac screen, easier to touch")
            Toggle(isOn: $rightClickNext) { Image(systemName: "cursorarrow.click.2") }
                .toggleStyle(.button)
                .accessibilityLabel("Right-click next tap")
            Toggle(isOn: $drawMode) { Label("Draw", systemImage: "pencil.tip") }
                .toggleStyle(.button)
                .accessibilityLabel("Apple Pencil draws and selects")
            TextField("Type", text: $text)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .focused($typing)
                .onSubmit {
                    connection.send(.type(text))
                    text = ""
                    typing = true  // keep the keyboard up
                }
            Button { connection.send(.key(code: 36, modifiers: [])) } label: { Image(systemName: "return") }
                .accessibilityLabel("Return")
            Button { connection.send(.key(code: 53, modifiers: [])) } label: { Text("esc") }
        }
        .font(.title2)
        .buttonStyle(.bordered)
        .controlSize(.large)  // at least 44 pt to touch, growing with the button size
        .padding(10)
        .background(.ultraThinMaterial)
    }

    private func setSize(_ level: Int) {
        screenSize = min(max(level, -2), 4)
        connection.send(.screenSize(level: screenSize))
    }

    /// The largest rect with the screen's aspect ratio that fits, centred.
    private func fitted(_ image: CGSize, in box: CGSize) -> CGRect {
        let scale = min(box.width / image.width, box.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: (box.width - size.width) / 2, y: (box.height - size.height) / 2, width: size.width, height: size.height)
    }
}

private struct MacScreen: UIViewRepresentable {
    let connection: ConnectionManager
    @Binding var rightClickNext: Bool
    let drawMode: Bool

    func makeUIView(context: Context) -> MacScreenSurface {
        let surface = MacScreenSurface()
        surface.send = { [weak connection] in connection?.send($0) }
        connection.onVideo = { [weak surface] in surface?.show($0) }
        return surface
    }

    func updateUIView(_ surface: MacScreenSurface, context: Context) {
        surface.macWidth = (connection.screenSize?.width ?? 2880) / 2  // Mac points; its screens are 2x
        surface.rightClickNext = rightClickNext
        surface.drawMode = drawMode
        surface.onRightClickUsed = { rightClickNext = false }
        surface.onPencilTap = { rightClickNext.toggle() }
    }
}

/// Shows the Mac's HEVC stream with the hardware decoder and turns touches into Mac input.
final class MacScreenSurface: UIView, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    private var display: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }

    var send: (Command) -> Void = { _ in }
    var macWidth: CGFloat = 1440
    var rightClickNext = false
    var onRightClickUsed: () -> Void = {}
    var onPencilTap: () -> Void = {}
    /// Off: the Pencil taps, scrolls and holds like a finger. On: it presses and drags like a mouse, for drawing and selecting.
    var drawMode = false {
        didSet {
            guard drawMode != oldValue else { return }
            pencilDown = false
            for recognizer in fingerRecognizers { recognizer.allowedTouchTypes = touchTypes }
        }
    }
    private var fingerRecognizers: [UIGestureRecognizer] = []
    private var touchTypes: [NSNumber] {
        (drawMode ? [UITouch.TouchType.direct, .indirectPointer] : [.direct, .indirectPointer, .pencil]).map { NSNumber(value: $0.rawValue) }
    }
    private var waitingForKeyframe = true
    private var pencilDown = false          // palm rejection: fingers are ignored while the Pencil writes
    private var pencilStrokeUsed = false    // the stroke was spent on a right-click
    private var lastScroll = CGPoint.zero
    private var glide: CADisplayLink?
    private var glideVelocity = CGPoint.zero
    private var zoom: CGFloat = 1
    private var offset = CGPoint.zero

    /// Mac points per point on this view, so content moves exactly with the finger.
    private var macScale: CGFloat { bounds.width > 0 ? macWidth / bounds.width : 1 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        display.videoGravity = .resize  // SwiftUI already sizes this view to the screen's aspect ratio
        backgroundColor = .black
        isMultipleTouchEnabled = true

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(twoFingerTapped))
        twoFingerTap.numberOfTouchesRequired = 2
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
        scroll.maximumNumberOfTouches = 2
        scroll.allowedScrollTypesMask = .all  // trackpad / mouse wheel too
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        hold.minimumPressDuration = 0.5  // long enough that a slow start to a scroll doesn't select text
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        var recognizers: [UIGestureRecognizer] = [tap, twoFingerTap, scroll, hold, pinch]
        for (direction, key) in [(UISwipeGestureRecognizer.Direction.left, UInt16(124)), (.right, 123), (.up, 126), (.down, 125)] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            swipe.numberOfTouchesRequired = 3
            swipe.name = String(key)
            recognizers.append(swipe)
        }
        fingerRecognizers = recognizers
        for recognizer in recognizers {
            recognizer.allowedTouchTypes = touchTypes
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))  // Pencil hover, trackpad
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)
        NotificationCenter.default.addObserver(self, selector: #selector(restartVideo),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Video

    func show(_ sample: CMSampleBuffer) {
        let renderer = display.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { restartVideo() }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let isKeyframe = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
        if waitingForKeyframe {
            guard isKeyframe else { return }
            waitingForKeyframe = false
        }
        renderer.enqueue(sample)
    }

    /// The decoder lost its state (app was in the background, or a decode error): start again from a keyframe.
    @objc private func restartVideo() {
        display.sampleBufferRenderer.flush()
        waitingForKeyframe = true
        send(.keyframe)
    }

    // MARK: Fingers

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        stopGlide()
        return !pencilDown
    }

    func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
        (a is UIPinchGestureRecognizer && b is UIPanGestureRecognizer) || (b is UIPinchGestureRecognizer && a is UIPanGestureRecognizer)
    }

    private func point(_ location: CGPoint) -> (x: Double, y: Double) {
        guard bounds.width > 0, bounds.height > 0 else { return (0, 0) }
        return (Double(min(max(location.x / bounds.width, 0), 1)), Double(min(max(location.y / bounds.height, 0), 1)))
    }

    private func pointer(_ phase: PointerPhase, _ location: CGPoint) {
        let (x, y) = point(location)
        send(.pointer(phase, x: x, y: y))
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        pointer(rightClickNext ? .rightClick : .click, recognizer.location(in: self))
        if rightClickNext { onRightClickUsed() }
    }

    @objc private func twoFingerTapped(_ recognizer: UITapGestureRecognizer) {
        pointer(.rightClick, recognizer.location(in: self))
    }

    /// One finger drags tabs, windows and sliders, and scrolls everything else; two fingers always scroll.
    /// Zoomed in, two fingers move the picture.
    @objc private func scrolled(_ recognizer: UIPanGestureRecognizer) {
        if zoom > 1.01 && recognizer.numberOfTouches >= 2 {
            let moved = recognizer.translation(in: superview)
            recognizer.setTranslation(.zero, in: superview)
            offset.x += moved.x
            offset.y += moved.y
            return applyZoom()
        }
        let moved = recognizer.translation(in: self)
        let dx = (moved.x - lastScroll.x) * macScale, dy = (moved.y - lastScroll.y) * macScale
        lastScroll = moved
        switch recognizer.state {
        case .began:
            // Where the finger first touched: one finger grabs a tab, window or slider there, else scrolls it.
            let start = CGPoint(x: recognizer.location(in: self).x - moved.x, y: recognizer.location(in: self).y - moved.y)
            pointer(recognizer.numberOfTouches == 1 ? .grab : .move, start)
            send(.smoothScroll(dx: dx, dy: dy, phase: .began))
        case .changed:
            send(.smoothScroll(dx: dx, dy: dy, phase: .changed))
        case .ended, .cancelled, .failed:
            send(.smoothScroll(dx: 0, dy: 0, phase: .ended))
            lastScroll = .zero
            let velocity = recognizer.velocity(in: self)
            if recognizer.state == .ended, hypot(velocity.x, velocity.y) > 150 {
                startGlide(CGPoint(x: velocity.x * macScale, y: velocity.y * macScale))
            }
        default: break
        }
    }

    /// After a flick the page keeps moving and slows down, like on the iPad.
    private func startGlide(_ velocity: CGPoint) {
        glideVelocity = velocity
        let link = CADisplayLink(target: self, selector: #selector(glideStep))
        link.add(to: .main, forMode: .common)
        glide = link
    }

    @objc private func glideStep(_ link: CADisplayLink) {
        let dt = link.targetTimestamp - link.timestamp
        let decay = pow(0.95, dt * 60)
        glideVelocity = CGPoint(x: glideVelocity.x * decay, y: glideVelocity.y * decay)
        guard hypot(glideVelocity.x, glideVelocity.y) > 20 else { return stopGlide() }
        send(.smoothScroll(dx: glideVelocity.x * dt, dy: glideVelocity.y * dt, phase: .momentum))
    }

    private func stopGlide() {
        guard let glide else { return }
        glide.invalidate()
        self.glide = nil
        send(.smoothScroll(dx: 0, dy: 0, phase: .momentumEnded))
    }

    /// Touch and hold, then drag: selects text, moves windows and files, like dragging on the iPad.
    @objc private func held(_ recognizer: UILongPressGestureRecognizer) {
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            pointer(.down, location)
        case .changed: pointer(.drag, location)
        case .ended, .cancelled, .failed: pointer(.up, location)
        default: break
        }
    }

    /// Zooms the picture on the iPad (the Mac is untouched), for small buttons and text.
    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        zoom = min(max(zoom * recognizer.scale, 1), 5)
        recognizer.scale = 1
        if zoom < 1.01 { offset = .zero }
        applyZoom()
    }

    private func applyZoom() {
        let limitX = bounds.width * (zoom - 1) / 2, limitY = bounds.height * (zoom - 1) / 2
        offset = CGPoint(x: min(max(offset.x, -limitX), limitX), y: min(max(offset.y, -limitY), limitY))
        transform = CGAffineTransform(translationX: offset.x, y: offset.y).scaledBy(x: zoom, y: zoom)
    }

    /// Three fingers, like a Mac trackpad: left / right switch desktops, up = Mission Control, down = App Exposé.
    @objc private func swiped(_ recognizer: UISwipeGestureRecognizer) {
        guard let key = UInt16(recognizer.name ?? "") else { return }
        send(.key(code: key, modifiers: .control))
    }

    @objc private func hovered(_ recognizer: UIHoverGestureRecognizer) {
        if recognizer.state == .began || recognizer.state == .changed { pointer(.move, recognizer.location(in: self)) }
    }

    // MARK: Apple Pencil

    private func pen(_ phase: PointerPhase, _ touch: UITouch) {
        let (x, y) = point(touch.location(in: self))
        let pressure = touch.maximumPossibleForce > 0 ? touch.force / touch.maximumPossibleForce : 0.5
        send(.pen(phase, x: x, y: y, pressure: Double(pressure)))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard drawMode, let pencil = touches.first(where: { $0.type == .pencil }) else { return super.touchesBegan(touches, with: event) }
        stopGlide()
        pencilDown = true
        pencilStrokeUsed = rightClickNext
        if rightClickNext {
            pointer(.rightClick, pencil.location(in: self))
            onRightClickUsed()
        } else {
            pen(.down, pencil)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard drawMode, let pencil = touches.first(where: { $0.type == .pencil }) else { return super.touchesMoved(touches, with: event) }
        guard !pencilStrokeUsed else { return }
        for sample in event?.coalescedTouches(for: pencil) ?? [pencil] { pen(.drag, sample) }  // every point, for smooth lines
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard drawMode, let pencil = touches.first(where: { $0.type == .pencil }) else { return super.touchesEnded(touches, with: event) }
        if !pencilStrokeUsed { pen(.up, pencil) }
        pencilDown = false
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard drawMode, let pencil = touches.first(where: { $0.type == .pencil }) else { return super.touchesCancelled(touches, with: event) }
        if !pencilStrokeUsed { pen(.up, pencil) }
        pencilDown = false
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) { onPencilTap() }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { onPencilTap() }
    }
}
