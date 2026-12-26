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
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Disk Map").font(.system(size: 40, weight: .bold, design: .rounded))
                Text("Scan once, then move through your folders instantly. Bigger tiles use more space.")
                    .font(.system(size: 15)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 14) {
                ForEach(MapScope.allCases) { s in choice(s) }
            }
            if map.failed {
                Text("macOS wouldn’t let SpaceSweep open this. Turn on Full Disk Access and try again.")
                    .font(.system(size: 13)).foregroundStyle(Theme.amber)
            }
            Button("Build the Map") { map.scan() }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: 560, alignment: .leading)
        .padding(36)
    }

    private func choice(_ s: MapScope) -> some View {
        let on = map.scope == s
        return Button { map.scope = s } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: s.symbol).font(.system(size: 24, weight: .medium)).foregroundStyle(Theme.sky)
                Text(s.title).font(.system(size: 15, weight: .semibold))
                Text(s.note).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
            .panel()
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(on ? Theme.sky : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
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
                VStack(spacing: 10) {
                    TileMapView(map: map, node: node)
                        .id("\(ObjectIdentifier(node).hashValue)-\(version)")
                        .transition(.opacity)
                    details
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: ObjectIdentifier(node))
            footer
        }
        .padding(.top, 40)
        .padding([.horizontal, .bottom], 20)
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
                HStack(spacing: 7) {
                    ForEach(node.trail) { step in
                        if step.parent != nil {
                            Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.muted).accessibilityHidden(true)
                        }
                        Button(step.parent == nil ? map.scope.title : step.name) { map.open(step) }
                            .buttonStyle(.plain)
                            .font(.system(size: 14, weight: step === node ? .semibold : .regular))
                            .foregroundStyle(step === node ? Theme.text : Theme.sky)
                    }
                }
            }
            .padding(.leading, 6)
            if let tree = map.tree {
                Text("Scanned \(tree.scannedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            Button("Scan Again") { map.scan() }.buttonStyle(QuietButton()).disabled(map.removing)
            Button("Start Over") { map.startOver() }.buttonStyle(QuietButton()).disabled(map.removing)
        }
    }

    /// Describes whatever the pointer is over.
    private var details: some View {
        let shown = map.hovered ?? node
        let share = shown.parent.map { $0.bytes > 0 ? Double(shown.bytes) / Double($0.bytes) : 0 }
        return HStack(spacing: 14) {
            Text(shown.parent == nil ? map.scope.title : shown.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Text(formatBytes(shown.bytes)).font(.system(size: 13)).monospacedDigit()
            if let share { Text("\(share.formatted(.percent.precision(.fractionLength(0)))) of its folder").font(.system(size: 12)).foregroundStyle(Theme.muted) }
            if shown.isFolder { Text("\(shown.items.formatted()) items").font(.system(size: 12)).foregroundStyle(Theme.muted) }
            Spacer()
            if shown.denied > 0 {
                Text(shown.denied == 1 ? "1 folder blocked by macOS" : "\(shown.denied.formatted()) folders blocked by macOS").font(.system(size: 12)).foregroundStyle(Theme.amber)
            } else {
                Text("Changed \(shown.modified.formatted(date: .abbreviated, time: .omitted))").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
    }

    private var footer: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(formatBytes(model.space.used)) of \(formatBytes(model.space.total)) used").font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                GeometryReader { g in
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule().fill(Theme.accent).frame(width: g.size.width * CGFloat(model.space.usedFraction))
                }
                .frame(height: 6)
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
            } else {
                Text(map.picked.isEmpty ? "Nothing selected" : "\(map.picked.count) selected, \(formatBytes(map.pickedBytes))")
                    .font(.system(size: 13)).monospacedDigit().foregroundStyle(map.picked.isEmpty ? Theme.muted : Theme.text)
            }
            Spacer()
            if map.report != nil {
                Button("Open Trash") { MacBridge.openTrash() }.buttonStyle(QuietButton())
            } else if !map.picked.isEmpty {
                Button("Clear Selection") { map.clearPicked() }.buttonStyle(QuietButton())
            }
            Button("Move to Trash…") { map.confirming = true }
                .buttonStyle(PrimaryButton())
                .disabled(map.picked.isEmpty || map.removing)
        }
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
                Image(nsImage: MacBridge.icon(forPath: map.path(node))).resizable().frame(width: 38, height: 38).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.parent == nil ? map.scope.title : node.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text("\(formatBytes(node.bytes)), \(node.items.formatted()) items").font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                }
            }
            .padding(14)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(node.children) { FolderRow(map: map, node: $0) }
                    smallRows
                    if node.blocked { note("macOS won’t let SpaceSweep open this folder. Full Disk Access may help.") }
                    if !node.blocked && node.children.isEmpty && node.smallCount == 0 { note("This folder is empty.") }
                }
                .padding(8)
            }
        }
        .frame(maxHeight: .infinity)
        .panel()
    }

    @ViewBuilder
    private var smallRows: some View {
        if let small = map.small {
            ForEach(small) { FolderRow(map: map, node: $0) }
        } else if map.loadingSmall {
            ProgressView().controlSize(.small).padding(10)
        } else if node.smallCount > 0 {
            Button { map.showSmall() } label: {
                HStack {
                    Image(systemName: "ellipsis.circle").foregroundStyle(Theme.muted).frame(width: 20)
                    Text(node.smallCount == 1 ? "1 item under 1 MB" : "\(node.smallCount.formatted()) items under 1 MB each").font(.system(size: 13))
                    Spacer()
                    Text(formatBytes(node.smallBytes)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("List them")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(24)
    }
}

struct FolderRow: View {
    let map: MapModel
    let node: FolderNode

    var body: some View {
        let reason = map.blockReason(node)
        HStack(spacing: 8) {
            if let reason {
                Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Theme.muted).frame(width: 18)
                    .help(reason).accessibilityLabel("Can’t be removed here: \(reason)")
            } else {
                Toggle("Select \(node.name)", isOn: Binding(get: { map.isPicked(node) }, set: { _ in map.toggle(node) }))
                    .toggleStyle(.checkbox).labelsHidden().frame(width: 18)
            }
            Button { if node.isFolder { map.open(node) } else { map.toggle(node) } } label: {
                HStack(spacing: 9) {
                    Image(nsImage: MacBridge.icon(forPath: map.path(node))).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
                    Text(node.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(formatBytes(node.bytes)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                    Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.muted).opacity(node.isFolder ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(background, in: RoundedRectangle(cornerRadius: 8))
        .onHover { inside in
            if inside { map.hovered = node } else if map.hovered === node { map.hovered = nil }
        }
        .contextMenu { Button("Show in Finder") { MacBridge.reveal(map.path(node)) } }
    }

    private var background: Color {
        if map.isPicked(node) { return Theme.coral.opacity(0.22) }
        return map.hovered === node ? Theme.sky.opacity(0.18) : Color.clear
    }
}

// MARK: Tiles

/// Space in a folder not covered by the listed children.
private func remainder(of node: FolderNode, after shown: [FolderNode]) -> Int64 {
    let covered: Int64 = shown.reduce(0) { $0 + $1.bytes }
    return max(0, node.bytes - covered)
}

struct TileMapView: View {
    let map: MapModel
    let node: FolderNode
    private static let limit = 24

    var body: some View {
        GeometryReader { g in
            let shown = Array(node.children.prefix(Self.limit))
            let rest = remainder(of: node, after: shown)
            let values: [Double] = shown.map { Double($0.bytes) } + [Double(rest)]
            let frames: [CGRect] = TileMap.layout(values, in: CGRect(origin: .zero, size: g.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, child in
                    Tile(map: map, node: child, size: inner(frames[i]), tint: tint(i))
                        .arrive(Double(min(i, 14)) * 0.022, from: 0.86, rise: 0)
                        .offset(x: frames[i].minX + 2, y: frames[i].minY + 2)
                }
                if let last = frames.last, rest > 0 {
                    RestTile(bytes: rest, whole: shown.isEmpty, size: inner(last)).offset(x: last.minX + 2, y: last.minY + 2)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func inner(_ r: CGRect) -> CGSize { CGSize(width: max(1, r.width - 4), height: max(1, r.height - 4)) }

    /// Neighbours get different colours, so tiles are easy to tell apart.
    private func tint(_ i: Int) -> Color {
        let colors = [Theme.sky, Theme.mint, Theme.amber, Theme.coral, Theme.color(.packages), Theme.color(.logs)]
        return colors[i % colors.count]
    }
}

struct Tile: View {
    let map: MapModel
    let node: FolderNode
    let size: CGSize
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovering = map.hovered === node, picked = map.isPicked(node)
        let labelled = size.width > 74 && size.height > 46
        let glow: Double = hovering ? 0.45 : 0
        let grow: CGFloat = hovering && !reduceMotion ? 1.012 : 1
        Button { if node.isFolder { map.open(node) } else { map.toggle(node) } } label: {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [tint.opacity(hovering ? 0.50 : 0.34), tint.opacity(hovering ? 0.30 : 0.16)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                if size.width > 150 && size.height > 130 { contents }
                if labelled { label }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(picked ? Theme.coral : tint.opacity(hovering ? 0.95 : 0.40), lineWidth: picked ? 3 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .shadow(color: tint.opacity(glow), radius: 12)
        .scaleEffect(grow)
        .animation(Motion.snap, value: hovering)
        .animation(Motion.snap, value: picked)
        .onHover { inside in
            if inside { map.hovered = node } else if map.hovered === node { map.hovered = nil }
        }
        .contextMenu {
            Button("Show in Finder") { MacBridge.reveal(map.path(node)) }
            if map.blockReason(node) == nil {
                Button(picked ? "Deselect" : "Select for Trash") { map.toggle(node) }
            }
        }
        .accessibilityLabel("\(node.name), \(formatBytes(node.bytes))")
    }

    private var label: some View {
        let large = size.width > 150 && size.height > 100
        return HStack(alignment: .top, spacing: 8) {
            if large {
                Image(nsImage: MacBridge.icon(forPath: map.path(node))).resizable().frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(node.name).font(.system(size: large ? 14 : 11, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(formatBytes(node.bytes)).font(.system(size: large ? 13 : 11)).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.text)
        .padding(large ? 12 : 7)
    }

    /// A faint preview of what is inside a large folder.
    private var contents: some View {
        let area = CGRect(x: 10, y: 56, width: size.width - 20, height: size.height - 66)
        let inside = Array(node.children.prefix(8))
        let values: [Double] = inside.map { Double($0.bytes) } + [Double(remainder(of: node, after: inside))]
        let frames: [CGRect] = TileMap.layout(values, in: area)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(inside.enumerated()), id: \.element.id) { i, child in
                let w = max(1, frames[i].width - 3), h = max(1, frames[i].height - 3)
                RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.20))
                    .overlay(alignment: .bottomLeading) {
                        if w > 80 && h > 26 {
                            Text(child.name).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle).padding(6)
                        }
                    }
                    .frame(width: w, height: h)
                    .offset(x: frames[i].minX, y: frames[i].minY)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Everything too small, or too far down the list, to get its own tile.
struct RestTile: View {
    let bytes: Int64
    let whole: Bool
    let size: CGSize
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.07))
            if size.width > 74 && size.height > 40 {
                VStack(spacing: 1) {
                    Text(whole ? "Small items" : "Everything else").font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text(formatBytes(bytes)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(width: size.width, height: size.height)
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
