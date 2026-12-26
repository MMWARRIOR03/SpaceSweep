import SwiftUI
import SweepCore

enum Theme {
    static let ink = Color(red: 0.035, green: 0.075, blue: 0.095)
    static let deep = Color(red: 0.045, green: 0.170, blue: 0.180)
    static let mint = Color(red: 0.400, green: 0.910, blue: 0.750)
    static let sky = Color(red: 0.330, green: 0.720, blue: 0.930)
    static let amber = Color(red: 1.000, green: 0.730, blue: 0.350)
    static let coral = Color(red: 1.000, green: 0.500, blue: 0.420)
    static let text = Color.white.opacity(0.95)
    static let muted = Color.white.opacity(0.68)
    static let panel = Color.white.opacity(0.06)
    static let line = Color.white.opacity(0.10)

    /// The colour that washes the window in each section.
    static func wash(_ pane: Pane) -> Color {
        switch pane {
        case .home: return mint
        case .map: return sky
        case .category(let c): return color(c)
        }
    }

    static let background = LinearGradient(colors: [deep, ink], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let accent = LinearGradient(colors: [mint, sky], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func color(_ c: SweepCategory) -> Color {
        switch c {
        case .caches: return mint
        case .projects: return sky
        case .packages: return Color(red: 0.62, green: 0.70, blue: 1.0)
        case .logs: return Color(red: 0.72, green: 0.86, blue: 0.55)
        case .installers: return amber
        case .large: return coral
        case .machines: return Color(red: 0.95, green: 0.62, blue: 0.80)
        }
    }
}

struct PrimaryButton: ButtonStyle {
    var tint: LinearGradient = Theme.accent
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 22)
            .padding(.vertical, 11)
            .background(tint, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
            .shadow(color: Theme.mint.opacity(enabled ? 0.25 : 0), radius: 14, y: 4)
            .contentShape(Capsule())
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.white.opacity(configuration.isPressed ? 0.18 : 0.09), in: Capsule())
            .contentShape(Capsule())
    }
}

struct Panel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.line, lineWidth: 1))
    }
}

extension View {
    func panel() -> some View { modifier(Panel()) }
}

/// The window's backdrop: a dark base with two soft lights in the section's colour.
struct Backdrop: View {
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Theme.background
            RadialGradient(colors: [tint.opacity(0.26), tint.opacity(0)], center: UnitPoint(x: 0.92, y: 0.05), startRadius: 0, endRadius: 640)
            RadialGradient(colors: [tint.opacity(0.13), tint.opacity(0)], center: UnitPoint(x: 0.30, y: 1.05), startRadius: 0, endRadius: 520)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: tint)
    }
}

/// A category's icon on a tinted tile.
struct CategoryBadge: View {
    let category: SweepCategory
    var size: CGFloat = 34
    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(Theme.color(category))
            .frame(width: size, height: size)
            .background(Theme.color(category).opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}
