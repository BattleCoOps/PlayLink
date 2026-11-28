import ChiakiLib
import GameController

/// Reads the connected controller and converts it to the PlayStation's controller state.
final class ControllerInput {
    /// buttons, l2, r2, left x/y, right x/y
    var onChange: ((UInt32, UInt8, UInt8, Int16, Int16, Int16, Int16) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private weak var gamepad: GCExtendedGamepad?
    let rumble: ControllerRumble

    init(rumble: ControllerRumble) {
        self.rumble = rumble
    }

    func start() {
        GCController.shouldMonitorBackgroundEvents = false
        attach(GCController.current ?? GCController.controllers().first)
        observers.append(NotificationCenter.default.addObserver(
            forName: .GCControllerDidBecomeCurrent, object: nil, queue: .main) { [weak self] note in
            self?.attach(note.object as? GCController)
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            if self?.gamepad == nil { self?.attach(note.object as? GCController) }
        })
    }

    func stop() {
        rumble.detach()
        gamepad?.valueChangedHandler = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    var controllerName: String? {
        guard let controller = gamepad?.controller else { return nil }
        return controller.vendorName ?? controller.productCategory
    }

    private func attach(_ controller: GCController?) {
        guard let pad = controller?.extendedGamepad else { return }
        gamepad?.valueChangedHandler = nil
        gamepad = pad
        rumble.attach(controller)
        LogStore.shared.add("Controller: \(controller?.vendorName ?? "unknown")")
        pad.valueChangedHandler = { [weak self] pad, _ in
            self?.send(pad)
        }
        send(pad)
    }

    private func send(_ pad: GCExtendedGamepad) {
        var buttons: UInt32 = 0
        func set(_ pressed: Bool, _ button: ChiakiControllerButton) {
            if pressed { buttons |= button.rawValue }
        }
        set(pad.buttonA.isPressed, CHIAKI_CONTROLLER_BUTTON_CROSS)
        set(pad.buttonB.isPressed, CHIAKI_CONTROLLER_BUTTON_MOON)
        set(pad.buttonX.isPressed, CHIAKI_CONTROLLER_BUTTON_BOX)
        set(pad.buttonY.isPressed, CHIAKI_CONTROLLER_BUTTON_PYRAMID)
        set(pad.dpad.left.isPressed, CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT)
        set(pad.dpad.right.isPressed, CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT)
        set(pad.dpad.up.isPressed, CHIAKI_CONTROLLER_BUTTON_DPAD_UP)
        set(pad.dpad.down.isPressed, CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN)
        set(pad.leftShoulder.isPressed, CHIAKI_CONTROLLER_BUTTON_L1)
        set(pad.rightShoulder.isPressed, CHIAKI_CONTROLLER_BUTTON_R1)
        set(pad.leftThumbstickButton?.isPressed ?? false, CHIAKI_CONTROLLER_BUTTON_L3)
        set(pad.rightThumbstickButton?.isPressed ?? false, CHIAKI_CONTROLLER_BUTTON_R3)
        set(pad.buttonMenu.isPressed, CHIAKI_CONTROLLER_BUTTON_OPTIONS)
        set(pad.buttonOptions?.isPressed ?? false, CHIAKI_CONTROLLER_BUTTON_SHARE)
        set(pad.buttonHome?.isPressed ?? false, CHIAKI_CONTROLLER_BUTTON_PS)
        if let dualSense = pad as? GCDualSenseGamepad {
            set(dualSense.touchpadButton.isPressed, CHIAKI_CONTROLLER_BUTTON_TOUCHPAD)
        } else if let dualShock = pad as? GCDualShockGamepad {
            set(dualShock.touchpadButton.isPressed, CHIAKI_CONTROLLER_BUTTON_TOUCHPAD)
        }

        func axis(_ value: Float) -> Int16 { Int16(max(-1, min(1, value)) * 32767) }
        func trigger(_ value: Float) -> UInt8 { UInt8(max(0, min(1, value)) * 255) }

        onChange?(buttons,
                  trigger(pad.leftTrigger.value), trigger(pad.rightTrigger.value),
                  axis(pad.leftThumbstick.xAxis.value), axis(-pad.leftThumbstick.yAxis.value),
                  axis(pad.rightThumbstick.xAxis.value), axis(-pad.rightThumbstick.yAxis.value))
    }
}
