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

    /// Colours for tiles and their list rows, by position.
    static func tile(_ i: Int) -> Color {
        let colors = [sky, mint, amber, coral, color(.packages), color(.logs), color(.machines)]
        return colors[i % colors.count]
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
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, tint: tint) }

    struct Face: View {
        let configuration: ButtonStyleConfiguration
        let tint: LinearGradient
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        var body: some View {
            let lifted = hovering && enabled
            let grow: CGFloat = reduceMotion ? 1 : (configuration.isPressed ? 0.95 : (lifted ? 1.05 : 1))
            let glow: Double = enabled ? (lifted ? 0.45 : 0.25) : 0
            let blur: CGFloat = lifted ? 20 : 14
            let shine: Double = lifted ? 0.16 : 0
            configuration.label
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 22)
                .padding(.vertical, 11)
                .background(tint, in: Capsule())
                .overlay(Capsule().fill(Color.white.opacity(shine)))
                .opacity(enabled ? 1 : 0.35)
                .shadow(color: Theme.mint.opacity(glow), radius: blur, y: 4)
                .scaleEffect(grow)
                .animation(Motion.snap, value: hovering)
                .animation(Motion.snap, value: configuration.isPressed)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    struct Face: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        var body: some View {
            let lifted = hovering && enabled
            let grow: CGFloat = reduceMotion ? 1 : (configuration.isPressed ? 0.94 : (lifted ? 1.05 : 1))
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.white.opacity(lifted ? 0.18 : 0.09), in: Capsule())
                .scaleEffect(grow)
                .animation(Motion.snap, value: hovering)
                .animation(Motion.snap, value: configuration.isPressed)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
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
    /// The icon bounces each time this changes.
    var bounces = 0
    var body: some View {
        Image(systemName: category.symbol)
            .symbolEffect(.bounce, value: bounces)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(Theme.color(category))
            .frame(width: size, height: size)
            .background(Theme.color(category).opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}
