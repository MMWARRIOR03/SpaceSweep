import SwiftUI
import SweepCore

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Stage { case idle, scanning, results, cleaning, done }
    private var stage: Stage {
        if model.cleaning { return .cleaning }
        if model.summary != nil { return .done }
        switch model.phase {
        case .idle: return .idle
        case .scanning: return .scanning
        case .ready: return .results
        }
    }

    var body: some View {
        let page: AnyTransition = reduceMotion ? .opacity : Motion.page
        ZStack {
            switch stage {
            case .idle: IdleView().transition(page)
            case .scanning: ScanningView().transition(page)
            case .results: ResultsView().transition(page)
            case .cleaning: CleaningView().transition(page)
            case .done:
                if let summary = model.summary { DoneView(summary: summary).transition(page) }
            }
        }
        .animation(Motion.glide, value: stage)
    }
}

/// The large dial at the centre of the home screen.
struct Dial<Content: View>: View {
    var fraction: Double
    var spinning = false
    var size: CGFloat = 264
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turn = false
    @State private var filled = false

    var body: some View {
        let level: Double = spinning || filled ? fraction : 0
        let sweep: Animation? = reduceMotion || spinning ? nil : Animation.spring(response: 0.95, dampingFraction: 0.74)
        ZStack {
            if spinning { Ripples(size: size) }
            // Scale marks around the dial, like a gauge.
            ForEach(0..<60, id: \.self) { i in
                let lit: Bool = !spinning && Double(i) / 60 <= level && level > 0
                let mark: CGFloat = i % 5 == 0 ? 12 : 7
                let light: Animation? = reduceMotion ? nil : Animation.easeOut(duration: 0.2).delay(Double(i) * 0.013)
                Capsule()
                    .fill(lit ? Theme.mint.opacity(0.8) : Color.white.opacity(0.16))
                    .frame(width: 2, height: mark)
                    .animation(light, value: lit)
                    .offset(y: -size / 2 - 20)
                    .rotationEffect(.degrees(Double(i) * 6))
            }
            Circle().fill(RadialGradient(colors: [Theme.mint.opacity(0.16), Theme.mint.opacity(0.02)], center: .center, startRadius: 0, endRadius: size / 2))
            Circle().stroke(Color.white.opacity(0.09), lineWidth: 16)
            Circle()
                .trim(from: 0, to: max(0.004, min(1, level)))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(turn ? 270 : -90))
                .animation(sweep, value: level)
            content
        }
        .frame(width: size, height: size)
        .padding(34)
        .onAppear {
            filled = true
            guard spinning, !reduceMotion else { return }
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { turn = true }
        }
    }
}

struct IdleView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 40) {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Find out what’s\nfilling your Mac").font(.system(size: 40, weight: .bold, design: .rounded))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Scanning only looks. Nothing is removed until you choose it and confirm.")
                        .font(.system(size: 15)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 14) {
                    point("square.stack.3d.up", Theme.mint, "Caches, logs and old downloads").arrive(0.12)
                    point("hammer", Theme.sky, "Build files from your code projects").arrive(0.19)
                    point("doc.richtext", Theme.coral, "Large files, installers and virtual machines").arrive(0.26)
                }
                HStack(spacing: 12) {
                    Button("Scan this Mac") { model.startScan() }
                        .buttonStyle(PrimaryButton())
                        .keyboardShortcut(.defaultAction)
                    Button("Open Disk Map") { model.pane = .map }.buttonStyle(QuietButton())
                }
            }
            .frame(maxWidth: 400, alignment: .leading)

            Dial(fraction: model.space.usedFraction, size: 280) {
                VStack(spacing: 4) {
                    Text(formatBytes(model.space.free)).font(.system(size: 42, weight: .bold, design: .rounded))
                    Text("available of \(formatBytes(model.space.total))").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    if model.space.purgeable >= 100_000_000 {
                        Text("\(formatBytes(model.space.purgeable)) of it is cleared\nby macOS when needed")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
        .padding(36)
    }

    private func point(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint).frame(width: 22)
                .accessibilityHidden(true)
            Text(text).font(.system(size: 14))
        }
    }
}

/// One lane per category. Each fills in with its total as it finishes.
struct ScanningView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Checking \(model.scanningNow?.title ?? "your Mac")").font(.system(size: 15)).foregroundStyle(Theme.muted)
                    Text(formatBytes(model.liveBytes))
                        .font(.system(size: 54, weight: .bold, design: .rounded)).monospacedDigit()
                        .rolling(formatBytes(model.liveBytes))
                }
                Spacer()
                Button("Stop") { model.cancelScan() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
            }
            VStack(spacing: 10) {
                ForEach(Array(SweepCategory.allCases.enumerated()), id: \.element) { i, c in
                    ScanLane(category: c).arrive(Double(i) * 0.05)
                }
            }
            Text(shortPath(model.livePath))
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.muted)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 16)
                .accessibilityHidden(true)
        }
        .padding(36)
        .frame(maxWidth: 860)
    }
}

