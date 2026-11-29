import ChiakiLib
import GameController

/// One snapshot of a controller: buttons, triggers and sticks in the PlayStation's format.
struct PadState: Equatable {
    var buttons: UInt32 = 0
    var l2: UInt8 = 0
    var r2: UInt8 = 0
    var lx: Int16 = 0
    var ly: Int16 = 0
    var rx: Int16 = 0
    var ry: Int16 = 0

    /// Combines a physical controller and the on-screen controller.
    static func merge(_ a: PadState, _ b: PadState) -> PadState {
        func pick(_ x1: Int16, _ y1: Int16, _ x2: Int16, _ y2: Int16) -> (Int16, Int16) {
            let m1 = Int(x1) * Int(x1) + Int(y1) * Int(y1)
            let m2 = Int(x2) * Int(x2) + Int(y2) * Int(y2)
            return m2 > m1 ? (x2, y2) : (x1, y1)
        }
        let left = pick(a.lx, a.ly, b.lx, b.ly)
        let right = pick(a.rx, a.ry, b.rx, b.ry)
        return PadState(buttons: a.buttons | b.buttons, l2: max(a.l2, b.l2), r2: max(a.r2, b.r2),
                        lx: left.0, ly: left.1, rx: right.0, ry: right.1)
    }
}

/// Reads the connected physical controller (DualSense, DualShock 4, Xbox, MFi, Backbone…).
final class ControllerInput {
    var onChange: ((PadState) -> Void)?
    /// Finger on the DualSense touchpad: (index 0/1, x 0-1919, y 0-941) or nil when lifted.
    var onTouch: ((Int, (UInt16, UInt16)?) -> Void)?
    /// gyro (rad/s) and acceleration (g)
    var onMotion: ((SIMD3<Float>, SIMD3<Float>) -> Void)?
    /// L3 + R3 together (opens the stream menu).
    var onMenuChord: (() -> Void)?
    var onControllerChange: ((GCController?) -> Void)?

    var settings = ControlSettings()
    private var observers: [NSObjectProtocol] = []
    private(set) weak var controller: GCController?
    private var chordFired = false
    private var touchActive = [false, false]

    var controllerName: String? {
        guard let controller else { return nil }
        return controller.vendorName ?? controller.productCategory
    }

    var isDualSense: Bool { controller?.extendedGamepad is GCDualSenseGamepad }

    func start() {
        GCController.shouldMonitorBackgroundEvents = false
        attach(GCController.current ?? GCController.controllers().first(where: { $0.extendedGamepad != nil }))
        observers.append(NotificationCenter.default.addObserver(
            forName: .GCControllerDidBecomeCurrent, object: nil, queue: .main) { [weak self] note in
            self?.attach(note.object as? GCController)
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            if self?.controller == nil { self?.attach(note.object as? GCController) }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
            guard let self, (note.object as? GCController) === self.controller else { return }
            self.controller = nil
            self.onChange?(PadState())
            self.onControllerChange?(nil)
            self.attach(GCController.controllers().first(where: { $0.extendedGamepad != nil }))
        })
    }

