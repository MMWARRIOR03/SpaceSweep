import SwiftUI
import SweepCore

/// Where the linked parts of the Disk Map are on screen. Rows and tiles report themselves while they are pointed at.
struct Links {
    var row: Anchor<CGRect>?
    var tile: Anchor<CGRect>?
    var cell: Anchor<CGRect>?
    var list: Anchor<CGRect>?
    var canvas: Anchor<CGRect>?
}

struct LinkKey: PreferenceKey {
    static let defaultValue = Links()
    static func reduce(value: inout Links, nextValue: () -> Links) {
        let next = nextValue()
        value.row = value.row ?? next.row
        value.tile = value.tile ?? next.tile
        value.cell = value.cell ?? next.cell
        value.list = value.list ?? next.list
        value.canvas = value.canvas ?? next.canvas
    }
}

extension View {
    /// Adds this view's position to the links without hiding what is reported from inside it.
    func link(_ part: WritableKeyPath<Links, Anchor<CGRect>?>, when on: Bool = true) -> some View {
        transformAnchorPreference(key: LinkKey.self, value: .bounds) { links, anchor in
            if on { links[keyPath: part] = anchor }
        }
    }
}

/// Drawn over the list and the map: the wire between them, and the card describing what is pointed at.
struct LinkLayer: View {
    let map: MapModel
    let node: FolderNode
    /// Right-hand edge of the row.
    let start: CGPoint?
    /// Used while the row is still scrolling into view and has no position yet.
    let edge: CGPoint
    /// The tile, or the part of a tile, being pointed at.
    let target: CGRect?
    let canvas: CGRect
    let area: CGRect
    @State private var showCard = false

    var body: some View {
        let focus = map.focus
        let tint = self.tint(focus)
        ZStack(alignment: .topLeading) {
            Color.clear
            WireView(goal: goal(focus), edge: edge, tint: tint)
            if showCard, let focus {
                let lines = HoverCard.lines(for: focus, in: map)
                let size = CGSize(width: HoverCard.width, height: HoverCard.height(lines: lines.count))
                let spot = place(size)
                HoverCard(map: map, shown: focus, whole: node, tint: tint, lines: lines)
                    .frame(width: size.width, height: size.height)
                    .offset(x: spot.x, y: spot.y)
                    // Beside a tile it slides over. Under the pointer it must keep up exactly.
                    .animation(map.pointer == nil ? Motion.snap : nil, value: spot)
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .center)))
            }
        }
        .animation(Motion.snap, value: showCard)
        // A short wait, so cards don't flash up while the pointer is just passing through.
        .task(id: focus == nil) {
            if focus == nil { showCard = false; return }
            try? await Task.sleep(nanoseconds: 260_000_000)
            if !Task.isCancelled { showCard = true }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func goal(_ focus: FolderNode?) -> WireGoal? {
        guard focus != nil, let target else { return nil }
        return WireGoal(from: start, to: CGPoint(x: target.minX + 5, y: target.midY))
    }

    private func place(_ size: CGSize) -> CGPoint {
        if let p = map.pointer {
            return CardPlacement.near(CGPoint(x: canvas.minX + p.x, y: canvas.minY + p.y), size: size, in: area)
        }
        return CardPlacement.beside(target, start: start ?? CGPoint(x: canvas.minX, y: canvas.midY), size: size, in: canvas)
    }

    private func tint(_ focus: FolderNode?) -> Color {
        guard let top = focus?.branch(under: node), let i = node.children.firstIndex(where: { $0 === top }) else { return Color.white.opacity(0.7) }
        return Theme.tile(i)
    }
}

struct WireGoal: Equatable {
    var from: CGPoint?
    var to: CGPoint
}

/// The wire's current position, moved a little on every frame. Everything that is drawn comes from here,
/// so the line, its lights and its ends can never drift apart.
@MainActor
final class WireMotion {
    struct Pose {
        var from = CGPoint.zero, to = CGPoint.zero
        var red = 1.0, green = 1.0, blue = 1.0
        /// From 0, gone, to 1, fully there.
        var presence = 0.0
    }

    private var fromX = Follower(), fromY = Follower(), toX = Follower(), toY = Follower()
    private var red = Follower(1), green = Follower(1), blue = Follower(1), presence = Follower()
    private var goal: WireGoal?
    private var last: Date?

