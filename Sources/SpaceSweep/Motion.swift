import SwiftUI

/// Shared movement for the app. Everything here stays still when Reduce Motion is on in System Settings.
enum Motion {
    /// Quick and slightly springy, for hover and presses.
    static let snap = Animation.spring(response: 0.28, dampingFraction: 0.62)
    /// Softer, for things sliding or resizing.
    static let glide = Animation.spring(response: 0.42, dampingFraction: 0.80)
    static let page = AnyTransition.opacity.combined(with: .offset(x: 0, y: 14))
}

/// Springs into place when it first appears. Give each item in a group a longer delay to make them arrive in turn.
struct Arrive: ViewModifier {
    var delay: Double
    var from: CGFloat
    var rise: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var here = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(here ? 1 : from)
            .offset(x: 0, y: here ? 0 : rise)
            .opacity(here ? 1 : 0)
            .onAppear {
                if reduceMotion { here = true; return }
                withAnimation(.spring(response: 0.50, dampingFraction: 0.68).delay(delay)) { here = true }
            }
    }
}

/// Bounces gently, like a ball, while something is being worked on.
struct Bouncing: ViewModifier {
    var active: Bool
    var height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let moving = active && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !moving)) { time in
            let beat = moving ? abs(sin(time.date.timeIntervalSinceReferenceDate * 4.4)) : 0
            // Squashes a little as it lands.
            let squash = moving ? max(0, 0.22 - beat) * 0.55 : 0
            content
                .scaleEffect(x: 1 + squash, y: 1 - squash, anchor: .bottom)
                .offset(x: 0, y: -height * CGFloat(beat))
        }
    }
}

/// A band of light that sweeps across a bar while it is filling.
struct Shimmer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { time in
                let turn = reduceMotion ? 0.5 : (time.date.timeIntervalSinceReferenceDate / 1.3).truncatingRemainder(dividingBy: 1)
                let band: CGFloat = 90
                LinearGradient(colors: [Color.white.opacity(0), Color.white.opacity(0.55), Color.white.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: band, height: g.size.height)
                    .offset(x: -band + (g.size.width + band) * CGFloat(turn), y: 0)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Rings that spread outwards from the dial during a scan.
struct Ripples: View {
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        if !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: false)) { time in
                let clock = time.date.timeIntervalSinceReferenceDate / 2.6
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        let age = (clock + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                        Circle()
                            .stroke(Theme.mint.opacity(0.32 * (1 - age)), lineWidth: 2)
                            .frame(width: size, height: size)
                            .scaleEffect(1 + 0.34 * CGFloat(age))
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// One burst of dots, for when a clean-up finishes.
struct Burst: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var out = false
    private let colors = [Theme.mint, Theme.sky, Theme.amber, Theme.coral]

    var body: some View {
        ZStack {
            ForEach(0..<18, id: \.self) { i in
                let angle = Double(i) / 18 * 2 * Double.pi
                let reach: Double = i % 2 == 0 ? 118 : 84
                Circle()
                    .fill(colors[i % colors.count])
                    .frame(width: i % 3 == 0 ? 9 : 6, height: i % 3 == 0 ? 9 : 6)
                    .offset(x: out ? CGFloat(cos(angle) * reach) : 0, y: out ? CGFloat(sin(angle) * reach) : 0)
                    .opacity(out ? 0 : 1)
            }
        }
        .opacity(reduceMotion ? 0 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.1).delay(0.12)) { out = true }
        }
        .accessibilityHidden(true)
    }
}

/// A thin bar that grows to its length when it appears.
struct GrowBar: View {
    var share: Double
    var tint: Color
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false
    var body: some View {
        GeometryReader { g in
            let length: CGFloat = max(3, g.size.width * CGFloat(min(1, max(0, share))))
            Capsule().fill(Color.white.opacity(0.07))
            Capsule()
                .fill(LinearGradient(colors: [tint.opacity(0.65), tint], startPoint: .leading, endPoint: .trailing))
                .frame(width: grown || reduceMotion ? length : 3)
        }
        .frame(height: 4)
        .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.8).delay(delay)) { grown = true } }
        .accessibilityHidden(true)
    }
}

extension View {
    func arrive(_ delay: Double = 0, from: CGFloat = 0.94, rise: CGFloat = 16) -> some View {
        modifier(Arrive(delay: delay, from: from, rise: rise))
    }
    func bouncing(_ active: Bool, height: CGFloat = 6) -> some View {
        modifier(Bouncing(active: active, height: height))
    }
    /// Numbers roll to their new value instead of jumping.
    func rolling<V: Equatable>(_ value: V) -> some View {
        contentTransition(.numericText()).animation(.easeOut(duration: 0.25), value: value)
    }
}
