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
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turn = false

    var body: some View {
        ZStack {
            Circle().fill(Theme.mint.opacity(0.05))
            Circle().stroke(Color.white.opacity(0.09), lineWidth: 16)
            Circle()
                .trim(from: 0, to: max(0.004, min(1, fraction)))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(turn ? 270 : -90))
            content
        }
        .frame(width: 264, height: 264)
        .onAppear {
            guard spinning, !reduceMotion else { return }
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { turn = true }
        }
    }
}

struct IdleView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 30) {
            Dial(fraction: model.space.usedFraction) {
                VStack(spacing: 4) {
                    Text(formatBytes(model.space.free)).font(.system(size: 40, weight: .bold, design: .rounded))
                    Text("available of \(formatBytes(model.space.total))").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    if model.space.purgeable >= 100_000_000 {
                        Text("\(formatBytes(model.space.purgeable)) of it is cleared\nby macOS when needed")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            VStack(spacing: 8) {
                Text("Find out what’s filling your Mac").font(.system(size: 24, weight: .semibold))
                Text("Scanning only looks. Nothing is removed until you choose it and confirm.")
                    .font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            Button("Scan this Mac") { model.startScan() }
                .buttonStyle(PrimaryButton())
                .keyboardShortcut(.defaultAction)
        }
        .padding(40)
    }
}

struct ScanningView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 28) {
            Dial(fraction: 0.22, spinning: true) {
                VStack(spacing: 4) {
                    Text(formatBytes(model.liveBytes))
                        .font(.system(size: 38, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("measured so far").font(.system(size: 13)).foregroundStyle(Theme.muted)
                }
            }
            VStack(spacing: 6) {
                Text("Checking \(model.scanningNow?.title ?? "your Mac")").font(.system(size: 20, weight: .semibold))
                Text(shortPath(model.livePath))
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.muted)
                    .lineLimit(1).truncationMode(.middle).frame(width: 520, height: 16)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 10) {
                ForEach(SweepCategory.allCases) { c in
                    Image(systemName: model.items[c] != nil ? "checkmark" : c.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(model.items[c] != nil || model.scanningNow == c ? Theme.color(c) : Color.white.opacity(0.35))
                        .frame(width: 34, height: 34)
                        .background(Theme.panel, in: Circle())
                        .help(c.title)
                        .accessibilityLabel("\(c.title): \(model.items[c] != nil ? "done" : "waiting")")
                }
            }
            Button("Stop") { model.cancelScan() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
        }
        .padding(40)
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
            .panel()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
