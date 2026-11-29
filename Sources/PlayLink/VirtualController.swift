import ChiakiLib
import SwiftUI

/// State of the on-screen controller. Views update it; the session sends it.
final class VirtualPad {
    private(set) var state = PadState()
    var onChange: ((PadState) -> Void)?
    var touchBegin: ((UInt16, UInt16) -> Int)?
    var touchMove: ((Int, UInt16, UInt16) -> Void)?
    var touchEnd: ((Int) -> Void)?
    var haptics = true

    func set(_ button: ChiakiControllerButton, _ pressed: Bool) {
        let bit = button.rawValue
        let wasPressed = state.buttons & bit != 0
        guard wasPressed != pressed else { return }
        if pressed {
            state.buttons |= bit
            if haptics { Theme.haptic(.light) }
        } else {
            state.buttons &= ~bit
        }
        onChange?(state)
    }

    func tap(_ button: ChiakiControllerButton) {
        set(button, true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.set(button, false) }
    }

    func setTrigger(left: Bool, pressed: Bool) {
        let value: UInt8 = pressed ? 255 : 0
        if left {
            guard state.l2 != value else { return }
            state.l2 = value
        } else {
            guard state.r2 != value else { return }
            state.r2 = value
        }
        if pressed && haptics { Theme.haptic(.light) }
        onChange?(state)
    }

    /// x, y in -1…1 (y down).
    func setStick(left: Bool, x: CGFloat, y: CGFloat) {
        let ix = Int16(max(-1, min(1, x)) * 32767)
        let iy = Int16(max(-1, min(1, y)) * 32767)
        if left { state.lx = ix; state.ly = iy } else { state.rx = ix; state.ry = iy }
        onChange?(state)
    }

    func reset() {
        state = PadState()
        onChange?(state)
    }
}

/// The full on-screen controller, drawn from the active layout.
struct VirtualControllerOverlay: View {
    let pad: VirtualPad
    let layout: ControllerLayout
    let opacity: Double
    let scale: Double

    var body: some View {
        GeometryReader { geo in
            let s = ControllerLayout.screenScale(height: geo.size.height, userScale: scale)
            ZStack {
                ForEach(layout.controls.filter { !$0.hidden }) { placement in
                    let unit = s * CGFloat(placement.scale)
                    ControlView(kind: placement.kind, pad: pad, unit: unit)
                        .frame(width: placement.kind.baseSize.width * unit, height: placement.kind.baseSize.height * unit)
                        .position(x: placement.x * geo.size.width, y: placement.y * geo.size.height)
                }
            }
        }
        .opacity(opacity)
    }
}

/// One on-screen control. `unit` is the point scale for this control.
struct ControlView: View {
    let kind: ControlKind
    let pad: VirtualPad
    let unit: CGFloat

    var body: some View {
        switch kind {
        case .l2: PillButton(title: "L2", pad: pad, trigger: .left)
        case .l1: PillButton(title: "L1", pad: pad, button: CHIAKI_CONTROLLER_BUTTON_L1)
        case .r2: PillButton(title: "R2", pad: pad, trigger: .right)
        case .r1: PillButton(title: "R1", pad: pad, button: CHIAKI_CONTROLLER_BUTTON_R1)
        case .touchpad: TouchpadStrip(pad: pad)
        case .dpad: DPadView(pad: pad)
        case .leftStick: StickView(pad: pad, left: true)
        case .rightStick: StickView(pad: pad, left: false)
        case .faceButtons: FaceButtons(pad: pad, size: 52 * unit)
        case .share: SmallButton(systemName: "square.and.arrow.up", pad: pad, button: CHIAKI_CONTROLLER_BUTTON_SHARE)
        case .ps: SmallButton(systemName: "circle.circle", pad: pad, button: CHIAKI_CONTROLLER_BUTTON_PS)
        case .options: SmallButton(systemName: "line.3.horizontal", pad: pad, button: CHIAKI_CONTROLLER_BUTTON_OPTIONS)
        case .l3: PillButton(title: "L3", pad: pad, button: CHIAKI_CONTROLLER_BUTTON_L3)
        case .r3: PillButton(title: "R3", pad: pad, button: CHIAKI_CONTROLLER_BUTTON_R3)
        case .touchpadButton: PillButton(title: "TOUCH", pad: pad, button: CHIAKI_CONTROLLER_BUTTON_TOUCHPAD)
        }
    }
}

