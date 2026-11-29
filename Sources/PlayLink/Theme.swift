import SwiftUI
import UIKit

/// PlayLink's look: deep navy and violet with a cyan accent, matching the app icon.
enum Theme {
    static let accent = Color(red: 0.25, green: 0.85, blue: 1.0)        // #3FD8FF
    static let accentSoft = Color(red: 0.25, green: 0.85, blue: 1.0).opacity(0.18)
    static let violet = Color(red: 0.42, green: 0.27, blue: 0.95)
    static let navy = Color(red: 0.04, green: 0.06, blue: 0.17)          // #0A0F2C
    static let navy2 = Color(red: 0.09, green: 0.14, blue: 0.42)         // #16236B
    static let card = Color.white.opacity(0.06)
    static let cardBorder = Color.white.opacity(0.10)
    static let secondaryText = Color.white.opacity(0.6)
    static let ready = Color(red: 0.25, green: 0.88, blue: 0.55)
    static let standby = Color(red: 1.0, green: 0.72, blue: 0.25)

    static let background = LinearGradient(
        colors: [navy, Color(red: 0.07, green: 0.09, blue: 0.27), Color(red: 0.15, green: 0.08, blue: 0.36)],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    static let accentGradient = LinearGradient(
        colors: [accent, violet], startPoint: .leading, endPoint: .trailing)

    static let heroGradient = LinearGradient(
        colors: [navy2, violet.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

/// Full-screen app background.
struct AppBackground: View {
    var body: some View {
        ZStack {
            Theme.background
            Circle()
                .fill(Theme.accent.opacity(0.18))
                .frame(width: 420, height: 420)
                .blur(radius: 120)
                .offset(x: -140, y: -260)
            Circle()
                .fill(Theme.violet.opacity(0.25))
                .frame(width: 380, height: 380)
                .blur(radius: 120)
                .offset(x: 160, y: 320)
        }
        .ignoresSafeArea()
    }
}

/// Rounded translucent card.
struct CardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.cardBorder, lineWidth: 1))
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View { modifier(CardModifier(padding: padding)) }

    /// Styles Form/List backgrounds to sit on the app background.
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(AppBackground())
    }
}

/// Large gradient call-to-action button.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.navy)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(Theme.accentGradient, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Secondary translucent button.
struct GlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.vertical, 10)
            .padding(.horizontal, 16)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Theme.cardBorder, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Small status capsule ("Ready", "Rest mode", …).
struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.15), in: Capsule())
    }
}

/// Square icon badge used in settings rows.
struct IconBadge: View {
    let systemName: String
    var color: Color = Theme.accent

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Settings row label with an icon badge.
struct SettingLabel: View {
    let title: String
    let icon: String
    var color: Color = Theme.accent

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemName: icon, color: color)
            Text(title)
        }
    }
}
