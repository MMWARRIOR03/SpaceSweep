import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Observation
import SweepCore

enum MapScope: String, CaseIterable, Identifiable {
    case home, disk
    var id: String { rawValue }
    var title: String { self == .home ? "Home folder" : "Macintosh HD" }
    var note: String { self == .home ? "Your own files. Quicker." : "Everything, including apps and system files." }
    var symbol: String { self == .home ? "house" : "internaldrive" }
    var path: String { self == .home ? NSHomeDirectory() : FolderTree.wholeDisk }
}

/// Scans once, then browses from memory.
@MainActor
@Observable
final class MapModel {
    var scope: MapScope = .home
    private(set) var tree: FolderTree?
    private(set) var current: FolderNode?
    private(set) var scanning = false
    private(set) var failed = false
    private(set) var liveBytes: Int64 = 0
    private(set) var liveItems = 0
    private(set) var livePath = ""

    /// Small things in the current folder, listed when asked for.
    private(set) var small: [FolderNode]?
    private(set) var loadingSmall = false

    private(set) var picked: [ObjectIdentifier: FolderNode] = [:]
    /// Exactly what the pointer is over.
    private(set) var hovered: FolderNode?
    /// The same, but held for a moment after leaving, so wires and cards don't blink between neighbours.
    private(set) var focus: FolderNode?
    /// Where the pointer is on the map. Nil when pointing at the list.
    private(set) var pointer: CGPoint?
    @ObservationIgnored private var letGo: Task<Void, Never>?
    var confirming = false
    private(set) var removing = false
    var report: String?
    private(set) var skipped: [RemovalResult] = []
    /// Bumped after a removal, because the nodes themselves are not observed.
    private(set) var version = 0

    /// Where the folder being shown grew from, as a fraction of the map, and which way we are moving.
    private(set) var zoomPoint = CGPoint(x: 0.5, y: 0.5)
    private(set) var zoomingIn = true
    @ObservationIgnored private var entryPoints: [ObjectIdentifier: CGPoint] = [:]

    private var back: [FolderNode] = []
    private var forward: [FolderNode] = []
    private var progress: ScanProgress?
    @ObservationIgnored private var reasons: [ObjectIdentifier: String?] = [:]
    @ObservationIgnored var onRemoved: ([String]) -> Void = { _ in }

    var canGoBack: Bool { !back.isEmpty && !removing }
    var canGoForward: Bool { !forward.isEmpty && !removing }
    var pickedList: [FolderNode] { picked.values.sorted { $0.bytes > $1.bytes } }
    var pickedBytes: Int64 { picked.values.reduce(0) { $0 + $1.bytes } }

    // MARK: Scanning