// MARK: - Pieces

private let controlFill = Color.white.opacity(0.14)
private let controlStroke = Color.white.opacity(0.45)
private let controlPressed = Theme.accent.opacity(0.55)

private struct PillButton: View {
    enum TriggerSide { case left, right }
    let title: String
    let pad: VirtualPad
    var button: ChiakiControllerButton? = nil
    var trigger: TriggerSide? = nil
    @State var pressed = false

    var body: some View {
        Text(title)
            .font(.system(.subheadline, design: .rounded).weight(.bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(pressed ? controlPressed : controlFill, in: Capsule())
            .overlay(Capsule().stroke(controlStroke, lineWidth: 1.5))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !pressed else { return }
                    pressed = true
                    press(true)
                }
                .onEnded { _ in
                    pressed = false
                    press(false)
                })
    }

    private func press(_ down: Bool) {
        if let trigger {
            pad.setTrigger(left: trigger == .left, pressed: down)
        } else if let button {
            pad.set(button, down)
        }
    }
}

private struct SmallButton: View {
    let systemName: String
    let pad: VirtualPad
    let button: ChiakiControllerButton
    @State var pressed = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(pressed ? controlPressed : controlFill, in: Circle())
            .overlay(Circle().stroke(controlStroke, lineWidth: 1.5))
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !pressed else { return }
                    pressed = true
                    pad.set(button, true)
                }
                .onEnded { _ in
                    pressed = false
                    pad.set(button, false)
                })
    }
}

private struct FaceButtons: View {
    let pad: VirtualPad
    let size: CGFloat

    var body: some View {
        GeometryReader { geo in
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let d = geo.size.width / 2 - size / 2
            ZStack {
                FaceButton(symbol: .triangle, pad: pad, button: CHIAKI_CONTROLLER_BUTTON_PYRAMID)
                    .frame(width: size, height: size).position(x: c.x, y: c.y - d)
                FaceButton(symbol: .circle, pad: pad, button: CHIAKI_CONTROLLER_BUTTON_MOON)
                    .frame(width: size, height: size).position(x: c.x + d, y: c.y)
                FaceButton(symbol: .cross, pad: pad, button: CHIAKI_CONTROLLER_BUTTON_CROSS)
                    .frame(width: size, height: size).position(x: c.x, y: c.y + d)
                FaceButton(symbol: .square, pad: pad, button: CHIAKI_CONTROLLER_BUTTON_BOX)
                    .frame(width: size, height: size).position(x: c.x - d, y: c.y)
            }
        }
    }
}

private struct FaceButton: View {
    enum Symbol { case cross, circle, square, triangle }
    let symbol: Symbol
    let pad: VirtualPad
    let button: ChiakiControllerButton
    @State var pressed = false

    var body: some View {
        ZStack {
            Circle().fill(pressed ? controlPressed : controlFill)
            Circle().stroke(controlStroke, lineWidth: 1.5)
            glyph
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .padding(15)
        }
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !pressed else { return }
                pressed = true
                pad.set(button, true)
            }
            .onEnded { _ in
                pressed = false
                pad.set(button, false)
            })
    }

    private var glyph: AnyShapeStyleShape {
        AnyShapeStyleShape(symbol: symbol)
    }
}

/// Draws the four face-button glyphs.
private struct AnyShapeStyleShape: Shape {
    let symbol: FaceButton.Symbol

    func path(in rect: CGRect) -> Path {
        var p = Path()
        switch symbol {
        case .cross:
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        case .circle:
            p.addEllipse(in: rect)
        case .square:
            p.addRect(rect.insetBy(dx: 1, dy: 1))
        case .triangle:
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - rect.height * 0.08))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - rect.height * 0.08))
            p.closeSubpath()
        }
        return p
    }
}

private struct DPadView: View {
    let pad: VirtualPad
    @State var active: Set<UInt32> = []

    private let up = CHIAKI_CONTROLLER_BUTTON_DPAD_UP
    private let down = CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN
    private let left = CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT
    private let right = CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT

