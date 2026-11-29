import ChiakiLib
import SwiftUI
import UIKit

/// State of the on-screen controller. Views update it; the session sends it.
final class VirtualPad {
    private(set) var state = PadState()
    var onChange: ((PadState) -> Void)?
    var touchBegin: ((UInt16, UInt16) -> Int)?
    var touchMove: ((Int, UInt16, UInt16) -> Void)?
    var touchEnd: ((Int) -> Void)?
    var haptics = true

    /// Shortest press the console gets. Games read input once per frame, so a press and release
    /// that arrive together can be missed; very quick taps are held this long.
    static let minimumPress: TimeInterval = 0.07

    private lazy var feedback = UIImpactFeedbackGenerator(style: .light)
    private var pressedAt: [UInt32: TimeInterval] = [:]
    private var pendingRelease: [UInt32: DispatchWorkItem] = [:]

    func set(_ button: ChiakiControllerButton, _ pressed: Bool) {
        let bit = button.rawValue
        let wasPressed = state.buttons & bit != 0
        if pressed {
            if let pending = pendingRelease.removeValue(forKey: bit) {
                // pressed again before a held-over quick tap was released: finish that tap first
                pending.cancel()
                apply(bit, false)
            } else if wasPressed {
                return
            }
            apply(bit, true)
            pressedAt[bit] = CACurrentMediaTime()
            buzz()
        } else {
            guard wasPressed, pendingRelease[bit] == nil else { return }
            let held = CACurrentMediaTime() - (pressedAt[bit] ?? 0)
            if held >= Self.minimumPress {
                apply(bit, false)
            } else {
                let work = DispatchWorkItem { [weak self] in
                    self?.pendingRelease[bit] = nil
                    self?.apply(bit, false)
                }
                pendingRelease[bit] = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.minimumPress - held, execute: work)
            }
        }
    }

    private func apply(_ bit: UInt32, _ pressed: Bool) {
        if pressed { state.buttons |= bit } else { state.buttons &= ~bit }
        onChange?(state)
    }

    private func buzz() {
        guard haptics else { return }
        feedback.impactOccurred()
        feedback.prepare()
    }

    func tap(_ button: ChiakiControllerButton) {
        set(button, true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.set(button, false) }
    }

    private var triggerPressedAt: [Bool: TimeInterval] = [:]
    private var triggerGeneration: [Bool: Int] = [:]

    func setTrigger(left: Bool, pressed: Bool) {
        let value: UInt8 = pressed ? 255 : 0
        let current = left ? state.l2 : state.r2
        guard current != value else { return }
        triggerGeneration[left, default: 0] += 1
        if pressed {
            applyTrigger(left: left, value)
            triggerPressedAt[left] = CACurrentMediaTime()
            buzz()
            return
        }
        let held = CACurrentMediaTime() - (triggerPressedAt[left] ?? 0)
        if held >= Self.minimumPress {
            applyTrigger(left: left, 0)
        } else {
            let generation = triggerGeneration[left, default: 0]
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.minimumPress - held) { [weak self] in
                guard let self, self.triggerGeneration[left, default: 0] == generation else { return }
                self.applyTrigger(left: left, 0)
            }
        }
    }

    private func applyTrigger(left: Bool, _ value: UInt8) {
        if left { state.l2 = value } else { state.r2 = value }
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
        pendingRelease.values.forEach { $0.cancel() }
        pendingRelease.removeAll()
        triggerGeneration.removeAll()
        state = PadState()
        onChange?(state)
    }
}

/// Whether the drawn controls respond to touch (off in the layout editor, which moves them instead).
private struct ControlsInteractiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var controlsInteractive: Bool {
        get { self[ControlsInteractiveKey.self] }
        set { self[ControlsInteractiveKey.self] = newValue }
    }
}

/// A transparent UIKit view that reports touches the instant they land and lift.
/// SwiftUI gestures can hold a touch back while deciding what it is, which made quick taps
/// arrive as a press and release at the same moment, too fast for the game to notice.
struct TouchCatcher: UIViewRepresentable {
    enum Shape { case rect, circle, capsule }
    var shape: Shape = .rect
    var multiTouch = false
    var onBegin: @MainActor (Int, CGPoint) -> Void
    var onMove: @MainActor (Int, CGPoint) -> Void = { _, _ in }
    var onEnd: @MainActor (Int) -> Void

    func makeUIView(context: Context) -> TouchCatcherView {
        let view = TouchCatcherView()
        view.backgroundColor = .clear
        view.isOpaque = false
        configure(view)
        return view
    }

