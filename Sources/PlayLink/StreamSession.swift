import AVFoundation
import ChiakiLib
import CoreImage
import GameController
import SwiftUI

/// Live numbers for the performance overlay.
struct StreamStats: Equatable {
    var fpsIn = 0
    var fpsOut = 0
    var mbps: Double = 0
    var width = 0
    var height = 0
    var codec = ""
    var mode = ""
    var route = ""
}

/// Holds the current frame enhancer so it can be swapped mid-stream.
final class EnhancerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _current: FrameEnhancer
    private var _lastFrame: CVPixelBuffer?

    init(_ enhancer: FrameEnhancer) { _current = enhancer }

    var current: FrameEnhancer {
        get { lock.lock(); defer { lock.unlock() }; return _current }
        set { lock.lock(); _current = newValue; lock.unlock() }
    }

    var lastFrame: CVPixelBuffer? {
        get { lock.lock(); defer { lock.unlock() }; return _lastFrame }
        set { lock.lock(); _lastFrame = newValue; lock.unlock() }
    }
}

/// One Remote Play session: finds and wakes the console, connects, decodes video
/// and audio, and handles every kind of input and controller feedback.
@MainActor
final class StreamSession: ObservableObject {
    enum Status: Equatable {
        case locating
        case waking
        case connecting
        case streaming
        case ended(String)
    }

    @Published var status: Status = .locating
    @Published var needsLoginPIN = false
    @Published var loginPINWasWrong = false
    @Published var controllerName: String?
    @Published var stats = StreamStats()
    @Published var showMenu = false
    @Published var toast: String?
    @Published var frameGeneration: Bool
    @Published var upscaling: Bool
    @Published var fillScreen: Bool {
        didSet { displayLayer.videoGravity = fillScreen ? .resizeAspectFill : .resizeAspect }
    }

    let console: Console
    let displayLayer = AVSampleBufferDisplayLayer()
    let virtualPad = VirtualPad()

    // Touched from chiaki's threads.
    nonisolated(unsafe) private var session: OpaquePointer?
    nonisolated(unsafe) private var decoder: VideoDecoder?
    nonisolated(unsafe) private var box: EnhancerBox?
    nonisolated(unsafe) private let audio = AudioPlayer()
    nonisolated(unsafe) private var audioEnabled = true
    nonisolated(unsafe) private var firstFrame = true
    nonisolated(unsafe) private var videoBytes = 0
    nonisolated(unsafe) private let rumble = ControllerRumble()
    nonisolated(unsafe) private let feedback: DualSenseFeedback
    private let controller = ControllerInput()
    private var physical = PadState()
    private var virtual = PadState()
    private var touchIDs: [Int: Int] = [:]
    private var statsTimer: Timer?
    private var retainedContext: Unmanaged<StreamSession>?
    private var route = "Home network"
    private var started = false

