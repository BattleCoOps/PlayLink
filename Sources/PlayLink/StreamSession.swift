import AVFoundation
import ChiakiLib
import SwiftUI

/// One Remote Play streaming session: connects to the console, decodes video
/// and audio, and sends controller input.
@MainActor
final class StreamSession: ObservableObject {
    enum Status: Equatable {
        case connecting
        case waking
        case streaming
        case ended(String)
    }

    @Published var status: Status = .connecting
    @Published var needsLoginPIN = false
    @Published var controllerName: String?
    @Published var stats = ""

    let console: Console
    let displayLayer = AVSampleBufferDisplayLayer()

    // Touched from chiaki's threads.
    nonisolated(unsafe) private var session: OpaquePointer?
    nonisolated(unsafe) private var decoder: VideoDecoder?
    nonisolated(unsafe) private var enhancer: FrameEnhancer?
    private var statsTimer: Timer?
    nonisolated(unsafe) private let audio = AudioPlayer()
    nonisolated(unsafe) private var firstFrame = true
    private let controller: ControllerInput
    nonisolated(unsafe) private let rumble: ControllerRumble
    private var retainedContext: Unmanaged<StreamSession>?

    init(console: Console) {
        self.console = console
        let rumble = ControllerRumble()
        self.rumble = rumble
        controller = ControllerInput(rumble: rumble)
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    func start(wake: Bool) {
        guard session == nil else { return }
        let settings = Store.shared.settings
        guard let account = Store.shared.accountID else {
            status = .ended("Sign in to PSN first (Pair a console screen).")
            return
        }

        let hevc = console.ps5 && settings.codec == .hevc
        let decoder = VideoDecoder(hevc: hevc)
        let enhancer = FrameEnhancer(mode: .init(frameGen: settings.frameGeneration, upscale: settings.upscaling))
        let layer = displayLayer

        // Show frames on a host-clock timebase so generated frames can be paced between real ones.
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        if let timebase {
            CMTimebaseSetTime(timebase, time: FrameEnhancer.hostNow())
            CMTimebaseSetRate(timebase, rate: 1.0)
            layer.controlTimebase = timebase
        }

        enhancer.output = { pixelBuffer, time in
            guard let sample = FrameWrapper.sampleBuffer(for: pixelBuffer, at: time) else { return }
            let renderer = layer.sampleBufferRenderer
            if renderer.status == .failed { renderer.flush() }
            renderer.enqueue(sample)
        }
        decoder.outputAttributes = { width, height in
            enhancer.prepare(width: width, height: height)
        }
        decoder.onFrame = { pixelBuffer in
            enhancer.submit(pixelBuffer)
        }
        self.decoder = decoder
        self.enhancer = enhancer

        if settings.showStats {
            statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.updateStats() }
            }
        }

        LogStore.shared.add("Connecting to \(console.name) at \(console.host) (\(settings.resolution.label) \(settings.fps)fps \(hevc ? "HEVC" : "H.264"))")

        let context = Unmanaged.passRetained(self)
        retainedContext = context
        var errorText = [CChar](repeating: 0, count: 256)
        let errorCount = errorText.count
        let created: OpaquePointer? = console.host.withCString { hostPtr in
            console.registKey.withUnsafeBytes { registKey in
                console.rpKey.withUnsafeBytes { morning in
                    account.withUnsafeBytes { accountID in
                        var config = PLSessionConfig(
                            host: hostPtr, ps5: console.ps5,
                            regist_key: registKey.bindMemory(to: UInt8.self).baseAddress,
                            morning: morning.bindMemory(to: UInt8.self).baseAddress,
                            account_id: accountID.bindMemory(to: UInt8.self).baseAddress,
                            resolution_preset: Int32(settings.resolution.rawValue),
                            fps: Int32(settings.fps),
                            bitrate: UInt32(settings.bitrate),
                            codec: Int32(hevc ? StreamSettings.Codec.hevc.rawValue : StreamSettings.Codec.h264.rawValue))
                        return pl_session_create(&config, plLogCallback, streamEventCallback, streamVideoCallback,
                                                 streamAudioHeaderCallback, streamAudioFrameCallback,
                                                 context.toOpaque(), &errorText, errorCount)
                    }
                }
            }
        }
        guard let created else {
            context.release()
            retainedContext = nil
            status = .ended(String(cString: errorText))
            return
        }
        session = created

        controller.onChange = { [weak self] buttons, l2, r2, lx, ly, rx, ry in
            guard let session = self?.session else { return }
            pl_session_set_controller(session, buttons, l2, r2, lx, ly, rx, ry)
        }
        controller.start()
        controllerName = controller.controllerName
        UIApplication.shared.isIdleTimerDisabled = true

