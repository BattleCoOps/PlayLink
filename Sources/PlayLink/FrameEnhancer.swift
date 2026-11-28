import AVFoundation
import CoreMedia
import VideoToolbox

/// Sits between the video decoder and the screen. Uses Apple's low-latency
/// VideoToolbox effects to generate in-between frames (60 → 120 fps) and/or
/// upscale 2x. Falls back to showing frames as-is if an effect isn't available.
final class FrameEnhancer: @unchecked Sendable {
    enum Mode: Equatable {
        case off, upscale, frameGen, frameGenUpscale

        init(frameGen: Bool, upscale: Bool) {
            switch (frameGen, upscale) {
            case (true, true): self = .frameGenUpscale
            case (true, false): self = .frameGen
            case (false, true): self = .upscale
            default: self = .off
            }
        }

        var label: String {
            switch self {
            case .off: return "Off"
            case .upscale: return "Upscale 2x"
            case .frameGen: return "Frame gen 2x"
            case .frameGenUpscale: return "Frame gen 2x + Upscale 2x"
            }
        }
    }

    /// Called with frames ready for the screen, and when (host time) to show each.
    var output: ((CVPixelBuffer, CMTime) -> Void)?

    let requestedMode: Mode
    private(set) var activeMode: Mode = .off
    private let queue = DispatchQueue(label: "PlayLink.FrameEnhancer", qos: .userInteractive)
    private let lock = NSLock()

    private var processor: VTFrameProcessor?
    private var destinationPool: CVPixelBufferPool?
    private var ready = false
    private var previous: CVPixelBuffer?
    private var pending: CVPixelBuffer?
    private var busy = false
    private var frameIndex: Int64 = 0

    // Frame pacing
    private var lastArrival: CFTimeInterval = 0
    private var frameInterval: CFTimeInterval = 1.0 / 60.0

    // Stats (read by the overlay)
    private var inputCount = 0
    private var outputCount = 0

    init(mode: Mode) {
        requestedMode = mode
    }

    // MARK: - Setup

    /// Called once the stream's size is known. Returns the pixel buffer attributes the
    /// decoder should produce, and starts loading the effect in the background.
    func prepare(width: Int, height: Int) -> [String: Any]? {
        guard requestedMode != .off else { return nil }
        guard #available(iOS 26.0, *) else {
            LogStore.shared.add("Frame gen / upscaling need iOS 26", level: 2)
            return nil
        }

        let configuration: (any VTFrameProcessorConfiguration)?
        var mode = requestedMode
        switch mode {
        case .upscale:
            configuration = Self.upscaleConfiguration(width: width, height: height)
        case .frameGen:
            configuration = VTLowLatencyFrameInterpolationConfiguration(
                frameWidth: width, frameHeight: height, numberOfInterpolatedFrames: 1)
        case .frameGenUpscale:
            if let maxDim = VTLowLatencyFrameInterpolationConfiguration.maximumDimension(forSpatialScaleFactor: 2),
               width <= maxDim && height <= maxDim,
               let config = VTLowLatencyFrameInterpolationConfiguration(frameWidth: width, frameHeight: height, spatialScaleFactor: 2) {
                configuration = config
            } else {
                LogStore.shared.add("Frame gen + upscale not available at \(width)x\(height); using frame gen only. Try 720p.", level: 2)
                mode = .frameGen
                configuration = VTLowLatencyFrameInterpolationConfiguration(
                    frameWidth: width, frameHeight: height, numberOfInterpolatedFrames: 1)
            }
        case .off:
            configuration = nil
        }

        guard let configuration else {
            LogStore.shared.add("\(mode.label) isn't supported at \(width)x\(height)", level: 2)
            return nil
        }