struct ScanLane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let category: SweepCategory
    @State private var bounces = 0

    var body: some View {
        let done = model.items[category] != nil
        let active = model.scanningNow == category && !done
        let bytes: Int64 = done ? model.total(category) : max(0, model.liveBytes - model.bytesBefore)
        let totals: [Int64] = SweepCategory.allCases.map { model.total($0) }
        let biggest: Int64 = max(bytes, totals.max() ?? 0, 1)
        let share: Double = done || active ? Double(bytes) / Double(biggest) : 0
        let tint = Theme.color(category)
        let fill: Color = active ? tint.opacity(0.14) : Color.white.opacity(0.03)
        let edge: Double = active ? 0.45 : 0
        let strength: Double = done || active ? 1 : 0.6
        let grow: CGFloat = active && !reduceMotion ? 1.015 : 1
        HStack(spacing: 14) {
            CategoryBadge(category: category, size: 36, bounces: bounces).bouncing(active, height: 7)
            Text(category.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).frame(width: 130, alignment: .leading)
            GeometryReader { g in
                Capsule().fill(Color.white.opacity(0.07))
                Capsule().fill(tint.opacity(active ? 0.60 : 0.90))
                    .overlay { if active { Shimmer() } }
                    .clipShape(Capsule())
                    .frame(width: max(8, g.size.width * CGFloat(share)))
                    .opacity(done || active ? 1 : 0)
                    .animation(reduceMotion ? nil : Motion.glide, value: share)
            }
            .frame(height: 8)
            HStack(spacing: 8) {
                if done || active {
                    Text(formatBytes(bytes)).font(.system(size: 14, weight: .medium)).monospacedDigit().lineLimit(1)
                } else {
                    Text("Waiting").font(.system(size: 13)).foregroundStyle(Theme.muted)
                }
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(tint)
                    .scaleEffect(done || reduceMotion ? 1 : 0.2)
                    .opacity(done ? 1 : 0)
                    .accessibilityHidden(!done)
                    .accessibilityLabel("Done")
            }
            .frame(width: 112, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(fill, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(tint.opacity(edge), lineWidth: 1))
        .opacity(strength)
        .scaleEffect(grow)
        .animation(Motion.snap, value: active)
        .animation(Motion.snap, value: done)
        .onChange(of: done) { _, now in if now && !reduceMotion { bounces += 1 } }
        .accessibilityElement(children: .combine)
    }
}

struct ResultsView: View {
    @Environment(AppModel.self) private var model
    /// The category being pointed at, in the bar or on a card.
    @State private var focus: SweepCategory?
    private let columns = [GridItem(.adaptive(minimum: 230), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Selected to clear").font(.system(size: 14)).foregroundStyle(Theme.muted)
                        Text(formatBytes(model.selectedBytes))
                            .font(.system(size: 54, weight: .bold, design: .rounded)).monospacedDigit()
                            .rolling(model.selectedBytes)
                        Text("\(formatBytes(model.space.free)) available of \(formatBytes(model.space.total))")
                            .font(.system(size: 13)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    HStack(spacing: 12) {
                        Button("Scan Again") { model.startScan() }.buttonStyle(QuietButton())
                        Button("Clear All Selected…") { model.askToClear() }
                            .buttonStyle(PrimaryButton())
                            .disabled(model.selected.isEmpty)
                    }
                }
                FoundBar(focus: $focus)
                HStack(spacing: 14) {
                    Stat(title: "Safe to clear", bytes: model.total(.safe), note: "Rebuilt or downloaded again", tint: Theme.mint)
                    Stat(title: "Check first", bytes: model.total(.review), note: "You decide, item by item", tint: Theme.amber)
                    Stat(title: "Remove in its own app", bytes: model.total(.guided), note: "VMs, Docker, simulators", tint: Theme.sky)
                }
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(Array(SweepCategory.allCases.enumerated()), id: \.element) { i, c in
                        CategoryCard(category: c, focus: $focus).arrive(0.10 + Double(i) * 0.05, from: 0.88, rise: 24)
                    }
                }
            }
            .padding(32)
            .padding(.top, 16)
        }
    }
}