        if wake {
            status = .waking
            let host = console.host
            let key = console.registKey
            let ps5 = console.ps5
            Task.detached {
                let result = key.withUnsafeBytes { raw in
                    host.withCString { pl_wakeup($0, raw.bindMemory(to: UInt8.self).baseAddress, ps5) }
                }
                LogStore.shared.add("Wake-up sent: \(String(cString: pl_error_string(result)))")
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                await self.beginSession()
            }
        } else {
            beginSession()
        }
    }

    private func beginSession() {
        guard let session, status == .connecting || status == .waking else { return }
        status = .connecting
        let err = pl_session_start(session)
        if err != 0 {
            status = .ended("Couldn't start: \(String(cString: pl_error_string(err)))")
        }
    }

    private func updateStats() {
        guard let enhancer else { return }
        let counts = enhancer.takeCounts()
        guard status == .streaming else { return }
        if enhancer.activeMode == .off {
            stats = "\(counts.input) fps"
        } else {
            stats = "\(counts.input) → \(counts.output) fps · \(enhancer.activeMode.label)"
        }
    }

    func submitLoginPIN(_ pin: String) {
        needsLoginPIN = false
        if let session { pl_session_set_login_pin(session, pin) }
    }

    func stop() {
        statsTimer?.invalidate()
        statsTimer = nil
        controller.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        audio.stop()
        guard let session else { return }
        self.session = nil
        let context = retainedContext
        retainedContext = nil
        let decoder = self.decoder
        self.decoder = nil
        let enhancer = self.enhancer
        self.enhancer = nil
        // Freeing joins chiaki's thread, so do it off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            pl_session_free(session)
            decoder?.invalidate()
            enhancer?.stop()
            context?.release()
        }
        if case .ended = status {} else { status = .ended("Stopped") }
    }

    // MARK: - Called from chiaki threads

    nonisolated fileprivate func handleVideo(_ buffer: UnsafeBufferPointer<UInt8>) -> Bool {
        guard let decoder else { return true }
        let ok = decoder.decode(buffer)
        if ok && firstFrame && decoder.decodedFrames > 0 {
            firstFrame = false
            Task { @MainActor in self.status = .streaming }
        }
        return ok
    }

    nonisolated fileprivate func handleAudioHeader(channels: UInt32, rate: UInt32, frameSize: UInt32) {
        audio.configure(channels: channels, rate: rate, frameSize: frameSize)
    }

    nonisolated fileprivate func handleAudio(_ buffer: UnsafeBufferPointer<UInt8>) {
        audio.play(packet: buffer)
    }

    nonisolated fileprivate func handleEvent(type: Int32, code: Int32, text: String?, a: UInt8, b: UInt8) {
        if UInt32(type) == CHIAKI_EVENT_RUMBLE.rawValue {
            rumble.set(left: a, right: b)
            return
        }
        Task { @MainActor in
            switch UInt32(type) {
            case CHIAKI_EVENT_CONNECTED.rawValue:
                LogStore.shared.add("Connected")
            case CHIAKI_EVENT_LOGIN_PIN_REQUEST.rawValue:
                self.needsLoginPIN = true
            case CHIAKI_EVENT_QUIT.rawValue:
                let reason = text ?? "Session ended"
                LogStore.shared.add("Quit: \(reason)", level: 2)
                self.status = .ended(reason)
                self.stop()
            default:
                break
            }
        }
    }
}

// MARK: - C callbacks (no captures allowed)

private func session(from user: UnsafeMutableRawPointer?) -> StreamSession? {
    guard let user else { return nil }
    return Unmanaged<StreamSession>.fromOpaque(user).takeUnretainedValue()
}

private let streamVideoCallback: PLVideoCb = { buf, size, _, _, user in
    guard let buf, let s = session(from: user) else { return true }
    return s.handleVideo(UnsafeBufferPointer(start: buf, count: size))
}

private let streamAudioHeaderCallback: PLAudioHeaderCb = { channels, rate, frameSize, user in
    session(from: user)?.handleAudioHeader(channels: channels, rate: rate, frameSize: frameSize)
}

private let streamAudioFrameCallback: PLAudioFrameCb = { buf, size, user in
    guard let buf, let s = session(from: user) else { return }
    s.handleAudio(UnsafeBufferPointer(start: buf, count: size))
}

private let streamEventCallback: PLEventCb = { type, code, text, a, b, user in
    let message = text.map { String(cString: $0) }
    session(from: user)?.handleEvent(type: type, code: code, text: message, a: a, b: b)
}