    init(console: Console) {
        self.console = console
        let settings = Store.shared.settings
        frameGeneration = settings.frameGeneration
        upscaling = settings.upscaling
        fillScreen = settings.fillScreen
        feedback = DualSenseFeedback(rumble: rumble)
        displayLayer.videoGravity = settings.fillScreen ? .resizeAspectFill : .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    var showTouchControls: Bool {
        switch Store.shared.controls.touchMode {
        case .always: return true
        case .never: return false
        case .auto: return controllerName == nil
        }
    }

    // MARK: - Connecting

    func start() {
        guard !started else { return }
        started = true
        guard Store.shared.accountID != nil else {
            status = .ended("Sign in to PSN first (Settings → PSN account).")
            return
        }
        setUpInput()
        UIApplication.shared.isIdleTimerDisabled = true
        status = .locating

        let console = self.console
        let wakeOnConnect = Store.shared.settings.wakeOnConnect
        Task.detached { [weak self] in
            let plan = Self.locate(console)
            await self?.proceed(with: plan, wakeOnConnect: wakeOnConnect)
        }
    }

    private enum Plan: Sendable {
        case ready(host: String, route: String)
        case standby(host: String, route: String)
        case unknown(host: String, route: String)
    }

    /// Finds the console at home, then at its remote address.
    nonisolated private static func locate(_ console: Console) -> Plan {
        if let info = try? Discovery.search(ip: console.host, ps5: console.ps5, attempts: 2, timeoutMs: 600) {
            return info.code == 620 ? .standby(host: console.host, route: "Home network")
                                    : .ready(host: console.host, route: "Home network")
        }
        let remote = console.remoteHost.trimmingCharacters(in: .whitespaces)
        if !remote.isEmpty {
            if let info = try? Discovery.search(ip: remote, ps5: console.ps5, attempts: 2, timeoutMs: 900) {
                return info.code == 620 ? .standby(host: remote, route: "Remote")
                                        : .ready(host: remote, route: "Remote")
            }
            return .unknown(host: remote, route: "Remote")
        }
        return .unknown(host: console.host, route: "Home network")
    }

    private func proceed(with plan: Plan, wakeOnConnect: Bool) async {
        guard case .locating = status else { return }
        switch plan {
        case .ready(let host, let route):
            self.route = route
            connect(host: host)
        case .unknown(let host, let route):
            self.route = route
            LogStore.shared.add("Console didn't answer discovery at \(host); trying to connect anyway", level: 2)
            connect(host: host)
        case .standby(let host, let route):
            self.route = route
            guard wakeOnConnect else {
                status = .ended("\(console.name) is in rest mode. Turn on \"Wake on connect\" or wake it from the console menu.")
                return
            }
            status = .waking
            await wake(host: host)
            guard case .waking = status else { return }
            connect(host: host)
        }
    }

    /// Sends wake-up and waits (up to ~30 s) for the console to report it's ready.
    private func wake(host: String) async {
        let key = console.registKey
        let ps5 = console.ps5
        let result = key.withUnsafeBytes { raw in
            host.withCString { pl_wakeup($0, raw.bindMemory(to: UInt8.self).baseAddress, ps5) }
        }
        LogStore.shared.add("Wake-up sent: \(String(cString: pl_error_string(result)))")
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard case .waking = status else { return }
            let ready = await Task.detached {
                (try? Discovery.search(ip: host, ps5: ps5, attempts: 1, timeoutMs: 800))?.code == 200
            }.value
            if ready {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                return
            }
        }
    }

