import Foundation
import GameController

/// Sends the console's DualSense effects to the controller in your hands:
/// adaptive triggers, light bar color, player LEDs, and haptics (as rumble).
final class DualSenseFeedback: @unchecked Sendable {
    private let rumble: ControllerRumble
    private weak var controller: GCController?
    private let queue = DispatchQueue(label: "PlayLink.DualSense")
    var triggersEnabled = true
    var lightBarEnabled = true

    // Haptics → rumble
    private var lastHaptics: CFTimeInterval = 0
    private var hapticsActive = false
    private var watchdog: DispatchSourceTimer?

    init(rumble: ControllerRumble) {
        self.rumble = rumble
    }

    func attach(_ controller: GCController?) {
        queue.async { self.controller = controller }
    }

    func stop() {
        queue.async {
            self.watchdog?.cancel()
            self.watchdog = nil
            if let pad = self.controller?.extendedGamepad as? GCDualSenseGamepad {
                pad.leftTrigger.setModeOff()
                pad.rightTrigger.setModeOff()
            }
        }
    }

    // MARK: - Adaptive triggers

    /// data: type_left, type_right, left[10], right[10]
    func applyTriggerEffects(_ data: [UInt8]) {
        guard data.count >= 22 else { return }
        queue.async {
            guard self.triggersEnabled, let pad = self.controller?.extendedGamepad as? GCDualSenseGamepad else { return }
            Self.apply(mode: data[0], params: Array(data[2..<12]), to: pad.leftTrigger)
            Self.apply(mode: data[1], params: Array(data[12..<22]), to: pad.rightTrigger)
        }
    }

    /// Converts a raw DualSense trigger effect into Apple's adaptive trigger modes.
    private static func apply(mode: UInt8, params p: [UInt8], to trigger: GCDualSenseAdaptiveTrigger) {
        func u16(_ i: Int) -> UInt32 { UInt32(p[i]) | UInt32(p[i + 1]) << 8 }
        func u32(_ i: Int) -> UInt32 { UInt32(p[i]) | UInt32(p[i + 1]) << 8 | UInt32(p[i + 2]) << 16 | UInt32(p[i + 3]) << 24 }
        func position(_ zone: Int) -> Float { Float(max(0, min(9, zone))) / 9 }

        switch mode {
        case 0x01: // simple feedback: start (0-255), strength (0-255)
            trigger.setModeFeedbackWithStartPosition(Float(p[0]) / 255, resistiveStrength: Float(p[1]) / 255)

        case 0x02: // simple weapon: start, end, strength
            trigger.setModeWeaponWithStartPosition(Float(p[0]) / 255, endPosition: Float(p[1]) / 255,
                                                   resistiveStrength: Float(p[2]) / 255)

        case 0x06: // simple vibration: frequency, amplitude, start
            trigger.setModeVibrationWithStartPosition(Float(p[2]) / 255, amplitude: Float(p[1]) / 255,
                                                      frequency: Float(p[0]) / 255)

        case 0x21: // feedback: active zones (u16) + 3-bit strength per zone (u32), applied zone by zone
            let zones = u16(0), forces = u32(2)
            guard zones != 0 else { trigger.setModeOff(); return }
            var strengths = GCDualSenseAdaptiveTrigger.PositionalResistiveStrengths()
            withUnsafeMutableBytes(of: &strengths.values) { raw in
                let values = raw.bindMemory(to: Float.self)
                for zone in 0..<min(10, values.count) where zones & (1 << zone) != 0 {
                    values[zone] = Float(((forces >> (3 * UInt32(zone))) & 7) + 1) / 8
                }
            }
            trigger.setModeFeedback(resistiveStrengths: strengths)

        case 0x25: // weapon: start/end zone bits (u16) + strength
            let zones = u16(0)
            guard zones != 0 else { trigger.setModeOff(); return }
            let start = zones.trailingZeroBitCount
            let end = 31 - zones.leadingZeroBitCount
            trigger.setModeWeaponWithStartPosition(position(start), endPosition: position(end),
                                                   resistiveStrength: Float(Int(p[2]) + 1) / 8)

        case 0x26: // vibration: active zones (u16) + 3-bit amplitude per zone (u32) + frequency
            let zones = u16(0), amps = u32(2)
            guard zones != 0 else { trigger.setModeOff(); return }
            var amplitudes = GCDualSenseAdaptiveTrigger.PositionalAmplitudes()
            withUnsafeMutableBytes(of: &amplitudes.values) { raw in
                let values = raw.bindMemory(to: Float.self)
                for zone in 0..<min(10, values.count) where zones & (1 << zone) != 0 {
                    values[zone] = Float(((amps >> (3 * UInt32(zone))) & 7) + 1) / 8
                }
            }
            trigger.setModeVibration(amplitudes: amplitudes, frequency: Float(p[8]) / 255)

        default: // 0x00 / 0x05: off or reset
            trigger.setModeOff()
        }
    }

    // MARK: - Light bar and player LEDs

    func applyLightBar(r: UInt8, g: UInt8, b: UInt8) {
        queue.async {
            guard self.lightBarEnabled, let light = self.controller?.light else { return }
            light.color = GCColor(red: Float(r) / 255, green: Float(g) / 255, blue: Float(b) / 255)
        }
    }

    func applyPlayerIndex(_ index: UInt8) {
        queue.async {
            guard let controller = self.controller else { return }
            controller.playerIndex = GCControllerPlayerIndex(rawValue: Int(index) - 1) ?? .index1
        }
    }

    // MARK: - Haptics

    /// PS5 games send DualSense haptics as audio; play its loudness on the rumble motors.
    func handleHaptics(_ samples: UnsafeBufferPointer<Int16>, frames: Int) {
        guard frames > 0 else { return }
        var sumLeft = 0, sumRight = 0
        for i in 0..<frames {
            sumLeft += abs(Int(samples[2 * i]))
            sumRight += abs(Int(samples[2 * i + 1]))
        }
        // Average amplitude (0–32767) → rumble level (0–255), boosted like chiaki-ng.
        let left = min(255, (sumLeft / frames) * 2 / 128)
        let right = min(255, (sumRight / frames) * 2 / 128)
        queue.async {
            self.lastHaptics = CACurrentMediaTime()
            if left < 3 && right < 3 {
                if self.hapticsActive {
                    self.hapticsActive = false
                    self.rumble.set(left: 0, right: 0)
                }
                return
            }
            self.hapticsActive = true
            self.rumble.set(left: UInt8(left), right: UInt8(right))
            self.startWatchdog()
        }
    }

    /// Stops the motors if haptics audio stops arriving.
    private func startWatchdog() {
        guard watchdog == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if self.hapticsActive && CACurrentMediaTime() - self.lastHaptics > 0.12 {
                self.hapticsActive = false
                self.rumble.set(left: 0, right: 0)
            }
        }
        timer.resume()
        watchdog = timer
    }
}