    func updateUIView(_ view: TouchCatcherView, context: Context) { configure(view) }

    private func configure(_ view: TouchCatcherView) {
        view.shape = shape
        view.isMultipleTouchEnabled = multiTouch
        view.onBegin = onBegin
        view.onMove = onMove
        view.onEnd = onEnd
    }
}

final class TouchCatcherView: UIView {
    var shape: TouchCatcher.Shape = .rect
    var onBegin: (@MainActor (Int, CGPoint) -> Void)?
    var onMove: (@MainActor (Int, CGPoint) -> Void)?
    var onEnd: (@MainActor (Int) -> Void)?
    private var touchIDs: [ObjectIdentifier: Int] = [:]
    private var nextID = 0

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        switch shape {
        case .rect:
            return bounds.contains(point)
        case .circle:
            let radius = min(bounds.width, bounds.height) / 2
            return hypot(point.x - bounds.midX, point.y - bounds.midY) <= radius
        case .capsule:
            return UIBezierPath(roundedRect: bounds, cornerRadius: min(bounds.width, bounds.height) / 2).contains(point)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = nextID
            nextID &+= 1
            touchIDs[ObjectIdentifier(touch)] = id
            onBegin?(id, touch.location(in: self))
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if let id = touchIDs[ObjectIdentifier(touch)] { onMove?(id, touch.location(in: self)) }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }

    private func finish(_ touches: Set<UITouch>) {
        for touch in touches {
            if let id = touchIDs.removeValue(forKey: ObjectIdentifier(touch)) { onEnd?(id) }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // never leave a button held if the controls disappear mid-press
        if window == nil && !touchIDs.isEmpty {
            let ids = Array(touchIDs.values)
            touchIDs.removeAll()
            ids.forEach { onEnd?($0) }
        }
    }
}

/// The full on-screen controller, drawn from the active layout.
struct VirtualControllerOverlay: View {
    let pad: VirtualPad
    let layout: ControllerLayout
    let opacity: Double
    let scale: Double
    var recenter: Double = 0.15