    var body: some View {
        GeometryReader { geo in
            let size = geo.size.width
            let arm = size / 3
            ZStack {
                arrow("chevron.up", on: active.contains(up.rawValue))
                    .frame(width: arm, height: arm).position(x: size / 2, y: arm / 2)
                arrow("chevron.down", on: active.contains(down.rawValue))
                    .frame(width: arm, height: arm).position(x: size / 2, y: size - arm / 2)
                arrow("chevron.left", on: active.contains(left.rawValue))
                    .frame(width: arm, height: arm).position(x: arm / 2, y: size / 2)
                arrow("chevron.right", on: active.contains(right.rawValue))
                    .frame(width: arm, height: arm).position(x: size - arm / 2, y: size / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let dx = value.location.x - size / 2
                    let dy = value.location.y - size / 2
                    update(dx: dx, dy: dy, deadzone: size * 0.12)
                }
                .onEnded { _ in update(dx: 0, dy: 0, deadzone: 1) })
        }
    }

    private func arrow(_ name: String, on: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(on ? controlPressed : controlFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(controlStroke, lineWidth: 1.5))
    }

    private func update(dx: CGFloat, dy: CGFloat, deadzone: CGFloat) {
        var next: Set<UInt32> = []
        if hypot(dx, dy) > deadzone {
            let angle = atan2(-dy, dx) * 180 / .pi // 0 = right, 90 = up
            if angle > 22.5 && angle < 157.5 { next.insert(up.rawValue) }
            if angle < -22.5 && angle > -157.5 { next.insert(down.rawValue) }
            if abs(angle) < 67.5 { next.insert(right.rawValue) }
            if abs(angle) > 112.5 { next.insert(left.rawValue) }
        }
        guard next != active else { return }
        for b in [up, down, left, right] {
            pad.set(b, next.contains(b.rawValue))
        }
        active = next
    }
}

private struct StickView: View {
    let pad: VirtualPad
    let left: Bool
    @State var offset: CGSize = .zero
    @State var startTime = Date()
    @State var maxTravel: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let radius = geo.size.width / 2
            ZStack {
                Circle().fill(controlFill)
                Circle().stroke(controlStroke, lineWidth: 1.5)
                Circle()
                    .fill(offset == .zero ? Color.white.opacity(0.35) : Theme.accent.opacity(0.7))
                    .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1.5))
                    .frame(width: radius * 0.9, height: radius * 0.9)
                    .offset(offset)
                Text(left ? "L3" : "R3")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
                    .offset(offset)
            }
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if offset == .zero && maxTravel == 0 { startTime = Date() }
                    var dx = value.location.x - radius
                    var dy = value.location.y - radius
                    let distance = hypot(dx, dy)
                    let limit = radius * 0.75
                    if distance > limit {
                        dx = dx / distance * limit
                        dy = dy / distance * limit
                    }
                    maxTravel = max(maxTravel, hypot(dx, dy))
                    offset = CGSize(width: dx, height: dy)
                    pad.setStick(left: left, x: dx / limit, y: dy / limit)
                }
                .onEnded { _ in
                    // A quick tap without moving clicks the stick (L3 / R3).
                    if maxTravel < 8 && Date().timeIntervalSince(startTime) < 0.25 {
                        pad.tap(left ? CHIAKI_CONTROLLER_BUTTON_L3 : CHIAKI_CONTROLLER_BUTTON_R3)
                    }
                    maxTravel = 0
                    withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { offset = .zero }
                    pad.setStick(left: left, x: 0, y: 0)
                })
        }
    }
}

/// On-screen touchpad: swipe to move a finger, tap to click.
private struct TouchpadStrip: View {
    let pad: VirtualPad
    @State var touchID: Int?
    @State var start = Date()
    @State var travel: CGFloat = 0
    @State var origin: CGPoint = .zero

    var body: some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(touchID == nil ? controlFill : controlPressed)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(controlStroke, lineWidth: 1.5))
                .overlay(Text("TOUCHPAD").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.6)))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let x = UInt16(max(0, min(1919, value.location.x / geo.size.width * 1919)))
                        let y = UInt16(max(0, min(941, value.location.y / geo.size.height * 941)))
                        if let id = touchID {
                            pad.touchMove?(id, x, y)
                            travel = max(travel, hypot(value.location.x - origin.x, value.location.y - origin.y))
                        } else {
                            start = Date()
                            origin = value.location
                            travel = 0
                            touchID = pad.touchBegin?(x, y) ?? -1
                        }
                    }
                    .onEnded { _ in
                        if let id = touchID { pad.touchEnd?(id) }
                        touchID = nil
                        if travel < 10 && Date().timeIntervalSince(start) < 0.3 {
                            pad.tap(CHIAKI_CONTROLLER_BUTTON_TOUCHPAD)
                        }
                    })
        }
    }
}
