import AppKit
import Foundation
import ScreenCaptureKit
import SharedKit

/// Captures the main display at its native pixel size and encodes it as hardware HEVC.
/// Frames arrive only when the screen changes. Follows the main display when screens change
/// (for example the lid closing with a monitor attached).
final class ScreenStreamer: NSObject, SCStreamOutput, SCStreamDelegate {
    var onFrame: (VideoFrame) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }

    private var stream: SCStream?
    private var wanted = false
    private var starting = false
    private let queue = DispatchQueue(label: "palmaveda.capture")
    private lazy var encoder = VideoEncoder { [weak self] frame in DispatchQueue.main.async { self?.onFrame(frame) } }
    private var lastPixels: CVPixelBuffer?   // capture queue only: re-encoded when a viewer needs a keyframe
    private var screensObserver: NSObjectProtocol?

    override init() {
        super.init()
        screensObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.restartIfRunning()
        }
    }

    func setRunning(_ on: Bool) {
        wanted = on
        on ? start() : stop()
    }

    /// Encodes the last captured picture as a keyframe, so a new viewer sees something on a still screen.
    func sendKeyframe() {
        queue.async { [self] in
            if let lastPixels { encoder.encode(lastPixels, keyframe: true) }
        }
    }

    private func restartIfRunning() {
        guard wanted else { return }
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in  // let the display settle
            guard let self, wanted else { return }
            start()
        }
    }

    private func start() {
        guard stream == nil, !starting else { return }
        guard CGPreflightScreenCaptureAccess() else {
            return onError("Allow PalmaVeda in System Settings > Privacy & Security > Screen Recording.")
        }
        starting = true
        Task { @MainActor in
            defer { starting = false }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first
                else { return onError("No display found") }
                let mode = CGDisplayCopyDisplayMode(display.displayID)
                let pixelsWide = mode?.pixelWidth ?? display.width
                let pixelsHigh = mode?.pixelHeight ?? display.height
                let scale = min(1, 3840 / Double(pixelsWide))  // native size, never above 4K wide
                let config = SCStreamConfiguration()
                config.width = Int(Double(pixelsWide) * scale) & ~1
                config.height = Int(Double(pixelsHigh) * scale) & ~1
                config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange  // straight into the encoder
                config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
                config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                config.queueDepth = 5
                config.showsCursor = true
                let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
                try await stream.startCapture()
                guard wanted, self.stream == nil else { return try await stream.stopCapture() }  // stopped while starting
                self.stream = stream
            } catch {
                onError("Screen capture failed: \(error.localizedDescription)")
            }
        }
    }

    private func stop() {
        let stream = stream
        self.stream = nil
        Task { try? await stream?.stopCapture() }
        queue.async { [self] in
            lastPixels = nil
            encoder.invalidate()
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = buffer.imageBuffer else { return }
        lastPixels = pixels
        encoder.encode(pixels, keyframe: false)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            guard self.stream === stream else { return }
            self.stream = nil
            self.restartIfRunning()  // usually the display went away; capture whichever is main now
        }
    }
}