    var body: some View {
        GeometryReader { geo in
            let s = ControllerLayout.screenScale(height: geo.size.height, userScale: scale)
            let floating = layout.stickMode == .floating
            ZStack {
                // Floating-stick areas go underneath, so buttons inside an area still work.
                if floating {
                    ForEach([true, false], id: \.self) { left in
                        if let stick = layout.controls.first(where: { $0.kind == (left ? .leftStick : .rightStick) && !$0.hidden }) {
                            FloatingStickArea(left: left,
                                              area: layout.zoneRect(left: left, in: geo.size),
                                              diameter: stick.kind.baseSize.width * s * CGFloat(stick.scale),
                                              restingCenter: CGPoint(x: stick.x * geo.size.width, y: stick.y * geo.size.height),
                                              pad: pad,
                                              recenter: recenter)
                        }
                    }
                }
                ForEach(layout.controls.filter { !$0.hidden && !(floating && $0.kind.isStick) }) { placement in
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

extension ControlKind {
    var isStick: Bool { self == .leftStick || self == .rightStick }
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
        case .faceButtons: FaceButtons(pad: pad, size: 41.6 * unit)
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
    @State var touches: Set<Int> = []
    @Environment(\.controlsInteractive) private var interactive

    var body: some View {
        Text(title)
            .font(.system(.subheadline, design: .rounded).weight(.bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(touches.isEmpty ? controlFill : controlPressed, in: Capsule())
            .overlay(Capsule().stroke(controlStroke, lineWidth: 1.5))
            .overlay {
                if interactive {
                    TouchCatcher(shape: .capsule, onBegin: { id, _ in
                        let first = touches.isEmpty
                        touches.insert(id)
                        if first { press(true) }
                    }, onEnd: { id in
                        guard touches.remove(id) != nil, touches.isEmpty else { return }
                        press(false)
                    })
                }
            }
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
    @State var touches: Set<Int> = []
    @Environment(\.controlsInteractive) private var interactive

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(touches.isEmpty ? controlFill : controlPressed, in: Circle())
            .overlay(Circle().stroke(controlStroke, lineWidth: 1.5))
            .overlay {
                if interactive {
                    TouchCatcher(shape: .circle, onBegin: { id, _ in
                        let first = touches.isEmpty
                        touches.insert(id)
                        if first { pad.set(button, true) }
                    }, onEnd: { id in
                        guard touches.remove(id) != nil, touches.isEmpty else { return }
                        pad.set(button, false)
                    })
                }
            }
    }
}

/// The four face buttons. One touch area covers the whole diamond so a thumb can slide from
/// one button to the next, like on a real controller.
private struct FaceButtons: View {
    let pad: VirtualPad
    let size: CGFloat
    /// Which button each finger is on.
    @State var fingers: [Int: UInt32] = [:]
    @Environment(\.controlsInteractive) private var interactive

    private static let order: [(FaceButton.Symbol, ChiakiControllerButton)] = [
        (.triangle, CHIAKI_CONTROLLER_BUTTON_PYRAMID),
        (.circle, CHIAKI_CONTROLLER_BUTTON_MOON),
        (.cross, CHIAKI_CONTROLLER_BUTTON_CROSS),
        (.square, CHIAKI_CONTROLLER_BUTTON_BOX),
    ]

    var body: some View {
        GeometryReader { geo in
            let centers = Self.centers(in: geo.size, buttonSize: size)
            ZStack {
                ForEach(0..<4, id: \.self) { index in
                    let (symbol, button) = Self.order[index]
                    FaceButton(symbol: symbol, pressed: fingers.values.contains(button.rawValue), inset: size * 0.29)
                        .frame(width: size, height: size)
                        .position(centers[index])
                }
                if interactive {
                    TouchCatcher(shape: .rect, multiTouch: true, onBegin: { id, point in
                        move(finger: id, to: button(at: point, centers: centers))
                    }, onMove: { id, point in
                        move(finger: id, to: button(at: point, centers: centers))
                    }, onEnd: { id in
                        move(finger: id, to: nil)
                    })
                }
            }
        }
    }

    private static func centers(in area: CGSize, buttonSize: CGFloat) -> [CGPoint] {
        let c = CGPoint(x: area.width / 2, y: area.height / 2)
        let d = area.width / 2 - buttonSize / 2
        return [CGPoint(x: c.x, y: c.y - d), CGPoint(x: c.x + d, y: c.y),
                CGPoint(x: c.x, y: c.y + d), CGPoint(x: c.x - d, y: c.y)]
    }

    /// The button under a finger: the nearest one, if the finger is on it or just beside it.
    private func button(at point: CGPoint, centers: [CGPoint]) -> UInt32? {
        var best: (index: Int, distance: CGFloat)?
        for (index, center) in centers.enumerated() {
            let distance = hypot(point.x - center.x, point.y - center.y)
            if distance <= size * 0.62, distance < (best?.distance ?? .infinity) { best = (index, distance) }
        }
        return best.map { Self.order[$0.index].1.rawValue }
    }

    private func move(finger: Int, to newButton: UInt32?) {
        let old = fingers[finger]
        guard old != newButton else { return }
        if let newButton { fingers[finger] = newButton } else { fingers.removeValue(forKey: finger) }
        if let old, !fingers.values.contains(old) {
            pad.set(ChiakiControllerButton(rawValue: old), false)
        }
        if let newButton, old != newButton, fingers.values.filter({ $0 == newButton }).count == 1 {
            pad.set(ChiakiControllerButton(rawValue: newButton), true)
        }
    }
}

private struct FaceButton: View {
    enum Symbol { case cross, circle, square, triangle }
    let symbol: Symbol
    let pressed: Bool
    let inset: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(pressed ? controlPressed : controlFill)
            Circle().stroke(controlStroke, lineWidth: 1.5)
            AnyShapeStyleShape(symbol: symbol)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .padding(inset)
        }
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
    @State var finger: Int?
    @Environment(\.controlsInteractive) private var interactive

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
                if interactive {
                    TouchCatcher(shape: .rect, onBegin: { id, point in
                        finger = id
                        update(dx: point.x - size / 2, dy: point.y - size / 2, deadzone: size * 0.12)
                    }, onMove: { id, point in
                        guard id == finger else { return }
                        update(dx: point.x - size / 2, dy: point.y - size / 2, deadzone: size * 0.12)
                    }, onEnd: { id in
                        guard id == finger else { return }
                        finger = nil
                        update(dx: 0, dy: 0, deadzone: 1)
                    })
                }
            }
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
        // release first, then press, so the pad never shows two opposite directions at once
        for b in [up, down, left, right] where active.contains(b.rawValue) && !next.contains(b.rawValue) {
            pad.set(b, false)
        }
        for b in [up, down, left, right] where next.contains(b.rawValue) && !active.contains(b.rawValue) {
            pad.set(b, true)
        }
        active = next
    }
}

private struct StickView: View {
    let pad: VirtualPad
    let left: Bool
    @State var offset: CGSize = .zero
    @State var finger: Int?
    @State var startTime = Date()
    @State var maxTravel: CGFloat = 0
    @Environment(\.controlsInteractive) private var interactive

    var body: some View {
        GeometryReader { geo in
            let radius = geo.size.width / 2
            ZStack {
                StickFace(radius: radius, offset: offset, active: finger != nil, label: left ? "L3" : "R3")
                if interactive {
                    TouchCatcher(shape: .circle, onBegin: { id, point in
                        guard finger == nil else { return }
                        finger = id
                        startTime = Date()
                        maxTravel = 0
                        move(to: point, radius: radius)
                    }, onMove: { id, point in
                        guard id == finger else { return }
                        move(to: point, radius: radius)
                    }, onEnd: { id in
                        guard id == finger else { return }
                        finger = nil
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
    }

    private func move(to point: CGPoint, radius: CGFloat) {
        var dx = point.x - radius
        var dy = point.y - radius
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
}

/// On-screen touchpad: swipe to move a finger, tap to click.
private struct TouchpadStrip: View {
    let pad: VirtualPad
    @State var finger: Int?
    @State var touchID: Int?
    @State var start = Date()
    @State var travel: CGFloat = 0
    @State var origin: CGPoint = .zero
    @Environment(\.controlsInteractive) private var interactive

    var body: some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(finger == nil ? controlFill : controlPressed)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(controlStroke, lineWidth: 1.5))
                .overlay(Text("TOUCHPAD").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.6)))
                .overlay {
                    if interactive {
                        TouchCatcher(shape: .rect, onBegin: { id, point in
                            guard finger == nil else { return }
                            finger = id
                            start = Date()
                            origin = point
                            travel = 0
                            let (x, y) = position(point, in: geo.size)
                            touchID = pad.touchBegin?(x, y) ?? -1
                        }, onMove: { id, point in
                            guard id == finger else { return }
                            let (x, y) = position(point, in: geo.size)
                            if let touchID, touchID >= 0 { pad.touchMove?(touchID, x, y) }
                            travel = max(travel, hypot(point.x - origin.x, point.y - origin.y))
                        }, onEnd: { id in
                            guard id == finger else { return }
                            finger = nil
                            if let touchID, touchID >= 0 { pad.touchEnd?(touchID) }
                            touchID = nil
                            if travel < 10 && Date().timeIntervalSince(start) < 0.3 {
                                pad.tap(CHIAKI_CONTROLLER_BUTTON_TOUCHPAD)
                            }
                        })
                    }
                }
        }
    }

    private func position(_ point: CGPoint, in size: CGSize) -> (UInt16, UInt16) {
        let x = UInt16(max(0, min(1919, point.x / max(size.width, 1) * 1919)))
        let y = UInt16(max(0, min(941, point.y / max(size.height, 1) * 941)))
        return (x, y)
    }
}

/// How a stick looks: the ring and the thumb knob.
private struct StickFace: View {
    let radius: CGFloat
    let offset: CGSize
    let active: Bool
    let label: String

    var body: some View {
        ZStack {
            Circle().fill(controlFill)
            Circle().stroke(controlStroke, lineWidth: 1.5)
            Circle()
                .fill(active ? Theme.accent.opacity(0.7) : Color.white.opacity(0.35))
                .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1.5))
                .frame(width: radius * 0.9, height: radius * 0.9)
                .offset(offset)
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.6))
                .offset(offset)
        }
    }
}

// MARK: - Floating sticks

/// One floating stick: where its center sits and where the thumb is.
///
/// The stick appears centered under the thumb. While the thumb stays within the recenter zone
/// (a fraction of the stick's travel) it gives no input and the stick's center slowly drifts
/// under the thumb, so a resting thumb never leaves the stick slightly pushed. Past the zone,
/// input starts from zero at its edge, so there's no jump.
@MainActor
final class FloatingStickModel: ObservableObject {
    @Published private(set) var center: CGPoint?
    @Published private(set) var knob: CGSize = .zero