    private func connect(host: String) {
        guard session == nil, let account = Store.shared.accountID else { return }
        status = .connecting
        let settings = Store.shared.settings
        audioEnabled = settings.audioEnabled

        let codec: StreamSettings.Codec = console.ps5 ? settings.codec : .h264
        let hevc = codec != .h264
        let hdr = codec == .hevcHDR
        let decoder = VideoDecoder(hevc: hevc)
        decoder.hdr = hdr
        if hdr && (frameGeneration || upscaling) {
            LogStore.shared.add("HDR is on: frame gen and upscaling are paused (they need 8-bit video)", level: 2)
            frameGeneration = false
            upscaling = false
        }
        let box = EnhancerBox(makeEnhancer())
        let layer = displayLayer

        // Host-clock timebase so generated frames can be paced between real ones.
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        if let timebase {
            CMTimebaseSetTime(timebase, time: FrameEnhancer.hostNow())
            CMTimebaseSetRate(timebase, rate: 1.0)
            layer.controlTimebase = timebase
        }

        decoder.outputAttributes = { width, height in
            box.current.prepare(width: width, height: height)
        }
        decoder.onFrame = { pixelBuffer in
            box.current.submit(pixelBuffer)
        }
        self.decoder = decoder
        self.box = box
        wireOutput(box.current)

        stats = StreamStats(codec: codec.label, route: route)
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateStats() }
        }

        LogStore.shared.add("Connecting to \(console.name) at \(host) via \(route): \(settings.summary)")

        let context = Unmanaged.passRetained(self)
        retainedContext = context
        var errorText = [CChar](repeating: 0, count: 256)
        let errorCount = errorText.count
        let dualsense = controller.isDualSense
        let created: OpaquePointer? = host.withCString { hostPtr in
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
                            codec: Int32(codec.rawValue),
                            dualsense: dualsense,
                            packet_loss_max: settings.unstableNetworkMode ? 0.15 : 0.05)
                        return pl_session_create(&config, plLogCallback, streamEventCallback, streamVideoCallback,
                                                 streamAudioHeaderCallback, streamAudioFrameCallback,
                                                 streamHapticsCallback, streamDataCallback,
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
        let err = pl_session_start(created)
        if err != 0 {
            status = .ended("Couldn't start: \(String(cString: pl_error_string(err)))")
            return
        }
        Store.shared.markPlayed(console.id)
    }

    private func makeEnhancer() -> FrameEnhancer {
        FrameEnhancer(mode: .init(frameGen: frameGeneration, upscale: upscaling))
    }

    private func wireOutput(_ enhancer: FrameEnhancer) {
        let layer = displayLayer
        let box = self.box
        enhancer.output = { pixelBuffer, time in
            box?.lastFrame = pixelBuffer
            guard let sample = FrameWrapper.sampleBuffer(for: pixelBuffer, at: time) else { return }
            let renderer = layer.sampleBufferRenderer
            if renderer.status == .failed { renderer.flush() }
            renderer.enqueue(sample)
        }
    }

    /// Turns frame generation / upscaling on or off without reconnecting.
    func applyEnhancements() {
        guard let box, let decoder else { return }
        if decoder.hdr && (frameGeneration || upscaling) {
            toast = "Frame gen and upscaling aren't available with HDR"
            frameGeneration = false
            upscaling = false
            return
        }
        let old = box.current
        let next = makeEnhancer()
        wireOutput(next)
        box.current = next
        decoder.requestReset()
        if let session { pl_session_request_idr(session) }
        DispatchQueue.global(qos: .utility).async { old.stop() }
        var settings = Store.shared.settings
        settings.frameGeneration = frameGeneration
        settings.upscaling = upscaling
        Store.shared.settings = settings
        LogStore.shared.add("Enhancements: \(next.requestedMode.label)")
    }

    // MARK: - Input

    private func setUpInput() {
        let controls = Store.shared.controls
        controller.settings = controls
        rumble.enabled = controls.rumble
        rumble.strength = controls.rumbleStrength
        feedback.triggersEnabled = controls.adaptiveTriggers
        feedback.lightBarEnabled = controls.lightBar
        virtualPad.haptics = controls.touchHaptics

        controller.onChange = { [weak self] state in
            self?.physical = state
            self?.sendPad()
        }
        controller.onTouch = { [weak self] index, position in
            self?.handleControllerTouch(index: index, position: position)
        }
        controller.onMotion = { [weak self] gyro, accel in
            guard let session = self?.session else { return }
            pl_session_set_motion(session, true, gyro.x, gyro.y, gyro.z, accel.x, accel.y, accel.z)
        }
        controller.onMenuChord = { [weak self] in
            self?.showMenu = true
        }
        controller.onControllerChange = { [weak self] gc in
            guard let self else { return }
            self.controllerName = gc.map { $0.vendorName ?? $0.productCategory }
            self.rumble.attach(gc, fallbackToDevice: true)
            self.feedback.attach(gc)
        }
        virtualPad.onChange = { [weak self] state in
            self?.virtual = state
            self?.sendPad()
        }
        virtualPad.touchBegin = { [weak self] x, y in
            guard let session = self?.session else { return -1 }
            return Int(pl_session_touch_begin(session, x, y))
        }
        virtualPad.touchMove = { [weak self] id, x, y in
            guard let session = self?.session else { return }
            pl_session_touch_move(session, Int32(id), x, y)
        }
        virtualPad.touchEnd = { [weak self] id in
            guard let session = self?.session else { return }
            pl_session_touch_end(session, Int32(id))
        }

        rumble.attach(nil, fallbackToDevice: true)
        controller.start()
        controllerName = controller.controllerName
    }

    private func sendPad() {
        guard let session else { return }
        let s = PadState.merge(physical, virtual)
        pl_session_set_controller(session, s.buttons, s.l2, s.r2, s.lx, s.ly, s.rx, s.ry)
    }

    private func handleControllerTouch(index: Int, position: (UInt16, UInt16)?) {
        guard let session else { return }
        if let (x, y) = position {
            if let id = touchIDs[index] {
                pl_session_touch_move(session, Int32(id), x, y)
            } else {
                let id = Int(pl_session_touch_begin(session, x, y))
                if id >= 0 { touchIDs[index] = id }
            }
        } else if let id = touchIDs.removeValue(forKey: index) {
            pl_session_touch_end(session, Int32(id))
        }
    }

    /// Presses a button briefly (used by the in-stream menu).
    func press(_ button: ChiakiControllerButton) {
        virtualPad.tap(button)
    }

    // MARK: - Extras

    private func updateStats() {
        guard let box else { return }
        let enhancer = box.current
        let counts = enhancer.takeCounts()
        let bytes = videoBytes
        videoBytes = 0
        guard status == .streaming else { return }
        var next = stats
        next.fpsIn = counts.input
        next.fpsOut = counts.output
        next.mbps = Double(bytes) * 8 / 1_000_000
        next.width = decoder?.width ?? 0
        next.height = decoder?.height ?? 0
        next.mode = enhancer.activeMode == .off ? "" : enhancer.activeMode.label
        stats = next
    }

    /// Saves the current frame to Photos.
    func takeScreenshot() {
        guard let frame = box?.lastFrame else {
            toast = "Nothing to capture yet"
            return
        }
        let image = CIImage(cvPixelBuffer: frame)
        guard let cg = CIContext().createCGImage(image, from: image.extent) else {
            toast = "Screenshot failed"
            return
        }
        UIImageWriteToSavedPhotosAlbum(UIImage(cgImage: cg), nil, nil, nil)
        Theme.haptic(.medium)
        toast = "Screenshot saved to Photos"
    }

    func submitLoginPIN(_ pin: String) {
        needsLoginPIN = false
        if let session { pl_session_set_login_pin(session, pin) }
    }

    /// Ends the session, optionally putting the console into rest mode first.
    func disconnect(rest: Bool) {
        guard rest, let session else {
            stop()
            return
        }
        let result = pl_session_goto_bed(session)
        LogStore.shared.add("Rest mode requested: \(String(cString: pl_error_string(result)))")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.stop()
        }
    }

    func stop() {
        statsTimer?.invalidate()
        statsTimer = nil
        controller.stop()
        feedback.stop()
        rumble.detach()
        virtualPad.onChange = nil
        UIApplication.shared.isIdleTimerDisabled = false
        audio.stop()
        if case .ended = status {} else { status = .ended("Disconnected") }
        guard let session else { return }
        self.session = nil
        let context = retainedContext
        retainedContext = nil
        let decoder = self.decoder
        self.decoder = nil
        let box = self.box
        self.box = nil
        // Freeing joins chiaki's thread, so do it off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            pl_session_free(session)
            decoder?.invalidate()
            box?.current.stop()
            context?.release()
        }
    }

    // MARK: - Called from chiaki threads

    nonisolated fileprivate func handleVideo(_ buffer: UnsafeBufferPointer<UInt8>) -> Bool {
        guard let decoder else { return true }
        videoBytes += buffer.count
        let ok = decoder.decode(buffer)
        if ok && firstFrame && decoder.decodedFrames > 0 {
            firstFrame = false
            Task { @MainActor in
                if case .connecting = self.status { self.status = .streaming }
            }
        }
        return ok
    }

    nonisolated fileprivate func handleAudioHeader(channels: UInt32, rate: UInt32, frameSize: UInt32) {
        guard audioEnabled else { return }
        audio.configure(channels: channels, rate: rate, frameSize: frameSize)
    }

    nonisolated fileprivate func handleAudio(_ buffer: UnsafeBufferPointer<UInt8>) {
        guard audioEnabled else { return }
        audio.play(packet: buffer)
    }

    nonisolated fileprivate func handleHaptics(_ samples: UnsafeBufferPointer<Int16>, frames: Int) {
        feedback.handleHaptics(samples, frames: frames)
    }

    nonisolated fileprivate func handleData(kind: Int32, data: [UInt8]) {
        switch Int(kind) {
        case Int(PL_DATA_TRIGGER_EFFECTS):
            feedback.applyTriggerEffects(data)
        case Int(PL_DATA_LED_COLOR) where data.count >= 3:
            feedback.applyLightBar(r: data[0], g: data[1], b: data[2])
        case Int(PL_DATA_PLAYER_INDEX) where !data.isEmpty:
            feedback.applyPlayerIndex(data[0])
        default:
            break
        }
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
                self.loginPINWasWrong = code != 0
                self.needsLoginPIN = true
            case CHIAKI_EVENT_QUIT.rawValue:
                let reason = text ?? "Session ended"
                LogStore.shared.add("Quit: \(reason)", level: 2)
                if case .ended = self.status {} else { self.status = .ended(reason) }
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

private let streamHapticsCallback: PLHapticsCb = { samples, frames, user in
    guard let samples, let s = session(from: user) else { return }
    s.handleHaptics(UnsafeBufferPointer(start: samples, count: frames * 2), frames: frames)
}

private let streamDataCallback: PLDataCb = { kind, data, size, user in
    let bytes = data.map { Array(UnsafeBufferPointer(start: $0, count: size)) } ?? []
    session(from: user)?.handleData(kind: kind, data: bytes)
}

private let streamEventCallback: PLEventCb = { type, code, text, a, b, user in
    let message = text.map { String(cString: $0) }
    session(from: user)?.handleEvent(type: type, code: code, text: message, a: a, b: b)
}
