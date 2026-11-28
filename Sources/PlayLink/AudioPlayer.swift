import AVFoundation

/// Plays the console's Opus audio using Apple's built-in Opus decoder.
final class AudioPlayer: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var outputFormat: AVAudioFormat?
    private var frameSize: AVAudioFrameCount = 480
    private let lock = NSLock()
    private var queued = 0
    /// Drop audio if more than this many packets are waiting (keeps latency low).
    private let maxQueued = 8

    func configure(channels: UInt32, rate: UInt32, frameSize: UInt32) {
        lock.lock()
        defer { lock.unlock() }
        self.frameSize = AVAudioFrameCount(frameSize)

        var description = AudioStreamBasicDescription(
            mSampleRate: Float64(rate), mFormatID: kAudioFormatOpus, mFormatFlags: 0,
            mBytesPerPacket: 0, mFramesPerPacket: frameSize, mBytesPerFrame: 0,
            mChannelsPerFrame: channels, mBitsPerChannel: 0, mReserved: 0)
        guard let input = AVAudioFormat(streamDescription: &description),
              let output = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: AVAudioChannelCount(channels)),
              let converter = AVAudioConverter(from: input, to: output) else {
            LogStore.shared.add("Audio: Opus decoder unavailable", level: 1)
            return
        }
        converter.primeMethod = .none
        inputFormat = input
        outputFormat = output
        self.converter = converter

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setPreferredIOBufferDuration(0.005)
            try session.setActive(true)
        } catch {
            LogStore.shared.add("Audio session error: \(error.localizedDescription)", level: 2)
        }

        engine.stop()
        if player.engine == nil { engine.attach(player) }
        engine.connect(player, to: engine.mainMixerNode, format: output)
        do {
            try engine.start()
            player.play()
            LogStore.shared.add("Audio: \(channels)ch \(rate)Hz, \(frameSize) samples/packet")
        } catch {
            LogStore.shared.add("Audio engine error: \(error.localizedDescription)", level: 1)
        }
    }

    func play(packet: UnsafeBufferPointer<UInt8>) {
        lock.lock()
        guard let converter, let inputFormat, let outputFormat, queued < maxQueued else {
            lock.unlock()
            return
        }
        let frameSize = self.frameSize
        lock.unlock()

        let compressed = AVAudioCompressedBuffer(format: inputFormat, packetCapacity: 1,
                                                 maximumPacketSize: max(packet.count, 1))
        memcpy(compressed.data, packet.baseAddress!, packet.count)
        compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
            mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
        compressed.packetCount = 1
        compressed.byteLength = UInt32(packet.count)

        guard let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: frameSize) else { return }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: pcm, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return compressed
        }
        guard status != .error, pcm.frameLength > 0 else { return }

        lock.lock()
        queued += 1
        lock.unlock()
        player.scheduleBuffer(pcm) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.queued -= 1
            self.lock.unlock()
        }
    }

    func stop() {
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
