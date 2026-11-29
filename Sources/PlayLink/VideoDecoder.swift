import AVFoundation
import CoreMedia
import VideoToolbox

/// Decodes the console's H.264 / HEVC stream with the hardware decoder and
/// hands each decoded frame to a display layer.
final class VideoDecoder: @unchecked Sendable {
    /// Called with every decoded frame (on the decode queue). Phase 4 hooks frame gen / upscaling here.
    var onFrame: ((CVPixelBuffer) -> Void)?
    /// Asked for the decoder's output pixel buffer attributes once the stream size is known.
    var outputAttributes: ((Int, Int) -> [String: Any]?)?
    private var preparedSize: (Int, Int)?
    private var customAttributes: [String: Any]?

    private let hevc: Bool
    /// Decode to 10-bit so HDR survives (HEVC HDR streams).
    var hdr = false
    private(set) var width = 0
    private(set) var height = 0
    private let resetLock = NSLock()
    private var resetRequested = false
    private var formatDescription: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    private var parameterSets: [Data] = []
    private(set) var decodedFrames = 0

    init(hevc: Bool) {
        self.hevc = hevc
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        if let session {
            VTDecompressionSessionInvalidate(session)
        }
        session = nil
    }

    /// Rebuilds the decoder on the next frame (used when enhancements change mid-stream).
    func requestReset() {
        resetLock.lock()
        resetRequested = true
        resetLock.unlock()
    }

    /// Decodes one Annex-B access unit. Returns false if a new keyframe is needed.
    func decode(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        resetLock.lock()
        let reset = resetRequested
        resetRequested = false
        resetLock.unlock()
        if reset {
            invalidate()
            preparedSize = nil
            customAttributes = nil
        }

        let nals = Self.splitAnnexB(bytes)
        guard !nals.isEmpty else { return false }

        var newParameterSets: [Data] = []
        var payload: [Data] = []
        for nal in nals {
            guard let first = nal.first else { continue }
            if hevc {
                let type = (first >> 1) & 0x3F
                switch type {
                case 32, 33, 34: newParameterSets.append(nal) // VPS, SPS, PPS
                case 35: continue // access unit delimiter
                default: payload.append(nal)
                }
            } else {
                let type = first & 0x1F
                switch type {
                case 7, 8: newParameterSets.append(nal) // SPS, PPS
                case 9: continue // access unit delimiter
                default: payload.append(nal)
                }
            }
        }

        if !newParameterSets.isEmpty && newParameterSets != parameterSets {
            parameterSets = newParameterSets
            guard makeFormatDescription(newParameterSets) else { return false }
            invalidate()
        }
        guard let formatDescription else { return false }
        if session == nil && !makeSession(formatDescription) { return false }
        guard !payload.isEmpty, let session else { return true }

        guard let sample = makeSampleBuffer(payload, format: formatDescription) else { return false }
        var infoFlags = VTDecodeInfoFlags()
        var ok = true
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [],
                                                       infoFlagsOut: &infoFlags) { [weak self] status, _, imageBuffer, _, _ in
            guard let self else { return }
            if status == noErr, let imageBuffer {
                self.decodedFrames += 1
                self.onFrame?(imageBuffer)
            } else {
                ok = false
            }
        }
        if status == kVTInvalidSessionErr {
            invalidate()
            return false
        }
        return status == noErr && ok
    }

    // MARK: - Setup

    private func makeFormatDescription(_ sets: [Data]) -> Bool {
        var description: CMFormatDescription?
        let status: OSStatus = withPointers(sets) { pointers, sizes in
            if hevc {
                return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                    parameterSetPointers: pointers, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &description)
            } else {
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                    parameterSetPointers: pointers, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, formatDescriptionOut: &description)
            }
        }
        guard status == noErr, let description else {
            LogStore.shared.add("Video format error \(status)", level: 1)
            return false
        }
        formatDescription = description
        let dims = CMVideoFormatDescriptionGetDimensions(description)
        LogStore.shared.add("Video stream: \(hevc ? "HEVC" : "H.264") \(dims.width)x\(dims.height)")
        return true
    }

    private func makeSession(_ format: CMVideoFormatDescription) -> Bool {
        var attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        let dims = CMVideoFormatDescriptionGetDimensions(format)
        let size = (Int(dims.width), Int(dims.height))
        width = size.0
        height = size.1
        if preparedSize == nil || preparedSize! != size {
            preparedSize = size
            customAttributes = outputAttributes?(size.0, size.1)
        }
        if let customAttributes {
            attributes.merge(customAttributes) { _, new in new }
        }
        var newSession: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault, formatDescription: format, decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary, outputCallback: nil,
            decompressionSessionOut: &newSession)
        guard status == noErr, let newSession else {
            LogStore.shared.add("Decoder create error \(status)", level: 1)
            return false
        }
        VTSessionSetProperty(newSession, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        session = newSession
        return true
    }

    private func makeSampleBuffer(_ nals: [Data], format: CMVideoFormatDescription) -> CMSampleBuffer? {
        // Convert to length-prefixed (AVCC) form.
        var avcc = Data(capacity: nals.reduce(0) { $0 + $1.count + 4 })
        for nal in nals {
            var length = UInt32(nal.count).bigEndian
            withUnsafeBytes(of: &length) { avcc.append(contentsOf: $0) }
            avcc.append(nal)
        }

        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: avcc.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: avcc.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard status == noErr, let block else { return nil }
        status = avcc.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: avcc.count)
        }
        guard status == noErr else { return nil }

        var sample: CMSampleBuffer?
        var size = avcc.count
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        return status == noErr ? sample : nil
    }

    private func withPointers<R>(_ sets: [Data], _ body: ([UnsafePointer<UInt8>], [Int]) -> R) -> R {
        let copies = sets.map { data -> UnsafeMutablePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count)
            data.copyBytes(to: p, count: data.count)
            return p
        }
        defer { copies.forEach { $0.deallocate() } }
        return body(copies.map { UnsafePointer($0) }, sets.map(\.count))
    }

    // MARK: - Annex-B parsing

    /// Splits a buffer on 00 00 01 / 00 00 00 01 start codes.
    static func splitAnnexB(_ bytes: UnsafeBufferPointer<UInt8>) -> [Data] {
        var nals: [Data] = []
        let count = bytes.count
        var i = 0
        var start = -1
        while i + 2 < count {
            if bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 1 {
                if start >= 0 {
                    var end = i
                    if end > start && bytes[end - 1] == 0 { end -= 1 } // 4-byte start code
                    if end > start { nals.append(Data(bytes[start..<end])) }
                }
                i += 3
                start = i
            } else {
                i += 1
            }
        }
        if start >= 0 && start < count {
            nals.append(Data(bytes[start..<count]))
        }
        return nals
    }
}

/// Wraps frames for an AVSampleBufferDisplayLayer. With a time, the frame is shown at
/// that host time (the layer uses a host-clock timebase); without one, immediately.
enum FrameWrapper {
    static func sampleBuffer(for pixelBuffer: CVPixelBuffer, at time: CMTime? = nil) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time ?? .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        if time == nil,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}