/// Everything found, as one bar split by category. Pointing at a part describes it and lights up its card.
struct FoundBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var focus: SweepCategory?
    @State private var grown = false
    private let gap: CGFloat = 3
    private let calloutWidth: CGFloat = 460

    var body: some View {
        let shown = SweepCategory.allCases.filter { model.total($0) > 0 }
        GeometryReader { g in
            let widths = self.widths(shown, in: g.size.width)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: gap) {
                    ForEach(Array(shown.enumerated()), id: \.element) { i, c in part(c, width: widths[i]) }
                }
                .frame(height: 34)
                .scaleEffect(x: grown || reduceMotion ? 1 : 0.02, y: 1, anchor: .leading)
                // Clears only when leaving the whole bar, so the gaps between parts don't flicker.
                .onHover { inside in if !inside { focus = nil } }

                ZStack(alignment: .topLeading) {
                    Text("\(formatBytes(found(shown))) found in all. Point at a colour to see what it is.")
                        .font(.system(size: 13)).foregroundStyle(Theme.muted)
                        .padding(.top, 14)
                        .opacity(focus == nil ? 1 : 0)
                    if let c = focus, let i = shown.firstIndex(of: c) {
                        let before: CGFloat = widths.prefix(i).reduce(0, +) + gap * CGFloat(i)
                        let middle: CGFloat = before + widths[i] / 2
                        callout(c, of: found(shown), middle: middle, room: g.size.width)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .animation(reduceMotion ? nil : Motion.snap, value: focus)
        }
        .frame(height: 104)
        .onAppear {
            withAnimation(.spring(response: 0.75, dampingFraction: 0.78)) { grown = true }
        }
    }

    private func found(_ shown: [SweepCategory]) -> Int64 { shown.reduce(0) { $0 + model.total($1) } }

    private func widths(_ shown: [SweepCategory], in width: CGFloat) -> [CGFloat] {
        let room = Double(width - gap * CGFloat(max(0, shown.count - 1)))
        return BarLayout.widths(shown.map { Double(model.total($0)) }, total: room, minimum: 14).map { CGFloat($0) }
    }

    private func part(_ c: SweepCategory, width: CGFloat) -> some View {
        let on = focus == c, dim = focus != nil && !on
        let height: CGFloat = on && !reduceMotion ? 32 : 22
        let strength: Double = dim ? 0.35 : 1
        let glow: Double = on ? 0.6 : 0
        return Button { model.pane = .category(c) } label: {
            RoundedRectangle(cornerRadius: 6)
                .fill(Theme.color(c))
                .frame(width: width, height: height)
                .opacity(strength)
                .shadow(color: Theme.color(c).opacity(glow), radius: 10)
                .frame(height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in if inside { focus = c } }
        .accessibilityLabel("\(c.title), \(formatBytes(model.total(c)))")
        .accessibilityHint("Shows these items")
    }

    private func callout(_ c: SweepCategory, of all: Int64, middle: CGFloat, room: CGFloat) -> some View {
        let left = min(max(0, middle - calloutWidth / 2), max(0, room - calloutWidth))
        let count = model.items[c]?.count ?? 0
        let share = Double(model.total(c)) / Double(max(1, all))
        return ZStack(alignment: .topLeading) {
            // Joins the callout to its part of the bar.
            Capsule().fill(Theme.color(c)).frame(width: 3, height: 12).offset(x: middle - 1.5, y: -6)
            HStack(spacing: 12) {
                CategoryBadge(category: c, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(c.title).font(.system(size: 14, weight: .semibold))
                        Text(formatBytes(model.total(c))).font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.color(c))
                        Text("\(percent(share)) of the total, \(count == 1 ? "1 item" : "\(count) items")")
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                    Text(split(c)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: calloutWidth, height: 54)
            .background(Theme.ink.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.color(c).opacity(0.55), lineWidth: 1))
            .offset(x: left, y: 5)
        }
    }

    private func percent(_ share: Double) -> String {
        share < 0.01 ? "Under 1%" : "\(Int((share * 100).rounded()))%"
    }

    /// How a category divides between safe, check first and guided.
    private func split(_ c: SweepCategory) -> String {
        func sum(_ r: Risk) -> Int64 { (model.items[c] ?? []).reduce(0) { $0 + ($1.risk == r ? $1.size : 0) } }
        let parts: [(Int64, String)] = [(sum(.safe), "safe to clear"), (sum(.review), "to check first"), (sum(.guided), "to remove in its own app")]
        return parts.filter { $0.0 > 0 }.map { "\(formatBytes($0.0)) \($0.1)" }.joined(separator: ", ")
    }
}

struct Stat: View {
    let title: String
    let bytes: Int64
    let note: String
    let tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Circle().fill(tint).frame(width: 8, height: 8)
                Text(title).font(.system(size: 13, weight: .medium))
            }
            Text(formatBytes(bytes)).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(note).font(.system(size: 12)).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct CategoryCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let category: SweepCategory
    @Binding var focus: SweepCategory?
    @State private var bounces = 0

    var body: some View {
        let count = model.items[category]?.count ?? 0
        let on = focus == category && count > 0
        let dim = focus != nil && !on
        let tint = Theme.color(category)
        let glow: Double = on ? 0.35 : 0
        let grow: CGFloat = on && !reduceMotion ? 1.035 : 1
        let strength: Double = count == 0 ? 0.55 : (dim ? 0.6 : 1)
        Button { model.pane = .category(category) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    CategoryBadge(category: category, bounces: bounces)
                    Spacer()
                    Text(formatBytes(model.total(category)))
                        .font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(on ? tint : Theme.text)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(category.title).font(.system(size: 14, weight: .semibold))
                    Text(items(count)).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    // A space keeps every card the same height.
                    Text(selection(count)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(on ? 0.20 : 0), in: RoundedRectangle(cornerRadius: 16))
            .panel()
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(tint.opacity(on ? 0.9 : 0), lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomTrailing) { action(count).padding(14) }
        .shadow(color: tint.opacity(glow), radius: 18, y: 6)
        .scaleEffect(grow)
        .opacity(strength)
        .zIndex(on ? 1 : 0)
        .animation(Motion.snap, value: focus)
        .onHover { inside in
            guard count > 0 else { return }
            if inside { focus = category } else if focus == category { focus = nil }
        }
        .onChange(of: on) { _, now in if now && !reduceMotion { bounces += 1 } }
        .disabled(count == 0)
    }

    /// Clears just this category, or opens it when nothing in it is selected yet.
    @ViewBuilder
    private func action(_ count: Int) -> some View {
        if count > 0 && category != .machines {
            if model.selectedTotal(category) > 0 {
                Button("Clear…") { model.askToClear(only: category) }
                    .buttonStyle(QuietButton())
                    .accessibilityLabel("Clear \(category.title) only")
            } else {
                Button("Choose") { model.pane = .category(category) }
                    .buttonStyle(QuietButton())
                    .accessibilityLabel("Choose what to clear from \(category.title)")
            }
        }
    }

    private func items(_ count: Int) -> String {
        count == 0 ? "Nothing found" : (count == 1 ? "1 item" : "\(count) items")
    }

    private func selection(_ count: Int) -> String {
        if count == 0 { return " " }
        if category == .machines { return "Remove in their own app" }
        let chosen = model.selectedTotal(category)
        return chosen > 0 ? "\(formatBytes(chosen)) selected" : "None selected"
    }
}

struct CleaningView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 24) {
            Dial(fraction: Double(model.cleanedCount) / Double(max(1, model.cleaningTotal))) {
                Text("\(model.cleanedCount) of \(model.cleaningTotal)")
                    .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                    .rolling(model.cleanedCount)
            }
            Text(model.clearing.map { "Clearing \($0.title)" } ?? "Clearing your selection").font(.system(size: 20, weight: .semibold))
            Text("Keep SpaceSweep open until this finishes.").font(.system(size: 13)).foregroundStyle(Theme.muted)
        }
    }
}