    func advance(to next: WireGoal?, edge: CGPoint, color: Color.Resolved, at now: Date, still: Bool) -> Pose {
        // After a pause the first step is a normal one, not a leap.
        let time = min(1.0 / 20, max(0, now.timeIntervalSince(last ?? now)))
        last = now
        let resting = presence.value < 0.02

        if let next {
            // Keep the old starting point until the new row can be found.
            let from = next.from ?? (resting ? edge : goal?.from ?? edge)
            goal = WireGoal(from: from, to: next.to)
            if resting {
                // Starting fresh: shoot out from the row, or from the edge of the list until the row is in view.
                fromX.jump(to: Double(from.x)); fromY.jump(to: Double(from.y))
                toX.jump(to: Double(from.x)); toY.jump(to: Double(from.y))
                red.jump(to: Double(color.red)); green.jump(to: Double(color.green)); blue.jump(to: Double(color.blue))
            }
        }
        if let goal, let from = goal.from {
            move(&fromX, Double(from.x), time, 26, still); move(&fromY, Double(from.y), time, 26, still)
            move(&toX, Double(goal.to.x), time, 22, still); move(&toY, Double(goal.to.y), time, 22, still)
        }
        // Holds its last colour while fading away.
        if next != nil {
            move(&red, Double(color.red), time, 20, still); move(&green, Double(color.green), time, 20, still)
            move(&blue, Double(color.blue), time, 20, still)
        }
        move(&presence, next == nil ? 0 : 1, time, 30, still)
        return Pose(from: CGPoint(x: fromX.value, y: fromY.value), to: CGPoint(x: toX.value, y: toY.value),
                    red: red.value, green: green.value, blue: blue.value, presence: min(1, max(0, presence.value)))
    }

    private func move(_ f: inout Follower, _ goal: Double, _ time: Double, _ stiffness: Double, _ still: Bool) {
        if still { f.jump(to: goal) } else { f.chase(goal, for: time, stiffness: stiffness) }
    }
}

struct WireView: View {
    let goal: WireGoal?
    let edge: CGPoint
    let tint: Color
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = WireMotion()
    /// Stops drawing entirely once the wire has faded out.
    @State private var asleep = true

    var body: some View {
        let color = tint.resolve(in: environment)
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion || (asleep && goal == nil))) { time in
            let pose = motion.advance(to: goal, edge: edge, color: color, at: time.date, still: reduceMotion)
            let clock = time.date.timeIntervalSinceReferenceDate
            Canvas { context, _ in
                Self.draw(pose, lights: reduceMotion ? nil : clock, in: context)
            }
        }
        .task(id: goal == nil) {
            if goal != nil { asleep = false; return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled { asleep = true }
        }
    }

    private static func draw(_ pose: WireMotion.Pose, lights clock: Double?, in context: GraphicsContext) {
        guard pose.presence > 0.01 else { return }
        let color = Color(red: pose.red, green: pose.green, blue: pose.blue)
        let show = pose.presence
        // Eases in with distance, so the curve doesn't kink while the ends are close together.
        let reach: CGFloat = abs(pose.to.x - pose.from.x) + abs(pose.to.y - pose.from.y) * 0.25
        let bend: CGFloat = min(reach, max(34, abs(pose.to.x - pose.from.x) * 0.5))
        var path = Path()
        path.move(to: pose.from)
        path.addCurve(to: pose.to, control1: CGPoint(x: pose.from.x + bend, y: pose.from.y),
                      control2: CGPoint(x: pose.to.x - bend, y: pose.to.y))

        func line(_ c: Color, _ width: CGFloat) {
            context.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        // A soft glow made of wide, faint strokes, which is far cheaper than blurring on every frame.
        line(color.opacity(0.07 * show), 18)
        line(color.opacity(0.10 * show), 12)
        line(color.opacity(0.16 * show), 8)
        line(Theme.ink.opacity(0.50 * show), 5)
        line(color.opacity(show), 2.5)
        if let clock {
            let run = (clock * 62).truncatingRemainder(dividingBy: 26)
            context.stroke(path, with: .color(Color.white.opacity(0.9 * show)),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.5, 25.5], dashPhase: -CGFloat(run)))
        }
        for end in [pose.from, pose.to] {
            func dot(_ c: Color, _ radius: CGFloat) {
                context.fill(Path(ellipseIn: CGRect(x: end.x - radius, y: end.y - radius, width: radius * 2, height: radius * 2)), with: .color(c))
            }
            dot(color.opacity(0.28 * show), 9)
            dot(Theme.ink.opacity(show), 5.5)
            dot(color.opacity(show), 3.5)
        }
    }
}

/// Details of whatever is pointed at.
struct HoverCard: View {
    let map: MapModel
    let shown: FolderNode
    let whole: FolderNode
    let tint: Color
    let lines: [Line]

    struct Line: Identifiable {
        let symbol: String, text: String, warning: Bool
        var id: String { text }
    }

    static let width: CGFloat = 280
    static func height(lines: Int) -> CGFloat { 110 + CGFloat(lines) * 20 }