    func stop() {
        controller?.extendedGamepad?.valueChangedHandler = nil
        controller?.motion?.valueChangedHandler = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    private func attach(_ controller: GCController?) {
        guard let controller, let pad = controller.extendedGamepad else { return }
        self.controller?.extendedGamepad?.valueChangedHandler = nil
        self.controller?.motion?.valueChangedHandler = nil
        self.controller = controller
        LogStore.shared.add("Controller: \(controller.vendorName ?? controller.productCategory)")
        pad.valueChangedHandler = { [weak self] pad, _ in
            self?.read(pad)
        }
        attachMotion(controller)
        onControllerChange?(controller)
        read(pad)
    }

    func refreshMotion() {
        if let controller { attachMotion(controller) }
    }

    private func attachMotion(_ controller: GCController) {
        guard let motion = controller.motion else { return }
        guard settings.motion else {
            motion.valueChangedHandler = nil
            if motion.sensorsRequireManualActivation { motion.sensorsActive = false }
            return
        }
        if motion.sensorsRequireManualActivation { motion.sensorsActive = true }
        motion.valueChangedHandler = { [weak self] motion in
            let rate = motion.rotationRate
            let gyro = SIMD3<Float>(Float(rate.x), Float(rate.y), Float(rate.z))
            let accel: SIMD3<Float>
            if motion.hasGravityAndUserAcceleration {
                accel = SIMD3<Float>(Float(motion.gravity.x + motion.userAcceleration.x),
                                     Float(motion.gravity.y + motion.userAcceleration.y),
                                     Float(motion.gravity.z + motion.userAcceleration.z))
            } else {
                accel = SIMD3<Float>(Float(motion.acceleration.x), Float(motion.acceleration.y), Float(motion.acceleration.z))
            }
            self?.onMotion?(gyro, accel)
        }
    }

    private func read(_ pad: GCExtendedGamepad) {
        var state = PadState()
        func set(_ pressed: Bool, _ button: ChiakiControllerButton) {
            if pressed { state.buttons |= button.rawValue }
        }
        let confirm = settings.swapConfirm ? CHIAKI_CONTROLLER_BUTTON_MOON : CHIAKI_CONTROLLER_BUTTON_CROSS
        let back = settings.swapConfirm ? CHIAKI_CONTROLLER_BUTTON_CROSS : CHIAKI_CONTROLLER_BUTTON_MOON
        set(pad.buttonA.isPressed, confirm)
        set(pad.buttonB.isPressed, back)
        set(pad.buttonX.isPressed, CHIAKI_CONTROLLER_BUTTON_BOX)
        set(pad.buttonY.isPressed, CHIAKI_CONTROLLER_BUTTON_PYRAMID)
        set(pad.dpad.left.isPressed, CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT)
        set(pad.dpad.right.isPressed, CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT)
        set(pad.dpad.up.isPressed, CHIAKI_CONTROLLER_BUTTON_DPAD_UP)
        set(pad.dpad.down.isPressed, CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN)
        set(pad.leftShoulder.isPressed, CHIAKI_CONTROLLER_BUTTON_L1)
        set(pad.rightShoulder.isPressed, CHIAKI_CONTROLLER_BUTTON_R1)

        let l3 = pad.leftThumbstickButton?.isPressed ?? false
        let r3 = pad.rightThumbstickButton?.isPressed ?? false
        let options = pad.buttonMenu.isPressed
        let share = pad.buttonOptions?.isPressed ?? false

        if settings.chords && l3 && r3 {
            // L3 + R3: open the stream menu instead of pressing both sticks.
            if !chordFired {
                chordFired = true
                DispatchQueue.main.async { [weak self] in self?.onMenuChord?() }
            }
        } else {
            if !(l3 || r3) { chordFired = false }
            set(l3, CHIAKI_CONTROLLER_BUTTON_L3)
            set(r3, CHIAKI_CONTROLLER_BUTTON_R3)
        }

        var home = pad.buttonHome?.isPressed ?? false
        if settings.chords && pad.buttonHome == nil && options && share {
            // Controllers without a home button: Options + Share = PS button.
            home = true
        } else {
            set(options, CHIAKI_CONTROLLER_BUTTON_OPTIONS)
            set(share, CHIAKI_CONTROLLER_BUTTON_SHARE)
        }
        set(home, CHIAKI_CONTROLLER_BUTTON_PS)

        if let dualSense = pad as? GCDualSenseGamepad {
            set(dualSense.touchpadButton.isPressed, CHIAKI_CONTROLLER_BUTTON_TOUCHPAD)
            readTouch(0, dualSense.touchpadPrimary)
            readTouch(1, dualSense.touchpadSecondary)
        } else if let dualShock = pad as? GCDualShockGamepad {
            set(dualShock.touchpadButton.isPressed, CHIAKI_CONTROLLER_BUTTON_TOUCHPAD)
            readTouch(0, dualShock.touchpadPrimary)
            readTouch(1, dualShock.touchpadSecondary)
        }

        let deadzone = Float(settings.deadzone)
        func axis(_ value: Float) -> Int16 {
            let magnitude = abs(value)
            guard magnitude > deadzone else { return 0 }
            let scaled = (magnitude - deadzone) / (1 - deadzone)
            return Int16(max(-1, min(1, value < 0 ? -scaled : scaled)) * 32767)
        }
        func trigger(_ value: Float) -> UInt8 { UInt8(max(0, min(1, value)) * 255) }

        state.l2 = trigger(pad.leftTrigger.value)
        state.r2 = trigger(pad.rightTrigger.value)
        state.lx = axis(pad.leftThumbstick.xAxis.value)
        state.ly = axis(-pad.leftThumbstick.yAxis.value)
        state.rx = axis(pad.rightThumbstick.xAxis.value)
        let ry = pad.rightThumbstick.yAxis.value
        state.ry = axis(settings.invertRightY ? ry : -ry)
        onChange?(state)
    }

    private func readTouch(_ index: Int, _ pad: GCControllerDirectionPad) {
        let x = pad.xAxis.value
        let y = pad.yAxis.value
        let touching = x != 0 || y != 0
        if touching {
            let px = UInt16(max(0, min(1919, (x + 1) / 2 * 1919)))
            let py = UInt16(max(0, min(941, (1 - (y + 1) / 2) * 941)))
            touchActive[index] = true
            onTouch?(index, (px, py))
        } else if touchActive[index] {
            touchActive[index] = false
            onTouch?(index, nil)
        }
    }
}