    func scan() {
        guard !scanning, !removing else { return }
        let progress = ScanProgress(), path = scope.path
        self.progress = progress
        reset()
        tree = nil; current = nil
        failed = false; scanning = true
        liveBytes = 0; liveItems = 0; livePath = ""
        Task {
            while scanning, self.progress === progress {
                liveBytes = progress.bytes; liveItems = progress.items; livePath = progress.currentPath
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
        Task {
            let found = await inBackground { FolderTree.scan(path, progress: progress) }
            guard self.progress === progress else { return }
            scanning = false
            tree = found
            current = found?.root
            failed = found == nil && !progress.isCancelled
        }
    }

    func stop() { progress?.cancel() }

    func startOver() {
        guard !removing else { return }
        reset(); tree = nil; current = nil
    }

    private func reset() {
        back = []; forward = []; picked = [:]; small = nil; dropHover(); report = nil; skipped = []; reasons = [:]
        entryPoints = [:]; zoomPoint = CGPoint(x: 0.5, y: 0.5); zoomingIn = true
    }

    // MARK: Pointing

    func hover(_ node: FolderNode?, at point: CGPoint? = nil) {
        letGo?.cancel(); letGo = nil
        if hovered !== node { hovered = node }
        guard let node else {
            letGo = Task {
                try? await Task.sleep(nanoseconds: 130_000_000)
                if !Task.isCancelled { dropHover() }
            }
            return
        }
        if pointer != point { pointer = point }
        if focus !== node { focus = node }
    }

    private func dropHover() {
        letGo?.cancel(); letGo = nil
        hovered = nil; focus = nil; pointer = nil
    }

    // MARK: Moving around

    /// `point` is where the folder was clicked on the map, so it can open out from there.
    func open(_ node: FolderNode, from point: CGPoint? = nil) {
        guard node.isFolder, node !== current, !removing else { return }
        if let point { entryPoints[ObjectIdentifier(node)] = point }
        if let current { back.append(current) }
        forward = []
        show(node)
    }

    func goBack() {
        guard canGoBack, let node = back.popLast() else { return }
        if let current { forward.append(current) }
        show(node)
    }

    func goForward() {
        guard canGoForward, let node = forward.popLast() else { return }
        if let current { back.append(current) }
        show(node)
    }

    private func show(_ node: FolderNode) {
        // Going up closes back towards the folder we came out of.
        zoomingIn = !(current?.isInside(node) ?? false)
        let anchor = zoomingIn ? node : (current ?? node)
        zoomPoint = entryPoints[ObjectIdentifier(anchor)] ?? CGPoint(x: 0.5, y: 0.5)
        current = node; small = nil; loadingSmall = false; dropHover(); report = nil
        // Folders with only small things inside would otherwise look empty.
        if node.children.isEmpty && !node.blocked { showSmall() }
    }

    func showSmall() {
        guard let tree, let node = current, small == nil, !loadingSmall else { return }
        loadingSmall = true
        let read = tree.smallItemsReader(for: node)
        Task {
            let list = await inBackground(read)
            guard current === node else { return }
            small = list; loadingSmall = false
        }
    }

    func path(_ node: FolderNode) -> String { tree?.path(of: node) ?? "" }

    // MARK: Picking and removing

    private func item(_ node: FolderNode) -> SweepItem {
        SweepItem(path: path(node), name: node.name, note: "Picked in the disk map", category: .large, risk: .review,
                  rule: .chosen, size: node.bytes, modified: node.modified)
    }

    /// Why something can't be removed from here, or nil if it can.
    func blockReason(_ node: FolderNode) -> String? {
        let id = ObjectIdentifier(node)
        if let known = reasons[id] { return known }
        var reason: String?
        if node.parent == nil {
            reason = "Top of the scan"
        } else {
            do { try SafetyGuard().check(item(node)) } catch { reason = (error as? SafetyError)?.reason ?? "Protected" }
        }
        reasons[id] = .some(reason)
        return reason
    }

    func isPicked(_ node: FolderNode) -> Bool { picked[ObjectIdentifier(node)] != nil }

    func toggle(_ node: FolderNode) {
        guard blockReason(node) == nil, !removing else { return }
        let id = ObjectIdentifier(node)
        if picked.removeValue(forKey: id) != nil { return }
        // Picking a folder covers what is inside it, so nothing is counted twice.
        let above = Set(node.trail.map { ObjectIdentifier($0) })
        picked = picked.filter { key, other in !above.contains(key) && !other.trail.contains { $0 === node } }
        picked[id] = node
    }

    func clearPicked() { picked = [:] }

    func removePicked() {
        confirming = false
        guard !removing, let tree, !picked.isEmpty else { return }
        let nodes = pickedList, items = nodes.map { item($0) }
        removing = true; report = nil; skipped = []
        Task {
            // Always the Trash: these are your own files, not something an app can rebuild.
            let results = await inBackground { Cleaner().remove(items, mode: .trash) }
            var bytes: Int64 = 0, gone: [String] = []
            for (node, result) in zip(nodes, results) where result.problem == nil {
                bytes += node.bytes; gone.append(result.item.path)
                tree.remove(node)
                small?.removeAll { $0 === node }
            }
            skipped = results.filter { $0.problem != nil }
            picked = [:]; dropHover(); reasons = [:]
            leaveRemovedFolders(tree)
            version += 1
            removing = false
            report = gone.isEmpty ? "Nothing was moved" : "\(formatBytes(bytes)) moved to Trash. Empty the Trash to free the space."
            onRemoved(gone)
        }
    }

    /// Updates the map after Smart Scan removed something, without scanning again.
    func forget(_ paths: [String]) {
        guard let tree else { return }
        for path in paths { if let node = tree.node(at: path) { tree.remove(node) } }
        picked = picked.filter { isAttached($0.value, tree) }
        reasons = [:]; dropHover(); small = nil
        leaveRemovedFolders(tree)
        version += 1
    }

    private func isAttached(_ node: FolderNode, _ tree: FolderTree) -> Bool { node.trail.first === tree.root }

    private func leaveRemovedFolders(_ tree: FolderTree) {
        back = back.filter { isAttached($0, tree) }
        forward = forward.filter { isAttached($0, tree) }
        if let current, !isAttached(current, tree) { self.current = back.popLast() ?? tree.root; small = nil }
    }
}