    @MainActor
    static func lines(for node: FolderNode, in map: MapModel) -> [Line] {
        var result: [Line] = []
        if node.denied > 0 {
            let folders = node.denied == 1 ? "1 folder" : "\(node.denied.formatted()) folders"
            result.append(Line(symbol: "eye.slash.fill", text: "\(folders) hidden by macOS", warning: true))
        }
        if let why = map.blockReason(node) { result.append(Line(symbol: "lock.fill", text: why, warning: false)) }
        result.append(Line(symbol: "cursorarrow.click", text: node.isFolder ? "Click to look inside" : "Click to select", warning: false))
        // A locked file can't be opened or selected, so there is nothing to click for.
        if !node.isFolder && map.blockReason(node) != nil { result.removeLast() }
        return result
    }

    var body: some View {
        let share: Double = Double(shown.bytes) / Double(max(1, whole.bytes))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: MacBridge.icon(forPath: map.path(shown))).resizable().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shown.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(kind).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .bottom) {
                    Text(formatBytes(shown.bytes)).font(.system(size: 20, weight: .bold, design: .rounded))
                    Spacer()
                    Text(share < 0.01 ? "under 1% of this folder" : "\(Int((share * 100).rounded()))% of this folder")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                .monospacedDigit()
                .lineLimit(1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10)).frame(width: Self.width - 28, height: 4)
                    Capsule().fill(tint).frame(width: max(4, (Self.width - 28) * CGFloat(min(1, share))), height: 4)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines) { line in
                    HStack(spacing: 7) {
                        Image(systemName: line.symbol).font(.system(size: 10)).frame(width: 14)
                        Text(line.text).font(.system(size: 12)).lineLimit(1)
                    }
                    .foregroundStyle(line.warning ? Theme.amber : Theme.muted)
                    .frame(height: 16)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ink.opacity(0.95), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(tint.opacity(0.65), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
    }

    private var kind: String {
        let changed = shown.modified.formatted(date: .abbreviated, time: .omitted)
        return shown.isFolder ? "\(shown.items.formatted()) items, changed \(changed)" : "File, changed \(changed)"
    }
}

/// A small gauge in the header. Pointing at it shows how full the disk is.
struct StorageGauge: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let used = model.space.usedFraction
        ZStack {
            Circle().fill(Color.white.opacity(hovering ? 0.18 : 0.09))
            Circle().stroke(Color.white.opacity(0.16), lineWidth: 3.5).padding(8)
            Circle().trim(from: 0, to: CGFloat(used))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(8)
        }
        .frame(width: 34, height: 34)
        .contentShape(Circle())
        .onHover { hovering = $0 }
        .overlay(alignment: .topTrailing) {
            if hovering {
                details
                    .offset(x: 0, y: 42)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : Motion.snap, value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Storage: \(formatBytes(model.space.used)) of \(formatBytes(model.space.total)) used, \(formatBytes(model.space.free)) available")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                Text(formatBytes(model.space.free)).font(.system(size: 22, weight: .bold, design: .rounded))
                Text("available").font(.system(size: 13)).foregroundStyle(Theme.muted)
                Spacer()
            }
            GrowBar(share: model.space.usedFraction, tint: Theme.mint)
            Text("\(formatBytes(model.space.used)) of \(formatBytes(model.space.total)) used").font(.system(size: 12)).foregroundStyle(Theme.muted)
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(14)
        .frame(width: 240)
        .background(Theme.ink.opacity(0.97), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.mint.opacity(0.5), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
    }
}

/// Floats up from the bottom once something is selected, and reports what happened afterwards.
struct SelectionBar: View {
    let map: MapModel

    var body: some View {
        HStack(spacing: 14) {
            if map.removing {
                ProgressView().controlSize(.small)
                Text("Moving to Trash…").font(.system(size: 13))
            } else if !map.picked.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    Text(formatBytes(map.pickedBytes)).font(.system(size: 18, weight: .bold, design: .rounded)).rolling(map.pickedBytes)
                    Text(map.picked.count == 1 ? "1 item selected" : "\(map.picked.count) items selected").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                .monospacedDigit()
                Button("Clear") { map.clearPicked() }.buttonStyle(QuietButton()).accessibilityLabel("Clear selection")
                Button("Move to Trash…") { map.confirming = true }.buttonStyle(PrimaryButton())
            } else if let report = map.report {
                VStack(alignment: .leading, spacing: 2) {
                    Text(report).font(.system(size: 13, weight: .medium)).lineLimit(2)
                    if let first = map.skipped.first {
                        let more = map.skipped.count > 1 ? " and \(map.skipped.count - 1) more" : ""
                        Text("Not moved: \(first.item.name) (\(first.problem ?? ""))\(more)")
                            .font(.system(size: 12)).foregroundStyle(Theme.amber).lineLimit(2)
                    }
                }
                .frame(maxWidth: 420, alignment: .leading)
                Button("Open Trash") { MacBridge.openTrash() }.buttonStyle(QuietButton())
                Button("Done") { map.report = nil }.buttonStyle(QuietButton())
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .background(Theme.ink.opacity(0.94), in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.5), radius: 22, y: 10)
    }
}
