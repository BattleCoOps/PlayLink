import CoreHaptics
import GameController

/// Plays the console's rumble on the controller's left and right motors.
final class ControllerRumble: @unchecked Sendable {
    private let queue = DispatchQueue(label: "PlayLink.Rumble")
    private var engines: [CHHapticEngine] = []
    private var players: [CHHapticAdvancedPatternPlayer?] = []
    private var levels: [UInt8] = []

    func attach(_ controller: GCController?) {
        queue.async { [weak self] in
            self?.stopAll()
            guard let self, let haptics = controller?.haptics else { return }
            let supported = haptics.supportedLocalities
            let localities: [GCHapticsLocality] =
                supported.contains(.leftHandle) && supported.contains(.rightHandle)
                ? [.leftHandle, .rightHandle] : [.default]
            self.engines = localities.compactMap { locality in
                guard let engine = haptics.createEngine(withLocality: locality) else { return nil }
                engine.playsHapticsOnly = true
                engine.resetHandler = { [weak engine] in try? engine?.start() }
                do {
                    try engine.start()
                    return engine
                } catch {
                    return nil
                }
            }
            self.players = Array(repeating: nil, count: self.engines.count)
            self.levels = Array(repeating: 0, count: self.engines.count)
            if !self.engines.isEmpty {
                LogStore.shared.add("Rumble: \(self.engines.count) motor(s)")
            }
        }
    }

    /// left / right: 0–255 from the console.
    func set(left: UInt8, right: UInt8) {
        queue.async { [weak self] in
            guard let self, !self.engines.isEmpty else { return }
            let values: [UInt8] = self.engines.count >= 2 ? [left, right] : [max(left, right)]
            for (index, value) in values.enumerated() where index < self.engines.count {
                self.apply(value, at: index)
            }
        }
    }

    func detach() {
        queue.async { [weak self] in self?.stopAll() }
    }

    private func apply(_ value: UInt8, at index: Int) {
        guard levels[index] != value else { return }
        levels[index] = value
        let intensity = Float(value) / 255

        if value == 0 {
            try? players[index]?.stop(atTime: CHHapticTimeImmediate)
            players[index] = nil
            return
        }
        if let player = players[index] {
            let parameter = CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: intensity, relativeTime: 0)
            try? player.sendParameters([parameter], atTime: CHHapticTimeImmediate)
            return
        }
        do {
            let event = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4),
                ],
                relativeTime: 0, duration: 30)
            let pattern = try CHHapticPattern(events: [event], parameters: [
                CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: intensity, relativeTime: 0),
            ])
            let player = try engines[index].makeAdvancedPlayer(with: pattern)
            player.loopEnabled = true
            try player.start(atTime: CHHapticTimeImmediate)
            players[index] = player
        } catch {
            LogStore.shared.add("Rumble error: \(error.localizedDescription)", level: 2)
        }
    }

    private func stopAll() {
        for player in players { try? player?.stop(atTime: CHHapticTimeImmediate) }
        for engine in engines { engine.stop(completionHandler: nil) }
        players = []
        engines = []
        levels = []
    }
}
