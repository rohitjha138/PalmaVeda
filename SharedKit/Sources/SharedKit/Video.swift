import CoreMedia
import Foundation
import VideoToolbox

/// One HEVC frame on the wire. Keyframes carry the VPS/SPS/PPS so a viewer can start from any of them.
public struct VideoFrame: Codable, Equatable, Sendable {
    public var data: Data                // AVCC: 4-byte big-endian length before each NAL unit
    public var parameterSets: [Data]?    // only on keyframes

    public var isKeyframe: Bool { parameterSets != nil }

    public init(data: Data, parameterSets: [Data]?) { self.data = data; self.parameterSets = parameterSets }

    /// From the encoder's output.
    public init?(_ sample: CMSampleBuffer) {
        guard let block = sample.dataBuffer, let format = sample.formatDescription,
              let bytes = try? block.dataBytes() else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let notSync = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
        data = bytes
        parameterSets = nil
        if !notSync {
            var count = 0
            CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                               parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                               nalUnitHeaderLengthOut: nil)
            parameterSets = (0..<count).compactMap { index in
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                guard CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let pointer else { return nil }
                return Data(bytes: pointer, count: size)
            }
        }
    }

    /// A format description from this keyframe's parameter sets.
    public func makeFormat() -> CMVideoFormatDescription? {
        guard let sets = parameterSets, !sets.isEmpty else { return nil }
        var format: CMVideoFormatDescription?
        let status = sets.withPointers { pointers, sizes in
            CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers,
                parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
        }
        return status == noErr ? format : nil
    }

    /// A sample buffer ready for a display layer or decoder, shown as soon as it arrives.
    public func sampleBuffer(format: CMVideoFormatDescription) -> CMSampleBuffer? {
        guard let block = try? CMBlockBuffer(length: data.count),
              (try? data.withUnsafeBytes { try block.replaceDataBytes(with: $0) }) != nil,
              let sample = try? CMSampleBuffer(dataBuffer: block, formatDescription: format, numSamples: 1,
                                               sampleTimings: [], sampleSizes: [data.count]) else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            if !isKeyframe {
                CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                                     Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            }
        }
        return sample
    }
}

private extension Array where Element == Data {
    /// Keeps every element's bytes alive while the C call runs.
    func withPointers<R>(_ body: ([UnsafePointer<UInt8>], [Int]) -> R) -> R {
        func go(_ index: Int, _ pointers: [UnsafePointer<UInt8>]) -> R {
            guard index < count else { return body(pointers, map(\.count)) }
            return self[index].withUnsafeBytes { go(index + 1, pointers + [$0.bindMemory(to: UInt8.self).baseAddress!]) }
        }
        return go(0, [])
    }
}

/// Hardware HEVC, tuned for a screen: real time, no B-frames, so each frame can be shown on arrival.
/// Not thread-safe: call from one queue. `onFrame` is called on a VideoToolbox thread, in order.
public final class VideoEncoder {
    private var session: VTCompressionSession?
    private var width: Int32 = 0
    private var height: Int32 = 0
    private let onFrame: (VideoFrame) -> Void

    public init(onFrame: @escaping (VideoFrame) -> Void) { self.onFrame = onFrame }

    deinit { invalidate() }

    public func invalidate() {
        if let session { VTCompressionSessionInvalidate(session) }
        session = nil
    }

    public func encode(_ pixels: CVPixelBuffer, keyframe: Bool) {
        let w = Int32(CVPixelBufferGetWidth(pixels)), h = Int32(CVPixelBufferGetHeight(pixels))
        if session == nil || w != width || h != height {
            invalidate()
            guard let made = Self.makeSession(width: w, height: h) else { return }
            session = made
            width = w
            height = h
        }
        guard let session else { return }
        let options = keyframe ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        VTCompressionSessionEncodeFrame(session, imageBuffer: pixels, presentationTimeStamp: now, duration: .invalid,
                                        frameProperties: options, infoFlagsOut: nil) { [onFrame] status, _, sample in
            guard status == noErr, let sample, let frame = VideoFrame(sample) else { return }
            onFrame(frame)
        }
    }

    private static func makeSession(width: Int32, height: Int32) -> VTCompressionSession? {
        var session: VTCompressionSession?
        #if os(macOS)
        let spec = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true] as CFDictionary
        #else
        let spec: CFDictionary? = nil  // iOS always uses the hardware encoder
        #endif
        guard VTCompressionSessionCreate(allocator: nil, width: width, height: height, codecType: kCMVideoCodecType_HEVC,
                                         encoderSpecification: spec, imageBufferAttributes: nil,
                                         compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                         compressionSessionOut: &session) == noErr, let session else { return nil }
        // ~10 Mbit/s at 2560x1664, scaled by pixel count; capped so one second never tops 4 MB.
        let bitRate = min(Double(width) * Double(height) * 2.4, 25_000_000)
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_HEVC_Main_AutoLevel,
            kVTCompressionPropertyKey_ExpectedFrameRate: 30,
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 10,
            kVTCompressionPropertyKey_AverageBitRate: bitRate,
            kVTCompressionPropertyKey_DataRateLimits: [bitRate / 8 * 1.5, 1] as CFArray,  // bytes per second
            kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ]
        for (key, value) in properties { VTSessionSetProperty(session, key: key, value: value as CFTypeRef) }
        VTCompressionSessionPrepareToEncodeFrames(session)
        return session
    }
}
