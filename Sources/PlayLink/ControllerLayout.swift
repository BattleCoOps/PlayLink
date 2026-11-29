import CoreGraphics
import Foundation

/// One control on the on-screen controller.
enum ControlKind: String, Codable, CaseIterable, Identifiable {
    case l2, l1, r2, r1
    case touchpad
    case dpad, leftStick
    case faceButtons, rightStick
    case share, ps, options
    case l3, r3, touchpadButton

    var id: String { rawValue }

    var label: String {
        switch self {
        case .l2: return "L2"
        case .l1: return "L1"
        case .r2: return "R2"
        case .r1: return "R1"
        case .touchpad: return "Touchpad"
        case .dpad: return "D-pad"
        case .leftStick: return "Left stick"
        case .faceButtons: return "Face buttons"
        case .rightStick: return "Right stick"
        case .share: return "Create"
        case .ps: return "PS button"
        case .options: return "Options"
        case .l3: return "L3 button"
        case .r3: return "R3 button"
        case .touchpadButton: return "Touchpad click"
        }
    }

    var icon: String {
        switch self {
        case .l2, .r2: return "rectangle.roundedtop"
        case .l1, .r1: return "capsule"
        case .touchpad: return "rectangle.and.hand.point.up.left"
        case .dpad: return "dpad"
        case .leftStick, .rightStick: return "l.joystick"
        case .faceButtons: return "circle.grid.cross"
        case .share: return "square.and.arrow.up"
        case .ps: return "circle.circle"
        case .options: return "line.3.horizontal"
        case .l3, .r3: return "circle.dashed"
        case .touchpadButton: return "hand.tap"
        }
    }

    /// Size in points at 100% (before the global size setting).
    var baseSize: CGSize {
        switch self {
        case .l2, .l1, .r2, .r1: return CGSize(width: 84, height: 38)
        case .touchpad: return CGSize(width: 260, height: 50)
        case .dpad: return CGSize(width: 124, height: 124)
        case .leftStick, .rightStick: return CGSize(width: 118, height: 118)
        case .faceButtons: return CGSize(width: 120, height: 120)
        case .share, .ps, .options: return CGSize(width: 40, height: 40)
        case .l3, .r3: return CGSize(width: 64, height: 38)
        case .touchpadButton: return CGSize(width: 84, height: 38)
        }
    }
}

/// Where one control sits: center position as a fraction of the screen, plus size and visibility.
struct ControlPlacement: Codable, Equatable, Identifiable {
    var kind: ControlKind
    var x: Double
    var y: Double
    var scale: Double = 1
    var hidden = false

    var id: ControlKind { kind }
}

/// How the on-screen sticks work.
enum StickMode: String, Codable, CaseIterable, Identifiable {
    /// Each stick stays where it's placed in the layout.
    case fixed
    /// A stick appears wherever the thumb lands inside its area.
    case floating

    var id: String { rawValue }
    var label: String { self == .fixed ? "Fixed" : "Floating" }
    var icon: String { self == .fixed ? "scope" : "hand.point.up.left" }
}

/// The area a floating stick can appear in, anchored to a bottom corner of the screen.
/// Width and height are fractions of the screen.
struct StickZone: Codable, Equatable {
    var width: Double
    var height: Double

    static let standard = StickZone(width: 0.45, height: 0.6)
    static let widthRange = 0.15...0.6
    static let heightRange = 0.2...1.0
}

/// A named on-screen controller layout.
struct ControllerLayout: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var controls: [ControlPlacement]
    var stickMode: StickMode = .fixed
    var leftZone = StickZone.standard
    var rightZone = StickZone.standard

    /// The floating-stick area for one side, in screen points.
    func zoneRect(left: Bool, in size: CGSize) -> CGRect {
        let zone = left ? leftZone : rightZone
        let width = size.width * zone.width
        let height = size.height * zone.height
        return CGRect(x: left ? 0 : size.width - width, y: size.height - height, width: width, height: height)
    }

    static func standard(name: String = "Default") -> ControllerLayout {
        ControllerLayout(name: name, controls: [
            ControlPlacement(kind: .l2, x: 0.08, y: 0.09),
            ControlPlacement(kind: .l1, x: 0.08, y: 0.21),
            ControlPlacement(kind: .r2, x: 0.92, y: 0.09),
            ControlPlacement(kind: .r1, x: 0.92, y: 0.21),
            ControlPlacement(kind: .touchpad, x: 0.5, y: 0.25),
            ControlPlacement(kind: .dpad, x: 0.13, y: 0.53),
            ControlPlacement(kind: .leftStick, x: 0.30, y: 0.80),
            ControlPlacement(kind: .faceButtons, x: 0.87, y: 0.51),
            ControlPlacement(kind: .rightStick, x: 0.70, y: 0.80),
            ControlPlacement(kind: .share, x: 0.43, y: 0.92),
            ControlPlacement(kind: .ps, x: 0.50, y: 0.92),
            ControlPlacement(kind: .options, x: 0.57, y: 0.92),
            ControlPlacement(kind: .l3, x: 0.20, y: 0.33, hidden: true),
            ControlPlacement(kind: .r3, x: 0.80, y: 0.33, hidden: true),
            ControlPlacement(kind: .touchpadButton, x: 0.5, y: 0.40, hidden: true),
        ])
    }

    /// Adds any controls missing from older saved layouts.
    func normalized() -> ControllerLayout {
        var copy = self
        let standard = ControllerLayout.standard()
        for placement in standard.controls where !copy.controls.contains(where: { $0.kind == placement.kind }) {
            var added = placement
            added.hidden = true
            copy.controls.append(added)
        }
        return copy
    }

    /// Converts the global size setting and screen height into a point scale.
    static func screenScale(height: CGFloat, userScale: Double) -> CGFloat {
        CGFloat(userScale) * min(1.25, max(0.75, height / 390))
    }
}

extension ControllerLayout {
    /// Reads layouts saved by older versions, which don't have the stick settings yet.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Layout"
        controls = try c.decodeIfPresent([ControlPlacement].self, forKey: .controls) ?? ControllerLayout.standard().controls
        stickMode = try c.decodeIfPresent(StickMode.self, forKey: .stickMode) ?? .fixed
        leftZone = try c.decodeIfPresent(StickZone.self, forKey: .leftZone) ?? .standard
        rightZone = try c.decodeIfPresent(StickZone.self, forKey: .rightZone) ?? .standard
    }
}