struct DoneView: View {
    @Environment(AppModel.self) private var model
    let summary: CleanSummary

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                if !summary.removed.isEmpty { Burst() }
                Image(systemName: summary.removed.isEmpty ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(.system(size: 60, weight: .light))
                    .foregroundStyle(summary.removed.isEmpty ? Theme.amber : Theme.mint)
                    .arrive(from: 0.3, rise: 0)
            }
            .frame(height: 76)
            .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(headline).font(.system(size: 28, weight: .bold, design: .rounded))
                Text(explanation).font(.system(size: 14)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).frame(maxWidth: 460)
            }
            if !summary.skipped.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(summary.skipped.count == 1 ? "1 item was not removed" : "\(summary.skipped.count) items were not removed")
                        .font(.system(size: 13, weight: .semibold))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(summary.skipped) { r in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(r.item.name).font(.system(size: 12, weight: .medium))
                                    Text(r.problem ?? "").font(.system(size: 12)).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 130)
                }
                .padding(16)
                .frame(width: 460, alignment: .leading)
                .panel()
            }
            HStack(spacing: 12) {
                if summary.mode == .trash && !summary.removed.isEmpty {
                    Button("Open Trash") { MacBridge.openTrash() }.buttonStyle(QuietButton())
                }
                Button("Done") { model.finish() }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(40)
    }

    private var headline: String {
        if summary.removed.isEmpty { return "Nothing was removed" }
        return summary.mode == .trash ? "\(formatBytes(summary.bytes)) moved to Trash" : "\(formatBytes(summary.bytes)) deleted"
    }
    private var explanation: String {
        if summary.removed.isEmpty { return "Your files are unchanged." }
        if summary.mode == .trash { return "Empty the Trash in Finder to get the space back. Until then, you can still restore anything." }
        return "You now have \(formatBytes(model.space.free)) free. macOS can take a few minutes to show all of it."
    }
}

func shortPath(_ path: String) -> String {
    let home = NSHomeDirectory()
    return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
}