    let left: Bool
    private weak var pad: VirtualPad?
    private var finger: CGPoint = .zero
    private var travel: CGFloat = 44
    private var recenter: CGFloat = 0.15
    private var timer: Timer?
    private var lastTick: CFTimeInterval = 0
    private var sent = CGPoint.zero

    // tap tracking for clicking the stick (double-tap = L3 / R3)
    private var touchStart: (point: CGPoint, time: CFTimeInterval) = (.zero, 0)
    private var moved: CGFloat = 0
    private var lastQuickTap: CFTimeInterval = 0

    /// Seconds for the stick to cover most of the gap to a resting thumb.
    private static let driftTime: CFTimeInterval = 0.35

    init(left: Bool) { self.left = left }

    func begin(at point: CGPoint, pad: VirtualPad, travel: CGFloat, recenter: CGFloat) {
        self.pad = pad
        self.travel = max(10, travel)
        self.recenter = min(0.6, max(0, recenter))
        center = point
        finger = point
        touchStart = (point, CACurrentMediaTime())
        moved = 0
        update(elapsed: 0)
        lastTick = CACurrentMediaTime()
        timer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func move(to point: CGPoint) {
        guard center != nil else { return }
        finger = point
        moved = max(moved, hypot(point.x - touchStart.point.x, point.y - touchStart.point.y))
        update(elapsed: 0)
    }

    func end() {
        timer?.invalidate()
        timer = nil
        guard center != nil else { return }
        let now = CACurrentMediaTime()
        if moved < 10 && now - touchStart.time < 0.25 {
            // two quick taps in a row click the stick
            if now - lastQuickTap < 0.35 {
                pad?.tap(left ? CHIAKI_CONTROLLER_BUTTON_L3 : CHIAKI_CONTROLLER_BUTTON_R3)
                lastQuickTap = 0
            } else {
                lastQuickTap = now
            }
        }
        center = nil
        knob = .zero
        send(.zero)
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let elapsed = now - lastTick
        lastTick = now
        update(elapsed: elapsed)
    }

    private func update(elapsed: CFTimeInterval) {
        guard var c = center else { return }
        let zone = travel * recenter
        var dx = finger.x - c.x
        var dy = finger.y - c.y
        var distance = hypot(dx, dy)

        if elapsed > 0, zone > 0, distance > 0.01, distance <= zone {
            let step = CGFloat(1 - exp(-elapsed / Self.driftTime))
            c.x += dx * step
            c.y += dy * step
            center = c
            dx = finger.x - c.x
            dy = finger.y - c.y
            distance = hypot(dx, dy)
        }

        let clamp = distance > travel ? travel / distance : 1
        let newKnob = CGSize(width: dx * clamp, height: dy * clamp)
        if abs(newKnob.width - knob.width) > 0.25 || abs(newKnob.height - knob.height) > 0.25 || newKnob == .zero {
            knob = newKnob
        }

        var output = CGPoint.zero
        if distance > zone {
            let amount = min(1, (distance - zone) / max(1, travel - zone))
            output = CGPoint(x: dx / distance * amount, y: dy / distance * amount)
        }
        send(output)
    }

    private func send(_ value: CGPoint) {
        guard abs(value.x - sent.x) > 0.002 || abs(value.y - sent.y) > 0.002 || (value == .zero && sent != .zero) else { return }
        sent = value
        pad?.setStick(left: left, x: value.x, y: value.y)
    }
}

/// The touch area for one floating stick, plus the stick itself.
private struct FloatingStickArea: View {
    let left: Bool
    let area: CGRect
    let diameter: CGFloat
    /// Where the stick rests (faded) while no thumb is on it.
    let restingCenter: CGPoint
    let pad: VirtualPad
    let recenter: Double
    @StateObject private var model: FloatingStickModel
    @State private var finger: Int?

