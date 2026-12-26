import SwiftUI
import SweepCore

struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.cleaning {
            CleaningView()
        } else if let summary = model.summary {
            DoneView(summary: summary)
        } else {
            switch model.phase {
            case .idle: IdleView()
            case .scanning: ScanningView()
            case .ready: ResultsView()
            }
        }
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

    var body: some View {
        ZStack {
            // Scale marks around the dial, like a gauge.
            ForEach(0..<60, id: \.self) { i in
                let lit: Bool = !spinning && Double(i) / 60 <= fraction
                Capsule()
                    .fill(lit ? Theme.mint.opacity(0.8) : Color.white.opacity(0.16))
                    .frame(width: 2, height: i % 5 == 0 ? 12 : 7)
                    .offset(y: -size / 2 - 20)
                    .rotationEffect(.degrees(Double(i) * 6))
            }
            Circle().fill(RadialGradient(colors: [Theme.mint.opacity(0.16), Theme.mint.opacity(0.02)], center: .center, startRadius: 0, endRadius: size / 2))
            Circle().stroke(Color.white.opacity(0.09), lineWidth: 16)
            Circle()
                .trim(from: 0, to: max(0.004, min(1, fraction)))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(turn ? 270 : -90))
            content
        }
        .frame(width: size, height: size)
        .padding(34)
        .onAppear {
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
                    point("square.stack.3d.up", Theme.mint, "Caches, logs and old downloads")
                    point("hammer", Theme.sky, "Build files from your code projects")
                    point("doc.richtext", Theme.coral, "Large files, installers and virtual machines")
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
                }
                Spacer()
                Button("Stop") { model.cancelScan() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
            }
            VStack(spacing: 10) {
                ForEach(SweepCategory.allCases) { c in ScanLane(category: c) }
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
    let category: SweepCategory

    var body: some View {
        let done = model.items[category] != nil
        let active = model.scanningNow == category
        let bytes: Int64 = done ? model.total(category) : max(0, model.liveBytes - model.bytesBefore)
        let totals: [Int64] = SweepCategory.allCases.map { model.total($0) }
        let biggest: Int64 = max(bytes, totals.max() ?? 0, 1)
        let share = CGFloat(Double(bytes) / Double(biggest))
        HStack(spacing: 14) {
            CategoryBadge(category: category, size: 36)
            Text(category.title).font(.system(size: 14, weight: .semibold)).frame(width: 130, alignment: .leading)
            GeometryReader { g in
                Capsule().fill(Color.white.opacity(0.07))
                if done || active {
                    Capsule().fill(Theme.color(category).opacity(active ? 0.55 : 0.9))
                        .frame(width: max(8, g.size.width * share))
                }
            }
            .frame(height: 8)
            ZStack(alignment: .trailing) {
                if done || active {
                    Text(formatBytes(bytes)).font(.system(size: 14, weight: .medium)).monospacedDigit()
                } else {
                    Text("Waiting").font(.system(size: 13)).foregroundStyle(Theme.muted)
                }
            }
            .frame(width: 84, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(active ? Theme.color(category).opacity(0.12) : Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14))
        .opacity(done || active ? 1 : 0.6)
        .accessibilityElement(children: .combine)
    }
}

struct ResultsView: View {
    @Environment(AppModel.self) private var model
    private let columns = [GridItem(.adaptive(minimum: 230), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Selected to clear").font(.system(size: 14)).foregroundStyle(Theme.muted)
                        Text(formatBytes(model.selectedBytes))
                            .font(.system(size: 54, weight: .bold, design: .rounded)).monospacedDigit()
                        Text("\(formatBytes(model.space.free)) free of \(formatBytes(model.space.total))")
                            .font(.system(size: 13)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button("Scan Again") { model.startScan() }.buttonStyle(QuietButton())
                    Button("Review and Clear…") { model.confirming = true }
                        .buttonStyle(PrimaryButton())
                        .disabled(model.selected.isEmpty)
                }
                FoundBar()
                HStack(spacing: 14) {
                    Stat(title: "Safe to clear", bytes: model.total(.safe), note: "Rebuilt or downloaded again", tint: Theme.mint)
                    Stat(title: "Check first", bytes: model.total(.review), note: "You decide, item by item", tint: Theme.amber)
                    Stat(title: "Remove in its own app", bytes: model.total(.guided), note: "VMs, Docker, simulators", tint: Theme.sky)
                }
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(SweepCategory.allCases) { c in CategoryCard(category: c) }
                }
            }
            .padding(32)
            .padding(.top, 16)
        }
    }
}

/// Everything found, as one bar split by category.
struct FoundBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let shown = SweepCategory.allCases.filter { model.total($0) > 0 }
        let found: Int64 = shown.reduce(0) { $0 + model.total($1) }
        let all = Double(max(1, found))
        GeometryReader { g in
            let gaps = CGFloat(max(0, shown.count - 1)) * 3
            let room: CGFloat = max(0, g.size.width - gaps)
            HStack(spacing: 3) {
                ForEach(shown) { c in
                    RoundedRectangle(cornerRadius: 5).fill(Theme.color(c))
                        .frame(width: room * CGFloat(Double(model.total(c)) / all))
                        .help("\(c.title): \(formatBytes(model.total(c)))")
                }
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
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
    let category: SweepCategory
    @State private var hovering = false
    var body: some View {
        let count = model.items[category]?.count ?? 0
        Button { model.pane = .category(category) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    CategoryBadge(category: category)
                    Spacer()
                    Text(formatBytes(model.total(category)))
                        .font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(category.title).font(.system(size: 14, weight: .semibold))
                    Text(detail(count)).font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.color(category).opacity(hovering && count > 0 ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 16))
            .panel()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .disabled(count == 0)
        .opacity(count == 0 ? 0.55 : 1)
    }

    private func detail(_ count: Int) -> String {
        if count == 0 { return "Nothing found" }
        let items = count == 1 ? "1 item" : "\(count) items"
        if category == .machines { return items }
        let chosen = model.selectedTotal(category)
        return chosen > 0 ? "\(items), \(formatBytes(chosen)) selected" : "\(items), none selected"
    }
}

struct CleaningView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 24) {
            Dial(fraction: Double(model.cleanedCount) / Double(max(1, model.cleaningTotal))) {
                Text("\(model.cleanedCount) of \(model.cleaningTotal)")
                    .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
            }
            Text("Clearing your selection").font(.system(size: 20, weight: .semibold))
            Text("Keep SpaceSweep open until this finishes.").font(.system(size: 13)).foregroundStyle(Theme.muted)
        }
    }
}

struct DoneView: View {
    @Environment(AppModel.self) private var model
    let summary: CleanSummary

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: summary.removed.isEmpty ? "exclamationmark.triangle" : "checkmark.circle")
                .font(.system(size: 60, weight: .light))
                .foregroundStyle(summary.removed.isEmpty ? Theme.amber : Theme.mint)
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
                Button("Done") { model.summary = nil }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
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
