import SwiftUI
import SweepCore

struct MapView: View {
    @Environment(AppModel.self) private var model
    let map: MapModel

    var body: some View {
        @Bindable var map = map
        Group {
            if map.scanning {
                MapScanning(map: map)
            } else if let node = map.current {
                MapBrowser(map: map, node: node)
            } else {
                MapStart(map: map)
            }
        }
        .sheet(isPresented: $map.confirming) { MapConfirm(map: map) }
    }
}

struct MapStart: View {
    let map: MapModel
    var body: some View {
        HStack(spacing: 44) {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Disk Map").font(.system(size: 40, weight: .bold, design: .rounded))
                    Text("Scan once, then move through your folders instantly. Bigger tiles use more space.")
                        .font(.system(size: 15)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 12) {
                    ForEach(Array(MapScope.allCases.enumerated()), id: \.element) { i, s in
                        ScopeCard(map: map, scope: s).arrive(0.08 + Double(i) * 0.08)
                    }
                }
                if map.failed {
                    Text("macOS wouldn’t let SpaceSweep open this. Turn on Full Disk Access and try again.")
                        .font(.system(size: 13)).foregroundStyle(Theme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Build the Map") { map.scan() }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
            }
            .frame(maxWidth: 380, alignment: .leading)
            SampleMap().frame(width: 330, height: 330)
        }
        .padding(36)
    }
}

struct ScopeCard: View {
    let map: MapModel
    let scope: MapScope
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let on = map.scope == scope
        let edge: Color = on ? Theme.sky : Theme.sky.opacity(hovering ? 0.4 : 0)
        let grow: CGFloat = hovering && !reduceMotion ? 1.02 : 1
        Button { map.scope = scope } label: {
            HStack(spacing: 14) {
                Image(systemName: scope.symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.sky)
                    .frame(width: 44, height: 44)
                    .background(Theme.sky.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(scope.title).font(.system(size: 15, weight: .semibold))
                    Text(scope.note).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18)).foregroundStyle(on ? Theme.sky : Theme.muted)
            }
            .padding(14)
            .panel()
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(edge, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(grow)
        .animation(Motion.snap, value: hovering)
        .animation(Motion.snap, value: on)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Decoration for the start page: a small made-up map.
struct SampleMap: View {
    private let values: [Double] = [30, 18, 13, 10, 8, 6, 4, 3, 2]
    var body: some View {
        GeometryReader { g in
            let frames: [CGRect] = TileMap.layout(values, in: CGRect(origin: .zero, size: g.size))
            ZStack(alignment: .topLeading) {
                ForEach(0..<values.count, id: \.self) { i in
                    let tint = Theme.tile(i)
                    RoundedRectangle(cornerRadius: 12)
                        .fill(LinearGradient(colors: [tint.opacity(0.55), tint.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(0.5), lineWidth: 1))
                        .frame(width: max(1, frames[i].width - 6), height: max(1, frames[i].height - 6))
                        .arrive(0.15 + Double(i) * 0.07, from: 0.4, rise: 0)
                        .offset(x: frames[i].minX + 3, y: frames[i].minY + 3)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct MapScanning: View {
    let map: MapModel
    var body: some View {
        VStack(spacing: 14) {
            Dial(fraction: 0.22, spinning: true) {
                VStack(spacing: 4) {
                    Text(formatBytes(map.liveBytes)).font(.system(size: 38, weight: .bold, design: .rounded)).monospacedDigit()
                        .rolling(formatBytes(map.liveBytes))
                    Text("\(map.liveItems.formatted()) items").font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.muted)
                }
            }
            Text("Mapping \(map.scope.title)").font(.system(size: 20, weight: .semibold))
            Text(shortPath(map.livePath))
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.muted)
                .lineLimit(1).truncationMode(.middle).frame(width: 520, height: 16)
                .accessibilityHidden(true)
            Button("Stop") { map.stop() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
        }
        .padding(36)
    }
}

struct MapBrowser: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let map: MapModel
    let node: FolderNode

    var body: some View {
        // Reading this redraws the view after something is removed.
        let version = map.version
        VStack(spacing: 14) {
            header
            HStack(spacing: 14) {
                FolderList(map: map, node: node).frame(width: 330)
                VStack(spacing: 12) {
                    ZStack {
                        TileMapView(map: map, node: node)
                            .id("\(ObjectIdentifier(node).hashValue)-\(version)")
                            .transition(zoom)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Inspector(map: map, node: node)
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.15) : Motion.glide, value: ObjectIdentifier(node))
            footer
        }
        .padding(.top, 40)
        .padding([.horizontal, .bottom], 20)
    }

    /// Opening a folder grows out of the tile that was clicked. Going back settles in from slightly too large.
    private var zoom: AnyTransition {
        if reduceMotion { return .opacity }
        let anchor = UnitPoint(x: map.zoomPoint.x, y: map.zoomPoint.y)
        let arriving = AnyTransition.scale(scale: map.zoomingIn ? 0.35 : 1.35, anchor: anchor).combined(with: .opacity)
        return .asymmetric(insertion: arriving, removal: .opacity)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { map.goBack() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(QuietButton()).disabled(!map.canGoBack).opacity(map.canGoBack ? 1 : 0.4)
                .help("Back").accessibilityLabel("Back")
            Button { map.goForward() } label: { Image(systemName: "chevron.right") }
                .buttonStyle(QuietButton()).disabled(!map.canGoForward).opacity(map.canGoForward ? 1 : 0.4)
                .help("Forward").accessibilityLabel("Forward")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(node.trail) { step in
                        Crumb(map: map, step: step, current: step === node)
                    }
                }
                .padding(.vertical, 2)
            }
            .padding(.leading, 6)
            if let spot = node.hotspot {
                Button { map.open(spot) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "flame.fill").foregroundStyle(Theme.amber)
                        Text("Go to \(spot.name)").lineLimit(1)
                        Text(formatBytes(spot.bytes)).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: 240)
                }
                .buttonStyle(QuietButton())
                .fixedSize(horizontal: true, vertical: false)
                .help("Jump to where most of the space is: \(shortPath(map.path(spot)))")
            }
            Button { map.scan() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(QuietButton()).disabled(map.removing)
                .help(scanTime).accessibilityLabel("Scan again")
            Button { map.startOver() } label: { Image(systemName: "xmark") }
                .buttonStyle(QuietButton()).disabled(map.removing)
                .help("Close this map and choose what to scan").accessibilityLabel("Start over")
        }
    }

    private var scanTime: String {
        guard let tree = map.tree else { return "Scan again" }
        return "Scan again. Last scanned at \(tree.scannedAt.formatted(date: .omitted, time: .shortened))"
    }

    private var footer: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(formatBytes(model.space.used)) of \(formatBytes(model.space.total)) used")
                    Spacer()
                    Text("\(formatBytes(model.space.free)) available")
                }
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                GrowBar(share: model.space.usedFraction, tint: Theme.mint)
            }
            .frame(width: 330)
            if map.removing {
                ProgressView().controlSize(.small)
                Text("Moving to Trash…").font(.system(size: 13))
            } else if let report = map.report {
                VStack(alignment: .leading, spacing: 2) {
                    Text(report).font(.system(size: 13, weight: .medium)).lineLimit(2)
                    if let first = map.skipped.first {
                        Text("Not moved: \(first.item.name) (\(first.problem ?? ""))\(map.skipped.count > 1 ? " and \(map.skipped.count - 1) more" : "")")
                            .font(.system(size: 12)).foregroundStyle(Theme.amber).lineLimit(1)
                    }
                }
            } else if map.picked.isEmpty {
                Text("Tick files or folders in the list to move them to the Trash.")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(2)
            } else {
                Text("\(map.picked.count) selected, \(formatBytes(map.pickedBytes))")
                    .font(.system(size: 14, weight: .semibold)).monospacedDigit().rolling(map.pickedBytes)
            }
            Spacer()
            if map.report != nil {
                Button("Open Trash") { MacBridge.openTrash() }.buttonStyle(QuietButton())
            }
            if !map.picked.isEmpty && !map.removing {
                Button("Clear") { map.clearPicked() }.buttonStyle(QuietButton()).accessibilityLabel("Clear selection")
                Button("Move to Trash…") { map.confirming = true }
                    .buttonStyle(PrimaryButton())
                    .arrive(from: 0.7, rise: 8)
            }
        }
        .frame(height: 46)
        .animation(reduceMotion ? nil : Motion.snap, value: map.picked.isEmpty)
    }
}

struct Crumb: View {
    let map: MapModel
    let step: FolderNode
    let current: Bool
    @State private var hovering = false