    init(left: Bool, area: CGRect, diameter: CGFloat, restingCenter: CGPoint, pad: VirtualPad, recenter: Double) {
        self.left = left
        self.area = area
        self.diameter = diameter
        self.restingCenter = restingCenter
        self.pad = pad
        self.recenter = recenter
        _model = StateObject(wrappedValue: FloatingStickModel(left: left))
    }

    var body: some View {
        ZStack {
            TouchCatcher(shape: .rect, onBegin: { id, point in
                guard finger == nil else { return }
                finger = id
                model.begin(at: CGPoint(x: area.minX + point.x, y: area.minY + point.y), pad: pad,
                            travel: diameter / 2 * 0.75, recenter: CGFloat(recenter))
            }, onMove: { id, point in
                guard id == finger else { return }
                model.move(to: CGPoint(x: area.minX + point.x, y: area.minY + point.y))
            }, onEnd: { id in
                guard id == finger else { return }
                finger = nil
                model.end()
            })
            .frame(width: area.width, height: area.height)
            .position(x: area.midX, y: area.midY)

            StickFace(radius: diameter / 2, offset: model.knob, active: model.center != nil, label: left ? "L" : "R")
                .frame(width: diameter, height: diameter)
                .position(model.center ?? restingCenter)
                .opacity(model.center == nil ? 0.45 : 1)
                .allowsHitTesting(false)
        }
        .onDisappear { model.end() }
    }
}