        let sourceAttributes = Self.attributes(of: configuration, destination: false)
        let destinationAttributes = Self.attributes(of: configuration, destination: true)
        var pool: CVPixelBufferPool?
        let poolAttributes = [kCVPixelBufferPoolMinimumBufferCountKey as String: 6] as CFDictionary
        CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttributes, destinationAttributes as CFDictionary, &pool)
        guard let pool else {
            LogStore.shared.add("Couldn't create frame buffers for \(mode.label)", level: 1)
            return nil
        }

        let processor = VTFrameProcessor()
        lock.lock()
        self.processor = processor
        self.destinationPool = pool
        self.activeMode = mode
        lock.unlock()

        // Loading the ML model can take longer than a frame; frames pass through meanwhile.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try processor.startSession(configuration: configuration)
                self?.lock.lock()
                self?.ready = true
                self?.lock.unlock()
                LogStore.shared.add("\(mode.label) ready (\(width)x\(height))")
            } catch {
                LogStore.shared.add("\(mode.label) failed to start: \(error.localizedDescription)", level: 1)
            }
        }
        return sourceAttributes
    }

    @available(iOS 26.0, *)
    private static func upscaleConfiguration(width: Int, height: Int) -> (any VTFrameProcessorConfiguration)? {
        guard VTLowLatencySuperResolutionScalerConfiguration.isSupported else { return nil }
        let factors = VTLowLatencySuperResolutionScalerConfiguration.supportedScaleFactors(frameWidth: width, frameHeight: height)
        let factor: Float? = factors.contains(2) ? 2 : factors.max()
        guard let factor, factor > 1 else { return nil }
        return VTLowLatencySuperResolutionScalerConfiguration(frameWidth: width, frameHeight: height, scaleFactor: factor)
    }

    @available(iOS 26.0, *)
    private static func attributes(of configuration: any VTFrameProcessorConfiguration, destination: Bool) -> [String: Any] {
        var attributes: [String: Any]
        if let c = configuration as? VTLowLatencyFrameInterpolationConfiguration {
            attributes = destination ? c.destinationPixelBufferAttributes : c.sourcePixelBufferAttributes
        } else if let c = configuration as? VTLowLatencySuperResolutionScalerConfiguration {
            attributes = destination ? c.destinationPixelBufferAttributes : c.sourcePixelBufferAttributes
        } else {
            attributes = [:]
        }
        if attributes[kCVPixelBufferIOSurfacePropertiesKey as String] == nil {
            attributes[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
        }
        return attributes
    }

    func stop() {
        queue.sync {
            lock.lock()
            let processor = self.processor
            self.processor = nil
            ready = false
            previous = nil
            pending = nil
            lock.unlock()
            if #available(iOS 26.0, *) { processor?.endSession() }
        }
    }

    // MARK: - Frames

    /// Called for every decoded frame (decoder thread).
    func submit(_ frame: CVPixelBuffer) {
        let now = CACurrentMediaTime()
        lock.lock()
        inputCount += 1
        if lastArrival > 0 {
            let delta = now - lastArrival
            if delta > 0.004 && delta < 0.1 {
                frameInterval = frameInterval * 0.9 + delta * 0.1
            }
        }
        lastArrival = now
        let canProcess = ready && processor != nil && activeMode != .off
        if !canProcess {
            lock.unlock()
            emit(frame, at: Self.hostNow())
            return
        }
        if busy {
            pending = frame // drop the older pending frame; keep latency low
            lock.unlock()
            return
        }
        busy = true
        lock.unlock()
        queue.async { [weak self] in self?.processLoop(frame) }
    }

    private func processLoop(_ first: CVPixelBuffer) {
        var frame: CVPixelBuffer? = first
        while let current = frame {
            if #available(iOS 26.0, *) {
                process(current)
            } else {
                emit(current, at: Self.hostNow())
            }
            lock.lock()
            frame = pending
            pending = nil
            if frame == nil { busy = false }
            lock.unlock()
        }
    }

    @available(iOS 26.0, *)
    private func process(_ current: CVPixelBuffer) {
        lock.lock()
        let processor = self.processor
        let pool = self.destinationPool
        let mode = activeMode
        let previous = self.previous
        let interval = frameInterval
        frameIndex += 1
        let index = frameIndex
        self.previous = current
        lock.unlock()

        guard let processor, let pool else {
            emit(current, at: Self.hostNow())
            return
        }

        let pts = CMTime(value: index, timescale: 60)
        guard let source = VTFrameProcessorFrame(buffer: current, presentationTimeStamp: pts) else {
            emit(current, at: Self.hostNow())
            return
        }

        switch mode {
        case .upscale:
            guard let out = Self.makeBuffer(pool), let destination = VTFrameProcessorFrame(buffer: out, presentationTimeStamp: pts) else {
                emit(current, at: Self.hostNow())
                return
            }
            let parameters = VTLowLatencySuperResolutionScalerParameters(sourceFrame: source, destinationFrame: destination)
            if run(processor, parameters) {
                emit(out, at: Self.hostNow())
            } else {
                emit(current, at: Self.hostNow())
            }

        case .frameGen, .frameGenUpscale:
            guard let previous,
                  let prevFrame = VTFrameProcessorFrame(buffer: previous, presentationTimeStamp: CMTime(value: index - 1, timescale: 60)) else {
                // First frame: nothing to interpolate from yet.
                if mode == .frameGen { emit(current, at: Self.hostNow()) }
                return
            }
            let midPTS = CMTime(value: index * 2 - 1, timescale: 120)
            guard let midBuffer = Self.makeBuffer(pool),
                  let midFrame = VTFrameProcessorFrame(buffer: midBuffer, presentationTimeStamp: midPTS) else {
                emit(current, at: Self.hostNow())
                return
            }
            var destinations = [midFrame]
            var upscaledSource: CVPixelBuffer?
            if mode == .frameGenUpscale,
               let buffer = Self.makeBuffer(pool),
               let frame = VTFrameProcessorFrame(buffer: buffer, presentationTimeStamp: pts) {
                upscaledSource = buffer
                destinations.append(frame)
            }
            guard let parameters = VTLowLatencyFrameInterpolationParameters(
                sourceFrame: source, previousFrame: prevFrame, interpolationPhase: [0.5],
                destinationFrames: destinations) else {
                LogStore.shared.add("Frame gen parameters rejected", level: 2)
                emit(current, at: Self.hostNow())
                return
            }
            if run(processor, parameters) {
                // Show the generated frame now and the real frame half a frame later.
                let now = Self.hostNow()
                emit(midBuffer, at: now)
                let later = CMTimeAdd(now, CMTime(seconds: interval / 2, preferredTimescale: 1_000_000))
                emit(upscaledSource ?? current, at: later)
            } else {
                emit(current, at: Self.hostNow())
            }

        case .off:
            emit(current, at: Self.hostNow())
        }
    }

    /// Runs one processing step and waits for it (we're on our own queue).
    @available(iOS 26.0, *)
    private func run(_ processor: VTFrameProcessor, _ parameters: any VTFrameProcessorParameters) -> Bool {
        let done = DispatchSemaphore(value: 0)
        var ok = false
        processor.process(parameters: parameters) { _, error in
            if let error {
                LogStore.shared.add("Frame processing error: \(error.localizedDescription)", level: 2)
            } else {
                ok = true
            }
            done.signal()
        }
        if done.wait(timeout: .now() + 0.1) == .timedOut {
            LogStore.shared.add("Frame processing timed out", level: 2)
            return false
        }
        return ok
    }

    private static func makeBuffer(_ pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        return buffer
    }

    private func emit(_ buffer: CVPixelBuffer, at time: CMTime) {
        lock.lock()
        outputCount += 1
        lock.unlock()
        output?(buffer, time)
    }

    static func hostNow() -> CMTime {
        CMClockGetTime(CMClockGetHostTimeClock())
    }

    /// Returns and resets the input/output frame counters.
    func takeCounts() -> (input: Int, output: Int) {
        lock.lock()
        defer {
            inputCount = 0
            outputCount = 0
            lock.unlock()
        }
        return (inputCount, outputCount)
    }
}