    var body: some View {
        let fill: Double = current ? 0.20 : (hovering ? 0.14 : 0)
        HStack(spacing: 4) {
            if step.parent != nil {
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            }
            Button { map.open(step) } label: {
                HStack(spacing: 6) {
                    Image(nsImage: MacBridge.icon(forPath: map.path(step))).resizable().frame(width: 16, height: 16).accessibilityHidden(true)
                    Text(step.parent == nil ? map.scope.title : step.name)
                        .font(.system(size: 13, weight: current ? .semibold : .regular)).lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Theme.sky.opacity(fill), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(Motion.snap, value: hovering)
        }
        .arrive(from: 0.8, rise: 0)
    }
}

/// Describes whatever the pointer is over, or the open folder.
struct Inspector: View {
    let map: MapModel
    let node: FolderNode

    var body: some View {
        let _ = map.version
        let shown = map.hovered ?? node
        let whole: Int64 = max(1, node.bytes)
        let share: Double = Double(shown.bytes) / Double(whole)
        HStack(spacing: 12) {
            Image(nsImage: MacBridge.icon(forPath: map.path(shown))).resizable().frame(width: 32, height: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(shown.parent == nil ? map.scope.title : shown.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(subtitle(shown)).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if shown.denied > 0 {
                Button { MacBridge.openFullDiskAccessSettings() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "eye.slash.fill").font(.system(size: 10))
                        Text("\(shown.denied.formatted()) hidden").font(.system(size: 12, weight: .medium)).lineLimit(1)
                    }
                    .foregroundStyle(Theme.amber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.amber.opacity(0.15), in: Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("macOS blocked \(shown.denied.formatted()) folders in here, so the real size is larger. Click to open Full Disk Access settings.")
            }
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 6) {
                    if shown !== node {
                        Text(share < 0.01 ? "under 1%" : "\(Int((share * 100).rounded()))%").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Text(formatBytes(shown.bytes)).font(.system(size: 16, weight: .bold, design: .rounded))
                }
                .monospacedDigit()
                .lineLimit(1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.09)).frame(width: 130, height: 4)
                    Capsule().fill(Theme.accent).frame(width: max(4, 130 * CGFloat(min(1, share))), height: 4)
                }
                .accessibilityHidden(true)
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
        .panel()
        .animation(Motion.snap, value: map.hovered.map { ObjectIdentifier($0) })
    }

    private func subtitle(_ n: FolderNode) -> String {
        let changed = "changed \(n.modified.formatted(date: .abbreviated, time: .omitted))"
        if n.parent != nil, n !== node, let why = map.blockReason(n), why != "Outside your home folder" { return why }
        return n.isFolder ? "\(n.items.formatted()) items, \(changed)" : "File, \(changed)"
    }
}

// MARK: List

struct FolderList: View {
    let map: MapModel
    let node: FolderNode

    var body: some View {
        let _ = map.version // Redraws the list after something is removed.
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: MacBridge.icon(forPath: map.path(node))).resizable().frame(width: 42, height: 42).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(node.parent == nil ? map.scope.title : node.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(formatBytes(node.bytes)).font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit().rolling(node.bytes)
                }
                Spacer(minLength: 0)
                Text("\(node.items.formatted())\nitems").font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.trailing)
            }
            .padding(14)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(node.children.enumerated()), id: \.element.id) { i, child in
                        FolderRow(map: map, node: child, tint: Theme.tile(i), share: share(child), delay: Double(min(i, 12)) * 0.03)
                    }
                    smallRows
                    if node.blocked { note("macOS won’t let SpaceSweep open this folder. Full Disk Access may help.") }
                    if !node.blocked && node.children.isEmpty && node.smallCount == 0 { note("This folder is empty.") }
                }
                .padding(8)
            }
            .id(ObjectIdentifier(node))
            .transition(.opacity)
        }
        .frame(maxHeight: .infinity)
        .panel()
    }

    /// Compared with the biggest thing here, so the bars are easy to tell apart.
    private func share(_ child: FolderNode) -> Double {
        let most: Int64 = max(1, node.children.first?.bytes ?? 1)
        return Double(child.bytes) / Double(most)
    }

    @ViewBuilder
    private var smallRows: some View {
        if let small = map.small {
            ForEach(small) { FolderRow(map: map, node: $0, tint: Theme.muted, share: share($0), delay: 0) }
        } else if map.loadingSmall {
            ProgressView().controlSize(.small).padding(10)
        } else if node.smallCount > 0 {
            Button { map.showSmall() } label: {
                HStack {
                    Image(systemName: "ellipsis.circle").foregroundStyle(Theme.muted).frame(width: 18)
                    Text(node.smallCount == 1 ? "Show 1 item under 1 MB" : "Show \(node.smallCount.formatted()) items under 1 MB").font(.system(size: 12))
                    Spacer()
                    if node.smallBytes > 0 {
                        Text(formatBytes(node.smallBytes)).font(.system(size: 12)).monospacedDigit()
                    }
                }
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(24)
    }
}

struct FolderRow: View {
    let map: MapModel
    let node: FolderNode
    let tint: Color
    let share: Double
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let reason = map.blockReason(node)
        let lit = map.hovered?.isInside(node) ?? false
        let picked = map.isPicked(node)
        let fill: Color = picked ? Theme.coral.opacity(0.22) : (lit ? tint.opacity(0.20) : Color.clear)
        let nudge: CGFloat = lit && !reduceMotion ? 3 : 0
        HStack(spacing: 8) {
            if let reason {
                // A plain colour marker until pointed at, so a column of locks doesn't shout.
                ZStack {
                    Circle().fill(tint).frame(width: 8, height: 8).opacity(lit ? 0 : 1)
                    Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.muted).opacity(lit ? 1 : 0)
                }
                .frame(width: 18)
                .help(reason)
                .accessibilityLabel("Can’t be removed here: \(reason)")
            } else {
                Toggle("Select \(node.name)", isOn: Binding(get: { map.isPicked(node) }, set: { _ in map.toggle(node) }))
                    .toggleStyle(.checkbox).labelsHidden().frame(width: 18)
            }
            Button { if node.isFolder { map.open(node) } else { map.toggle(node) } } label: {
                HStack(spacing: 10) {
                    Image(nsImage: MacBridge.icon(forPath: map.path(node))).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(node.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(formatBytes(node.bytes)).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(lit ? Theme.text : Theme.muted)
                        }
                        GrowBar(share: share, tint: tint, delay: delay)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                        .opacity(node.isFolder ? 1 : 0).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(fill, in: RoundedRectangle(cornerRadius: 10))
        .offset(x: nudge, y: 0)
        .animation(Motion.snap, value: lit)
        .animation(Motion.snap, value: picked)
        .onHover { inside in
            if inside { map.hovered = node } else if map.hovered === node { map.hovered = nil }
        }
        .contextMenu { Button("Show in Finder") { MacBridge.reveal(map.path(node)) } }
    }
}

// MARK: Tiles

/// Works out where everything goes, including what is drawn inside the larger tiles.
struct TileMapView: View {
    let map: MapModel
    let node: FolderNode

    struct Block: Identifiable {
        let tile: TilePlan.Tile
        let size: CGSize
        /// The folder whose contents are previewed inside, and where.
        let inside: FolderNode?
        let plan: TilePlan
        var cells: [TilePlan.Tile] { plan.tiles }
        var id: ObjectIdentifier { tile.id }
    }

    var body: some View {
        GeometryReader { g in
            let plan = TileMap.plan(node, in: CGRect(origin: .zero, size: g.size))
            let blocks: [Block] = plan.tiles.map { block($0) }
            ZStack(alignment: .topLeading) {
                ForEach(blocks) { b in
                    BlockView(map: map, block: b, tint: Theme.tile(b.tile.index), whole: node.bytes, canvas: g.size)
                        .arrive(Double(min(b.tile.index, 14)) * 0.025, from: 0.88, rise: 0)
                        .offset(x: b.tile.frame.minX + 3, y: b.tile.frame.minY + 3)
                }
                if let rest = plan.rest {
                    RestTile(bytes: plan.restBytes, count: plan.restCount, size: CGSize(width: max(1, rest.width - 6), height: max(1, rest.height - 6)))
                        .arrive(0.3, from: 0.88, rise: 0)
                        .offset(x: rest.minX + 3, y: rest.minY + 3)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            // One place decides what the pointer is over, so tiles inside tiles can't disagree.
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): track(point, blocks)
                case .ended: if map.hovered != nil { map.hovered = nil }
                }
            }
        }
    }

    private func track(_ p: CGPoint, _ blocks: [Block]) {
        var found: FolderNode?
        if let b = blocks.first(where: { $0.tile.frame.contains(p) }) {
            let local = CGPoint(x: p.x - b.tile.frame.minX - 3, y: p.y - b.tile.frame.minY - 3)
            found = b.cells.first { $0.frame.contains(local) }?.node ?? b.tile.node
        }
        if map.hovered !== found { map.hovered = found }
    }

    private func block(_ t: TilePlan.Tile) -> Block {
        let size = CGSize(width: max(1, t.frame.width - 6), height: max(1, t.frame.height - 6))
        guard size.width > 150, size.height > 130 else { return Block(tile: t, size: size, inside: nil, plan: TilePlan()) }
        let branch = t.node.firstBranch
        let area = CGRect(x: 10, y: 62, width: size.width - 20, height: size.height - 72)
        let plan = TileMap.plan(branch, in: area, smallest: 700, limit: 14)
        // A preview made only of small things says nothing useful.
        return Block(tile: t, size: size, inside: branch, plan: plan.tiles.isEmpty ? TilePlan() : plan)
    }
}

struct BlockView: View {
    let map: MapModel
    let block: TileMapView.Block
    let tint: Color
    let whole: Int64
    let canvas: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let node = block.tile.node, size = block.size
        let lit = map.hovered?.isInside(node) ?? false
        let picked = map.isPicked(node)
        let top: Double = lit ? 0.62 : 0.48
        let low: Double = lit ? 0.32 : 0.18
        let radius: CGFloat = min(14, min(size.width, size.height) / 4)
        let shape = RoundedRectangle(cornerRadius: radius)
        let glow: Double = lit ? 0.5 : 0
        let grow: CGFloat = lit && !reduceMotion ? 1.012 : 1
        let rim: LinearGradient = LinearGradient(colors: [Color.white.opacity(lit ? 0.65 : 0.35), tint.opacity(0.25)], startPoint: .top, endPoint: .bottom)
        ZStack(alignment: .topLeading) {
            Button { act(on: node, at: block.tile.frame) } label: {
                shape
                    .fill(LinearGradient(colors: [tint.opacity(top), tint.opacity(low)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(node.name), \(formatBytes(node.bytes))")
            .accessibilityHint(node.isFolder ? "Opens this folder" : "Selects this file")

            ForEach(block.cells) { cell in
                CellView(map: map, node: cell.node, size: CGSize(width: max(1, cell.frame.width - 4), height: max(1, cell.frame.height - 4)), tint: tint) {
                    act(on: cell.node, at: cell.frame.offsetBy(dx: block.tile.frame.minX, dy: block.tile.frame.minY))
                }
                .offset(x: cell.frame.minX + 2, y: cell.frame.minY + 2)
            }
            if let rest = block.plan.rest {
                RestTile(bytes: block.plan.restBytes, count: block.plan.restCount, size: CGSize(width: max(1, rest.width - 4), height: max(1, rest.height - 4)))
                    .offset(x: rest.minX + 2, y: rest.minY + 2)
                    .allowsHitTesting(false)
            }
            label(node, size).allowsHitTesting(false)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(shape)
        .overlay(shape.strokeBorder(rim, lineWidth: 1).allowsHitTesting(false))
        .overlay(shape.strokeBorder(Theme.coral.opacity(picked ? 1 : 0), lineWidth: 3).allowsHitTesting(false))
        .shadow(color: tint.opacity(glow), radius: 14)
        .scaleEffect(grow)
        .animation(Motion.snap, value: lit)
        .animation(Motion.snap, value: picked)
        .contextMenu { TileMenu(map: map, node: node) }
    }

    private func act(on node: FolderNode, at frame: CGRect) {
        guard node.isFolder else { map.toggle(node); return }
        let x = frame.midX / max(1, canvas.width), y = frame.midY / max(1, canvas.height)
        map.open(node, from: CGPoint(x: x, y: y))
    }

    @ViewBuilder
    private func label(_ node: FolderNode, _ size: CGSize) -> some View {
        let icon = Image(nsImage: MacBridge.icon(forPath: map.path(node))).resizable()
        if size.width > 150 && size.height > 100 {
            HStack(alignment: .center, spacing: 10) {
                icon.frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title(node)).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(formatBytes(node.bytes)).font(.system(size: 18, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 0)
                if size.width > 230 {
                    Text(percent(node)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.28), in: Capsule())
                }
            }
            .padding(12)
        } else if size.width > 78 && size.height > 64 {
            VStack(alignment: .leading, spacing: 3) {
                icon.frame(width: 24, height: 24)
                Text(node.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(formatBytes(node.bytes)).font(.system(size: 12)).monospacedDigit().lineLimit(1)
            }
            .padding(9)
        } else if size.width > 78 && size.height > 28 {
            HStack(spacing: 6) {
                icon.frame(width: 18, height: 18)
                Text(node.name).font(.system(size: 11, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 8)
            .frame(height: size.height)
        } else {
            // Too small for words. The panel below names it when pointed at.
            let side: CGFloat = max(8, min(26, min(size.width, size.height) - 8))
            icon.frame(width: side, height: side).frame(width: size.width, height: size.height)
        }
    }

    /// Names both folders when the preview has skipped past a nearly empty one.
    private func title(_ node: FolderNode) -> String {
        guard let inside = block.inside, inside !== node else { return node.name }
        return "\(node.name) › \(inside.name)"
    }

    private func percent(_ node: FolderNode) -> String {
        let share = Double(node.bytes) / Double(max(1, whole))
        return share < 0.01 ? "under 1%" : "\(Int((share * 100).rounded()))%"
    }
}

/// Something inside a large tile. It can be opened directly.
struct CellView: View {
    let map: MapModel
    let node: FolderNode
    let size: CGSize
    let tint: Color
    let action: () -> Void

    var body: some View {
        let lit = map.hovered === node
        let picked = map.isPicked(node)
        let roomy = size.width > 84 && size.height > 56
        let shape = RoundedRectangle(cornerRadius: 8)
        let edge: Color = picked ? Theme.coral : Color.white.opacity(lit ? 0.7 : 0.10)
        let fill: Color = lit ? tint.opacity(0.55) : Theme.ink.opacity(0.42)
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                shape.fill(fill)
                if roomy {
                    VStack(alignment: .leading, spacing: 2) {
                        icon.frame(width: 20, height: 20)
                        Text(node.name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        Text(formatBytes(node.bytes)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    .padding(8)
                } else if min(size.width, size.height) > 20 {
                    icon.frame(width: 16, height: 16).frame(width: size.width, height: size.height)
                }
            }
            .frame(width: size.width, height: size.height)
            .overlay(shape.strokeBorder(edge, lineWidth: picked ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.snap, value: lit)
        .contextMenu { TileMenu(map: map, node: node) }
        .accessibilityLabel("\(node.name), \(formatBytes(node.bytes))")
    }

    private var icon: some View { Image(nsImage: MacBridge.icon(forPath: map.path(node))).resizable() }
}

struct TileMenu: View {
    let map: MapModel
    let node: FolderNode
    var body: some View {
        Button("Show in Finder") { MacBridge.reveal(map.path(node)) }
        if map.blockReason(node) == nil {
            Button(map.isPicked(node) ? "Deselect" : "Select for Trash") { map.toggle(node) }
        }
    }
}

/// Everything too small to get its own tile.
struct RestTile: View {
    let bytes: Int64
    let count: Int
    let size: CGSize
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(14, min(size.width, size.height) / 4))
        ZStack {
            shape.fill(Color.white.opacity(0.05))
            shape.strokeBorder(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            if size.width > 84 && size.height > 44 {
                VStack(spacing: 1) {
                    Text(count == 1 ? "1 smaller item" : "\(count.formatted()) smaller items").font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text(formatBytes(bytes)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                }
                .padding(4)
            } else if min(size.width, size.height) > 18 {
                Image(systemName: "ellipsis").foregroundStyle(Theme.muted)
            }
        }
        .frame(width: size.width, height: size.height)
        .help("\(count.formatted()) smaller items, \(formatBytes(bytes))")
        .accessibilityElement(children: .combine)
    }
}

// MARK: Confirming

struct MapConfirm: View {
    let map: MapModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Move \(formatBytes(map.pickedBytes)) to Trash?").font(.system(size: 22, weight: .bold))
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(map.pickedList) { node in
                        HStack(spacing: 10) {
                            Image(nsImage: MacBridge.icon(forPath: map.path(node))).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(node.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(shortPath(map.path(node))).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            if node.isFolder { Text("\(node.items.formatted()) items").font(.system(size: 11)).foregroundStyle(Theme.muted) }
                            Text(formatBytes(node.bytes)).font(.system(size: 12)).monospacedDigit()
                        }
                        .padding(.vertical, 6)
                    }
                }
                .padding(.horizontal, 14)
            }
            .frame(height: 220)
            .panel()
            Text("These are your own files, so make sure you don’t need them. You can restore them from the Trash until you empty it.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { map.confirming = false }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button("Move to Trash") { map.removePicked() }.buttonStyle(PrimaryButton())
            }
        }
        .padding(24)
        .frame(width: 560)
        .foregroundStyle(Theme.text)
        .background(Theme.background)
    }
}
