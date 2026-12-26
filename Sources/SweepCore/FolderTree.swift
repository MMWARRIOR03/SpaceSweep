import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A file or folder in a finished scan.
public final class FolderNode: Identifiable, @unchecked Sendable {
    public let name: String
    public let isFolder: Bool
    public let modified: Date
    /// Space used, including everything inside.
    public internal(set) var bytes: Int64
    /// Files and folders inside, at every level.
    public internal(set) var items = 0
    /// Folders inside, at every level, that macOS would not open.
    public internal(set) var denied = 0
    /// This folder itself could not be opened.
    public internal(set) var blocked = false
    /// Larger things directly inside, biggest first.
    public internal(set) var children: [FolderNode] = []
    /// Things directly inside that are too small to keep one by one.
    public internal(set) var smallCount = 0
    public internal(set) var smallBytes: Int64 = 0
    public internal(set) weak var parent: FolderNode?

    init(name: String, isFolder: Bool, bytes: Int64, modified: Date, parent: FolderNode?) {
        self.name = name; self.isFolder = isFolder; self.bytes = bytes; self.modified = modified; self.parent = parent
    }

    /// From the top of the scan down to this node.
    public var trail: [FolderNode] {
        var result = [self], next = parent
        while let n = next { result.append(n); next = n.parent }
        return result.reversed()
    }
}

/// The result of scanning a folder once. Browsing it reads from memory, not from disk.
public final class FolderTree: @unchecked Sendable {
    public let root: FolderNode
    public let rootPath: String
    public let scannedAt = Date()
    let threshold: Int64

    private init(root: FolderNode, rootPath: String, threshold: Int64) {
        self.root = root; self.rootPath = rootPath; self.threshold = threshold
    }

    /// Where macOS keeps everything that isn't part of its own sealed system.
    public static let wholeDisk = "/System/Volumes/Data"

    /// The everyday path of a node: /Users/me rather than /System/Volumes/Data/Users/me.
    public func path(of node: FolderNode) -> String {
        let parts = node.trail.dropFirst().map(\.name)
        guard rootPath == Self.wholeDisk else { return ([rootPath] + parts).joined(separator: "/") }
        guard let first = parts.first else { return "/" }
        let everyday = ["Users", "Applications", "Library", "opt", "private", "cores"].contains(first)
            || (first == "usr" && parts.count > 1 && parts[1] == "local")
        return (everyday ? "" : rootPath) + "/" + parts.joined(separator: "/")
    }

    /// The node at an everyday path, if the scan kept it.
    public func node(at path: String) -> FolderNode? {
        let base = rootPath == Self.wholeDisk && !path.hasPrefix(rootPath + "/") ? "" : rootPath
        guard path.hasPrefix(base + "/") else { return path == rootPath ? root : nil }
        var node = root
        for part in path.dropFirst(base.count + 1).split(separator: "/") {
            guard let next = node.children.first(where: { $0.name == part }) else { return nil }
            node = next
        }
        return node
    }

    /// Lists the small things in a folder. Read from disk, but quick because each one is small.
    public func smallItems(in node: FolderNode) -> [FolderNode] { smallItemsReader(for: node)() }

    /// The same work as a closure that is safe to run on another thread: it copies what it needs from the tree first.
    public func smallItemsReader(for node: FolderNode) -> @Sendable () -> [FolderNode] {
        let folder = path(of: node), kept = Set(node.children.map(\.name))
        return { Self.readSmallItems(folder: folder, kept: kept, parent: node) }
    }

    private static func readSmallItems(folder: String, kept: Set<String>, parent node: FolderNode) -> [FolderNode] {
        var found: [(String, FileInfo)] = []
        _ = Disk.eachEntry(folder) { name, info in if !kept.contains(name) { found.append((name, info)) } }
        let sizes = Disk.measureAll(found.map { folder + "/" + $0.0 })
        return zip(found, sizes).map { entry, size in
            let n = FolderNode(name: entry.0, isFolder: entry.1.kind == .directory, bytes: size.bytes, modified: entry.1.modified, parent: node)
            n.denied = size.denied
            n.blocked = size.denied > 0 && n.isFolder && Disk.list(folder + "/" + entry.0) == nil
            return n
        }.sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
    }

    /// Takes something out of the tree after it was removed from disk, so nothing needs scanning again.
    public func remove(_ node: FolderNode) {
        guard let parent = node.parent else { return }
        if let i = parent.children.firstIndex(where: { $0 === node }) {
            parent.children.remove(at: i)
        } else if parent.smallCount > 0 {
            parent.smallCount -= 1
            parent.smallBytes = max(0, parent.smallBytes - node.bytes)
        }
        var next: FolderNode? = parent
        while let n = next {
            n.bytes = max(0, n.bytes - node.bytes)
            n.items = max(0, n.items - node.items - 1)
            n.denied = max(0, n.denied - node.denied)
            n.parent?.children.sort { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
            next = n.parent
        }
        node.parent = nil
    }

    // MARK: Scanning

    /// Reads every folder once, using several threads. Returns nil if cancelled or if the folder can't be opened.
    /// Anything smaller than `keep` is added up per folder instead of being kept separately, which keeps memory use low.
    public static func scan(_ path: String, keep: Int64 = 1_000_000, progress: ScanProgress = ScanProgress()) -> FolderTree? {
        guard let info = Disk.info(path), info.kind == .directory, Disk.list(path) != nil else { return nil }
        let name = path == wholeDisk ? "Macintosh HD" : (path as NSString).lastPathComponent
        let root = FolderNode(name: name, isFolder: true, bytes: info.bytes, modified: info.modified, parent: nil)
        let crew = Crew(root: Job(node: root, path: path, parent: nil), device: info.device, keep: keep, progress: progress)
        let threads = min(8, max(2, ProcessInfo.processInfo.activeProcessorCount))
        DispatchQueue.concurrentPerform(iterations: threads) { _ in crew.work() }
        return progress.isCancelled ? nil : FolderTree(root: root, rootPath: path, threshold: keep)
    }

    private final class Job {
        let node: FolderNode, path: String, parent: Job?
        var waitingFor = 0
        init(node: FolderNode, path: String, parent: Job?) { self.node = node; self.path = path; self.parent = parent }
    }

    private final class Crew: @unchecked Sendable {
        private let gate = NSCondition(), linkLock = NSLock()
        private var queue: [Job], busy = 0, links = Set<UInt64>()
        private let device: UInt64, keep: Int64, progress: ScanProgress

        init(root: Job, device: UInt64, keep: Int64, progress: ScanProgress) {
            queue = [root]; self.device = device; self.keep = keep; self.progress = progress
        }

        func work() {
            while true {
                gate.lock()
                while queue.isEmpty && busy > 0 && !progress.isCancelled { gate.wait() }
                guard !progress.isCancelled, let job = queue.popLast() else {
                    gate.broadcast(); gate.unlock(); return
                }
                busy += 1
                gate.unlock()

                let folders = read(job)

                gate.lock()
                busy -= 1
                job.waitingFor = folders.count
                if folders.isEmpty { finish(job) } else { queue += folders }
                gate.broadcast()
                gate.unlock()
            }
        }

        /// Reads one folder. Only this thread touches the node until the folder is handed back.
        private func read(_ job: Job) -> [Job] {
            progress.visit(job.path)
            let node = job.node
            var folders: [Job] = [], added = node.bytes, count = 0
            let opened = Disk.eachEntry(job.path) { name, i in
                guard i.device == device else { return }
                if i.kind == .directory && !i.cloudOnly {
                    let child = FolderNode(name: name, isFolder: true, bytes: i.bytes, modified: i.modified, parent: node)
                    folders.append(Job(node: child, path: job.path + "/" + name, parent: job))
                    return
                }
                var bytes = i.bytes
                if i.links > 1 && i.kind != .directory {
                    linkLock.lock()
                    if !links.insert(i.inode).inserted { bytes = 0 }
                    linkLock.unlock()
                }
                count += 1; added += bytes
                node.bytes += bytes; node.items += 1
                if bytes >= keep {
                    node.children.append(FolderNode(name: name, isFolder: false, bytes: bytes, modified: i.modified, parent: node))
                } else {
                    node.smallCount += 1; node.smallBytes += bytes
                }
            }
            if !opened { node.blocked = true; node.denied = 1 }
            progress.add(added, items: count + 1)
            return folders
        }

        /// Adds a completed folder to its parent, and so on upwards. Called with the gate locked.
        private func finish(_ job: Job) {
            var current = job
            while true {
                let node = current.node
                node.children.sort { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
                guard let up = current.parent else { return }
                let parent = up.node
                parent.bytes += node.bytes
                parent.items += node.items + 1
                parent.denied += node.denied
                if node.bytes >= keep {
                    parent.children.append(node)
                } else {
                    parent.smallCount += 1; parent.smallBytes += node.bytes
                }
                up.waitingFor -= 1
                if up.waitingFor > 0 { return }
                current = up
            }
        }
    }
}

/// Lays out rectangles whose areas match their values, keeping them as square as possible.
public enum TileMap {
    public static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
        let scale = Double(rect.width * rect.height) / total
        // Largest first gives the best shapes. Results go back in the caller's order.
        let order = values.indices.sorted { values[$0] > values[$1] }
        var result = [CGRect](repeating: .zero, count: values.count)
        var free = rect, i = 0
        while i < order.count, values[order[i]] > 0 {
            let side = Double(min(free.width, free.height))
            guard side > 0 else { break }
            var row: [Double] = [], sum = 0.0, worst = Double.infinity, j = i
            while j < order.count {
                let area = values[order[j]] * scale
                guard area > 0 else { break }
                let newSum = sum + area, big = row.first ?? area
                let w = max(side * side * big / (newSum * newSum), newSum * newSum / (side * side * area))
                if w > worst { break }
                row.append(area); sum = newSum; worst = w; j += 1
            }
            let depth = CGFloat(sum / side)
            var offset: CGFloat = 0
            for (k, area) in row.enumerated() {
                let length = CGFloat(area / sum * side)
                result[order[i + k]] = free.width >= free.height
                    ? CGRect(x: free.minX, y: free.minY + offset, width: depth, height: length)
                    : CGRect(x: free.minX + offset, y: free.minY, width: length, height: depth)
                offset += length
            }
            if free.width >= free.height {
                free = CGRect(x: free.minX + depth, y: free.minY, width: max(0, free.width - depth), height: free.height)
            } else {
                free = CGRect(x: free.minX, y: free.minY + depth, width: free.width, height: max(0, free.height - depth))
            }
            i = j
        }
        return result
    }
}

/// Where each thing in a folder goes on the map.
public struct TilePlan {
    public struct Tile: Identifiable {
        public let node: FolderNode
        public let frame: CGRect
        /// Position in the folder's list, so the list and the map can share colours.
        public let index: Int
        public var id: ObjectIdentifier { node.id }
    }
    public var tiles: [Tile] = []
    /// Space for everything without a tile of its own, if there is enough of it to be worth drawing.
    public var rest: CGRect?
    public var restBytes: Int64 = 0
    /// How many listed things ended up in `rest`.
    public var restCount = 0

    public init() {}
}

extension TileMap {
    /// Gives a tile to everything that would be big enough to see. The remainder is drawn as one tile, or left out
    /// if it would only be a sliver.
    public static func plan(_ node: FolderNode, in rect: CGRect, smallest: Double = 900, limit: Int = 24) -> TilePlan {
        var plan = TilePlan()
        guard node.bytes > 0, rect.width > 1, rect.height > 1 else { return plan }
        let perByte = Double(rect.width * rect.height) / Double(node.bytes)
        let shown = node.children.prefix(limit).prefix { Double($0.bytes) * perByte >= smallest }
        let covered: Int64 = shown.reduce(0) { $0 + $1.bytes }
        plan.restBytes = max(0, node.bytes - covered)
        plan.restCount = node.children.count - shown.count + node.smallCount
        var values = shown.map { Double($0.bytes) }
        let drawRest = shown.isEmpty || Double(plan.restBytes) * perByte >= smallest
        if drawRest { values.append(Double(plan.restBytes)) }
        let frames = layout(values, in: rect)
        plan.tiles = shown.enumerated().map { TilePlan.Tile(node: $1, frame: frames[$0], index: $0) }
        if drawRest { plan.rest = frames.last }
        return plan
    }
}

extension FolderNode {
    /// Skips folders that hold almost nothing but one other folder, such as Users with a single account in it.
    public var firstBranch: FolderNode {
        var node = self
        while let only = node.children.first, only.isFolder, !only.children.isEmpty,
              Double(only.bytes) >= Double(node.bytes) * 0.95 { node = only }
        return node
    }

    /// Follows the biggest folder down for as long as it holds a large part of its parent.
    public var hotspot: FolderNode? {
        var node = self, depth = 0
        while let big = node.children.first(where: { $0.isFolder }), !big.children.isEmpty,
              Double(big.bytes) >= Double(node.bytes) * 0.35 { node = big; depth += 1 }
        return depth >= 2 ? node : nil
    }

    /// The thing directly inside `folder` that is, or contains, this node.
    public func branch(under folder: FolderNode) -> FolderNode? {
        var node = self
        while let up = node.parent { if up === folder { return node }; node = up }
        return nil
    }

    public func isInside(_ other: FolderNode) -> Bool {
        var next: FolderNode? = self
        while let n = next { if n === other { return true }; next = n.parent }
        return false
    }
}

/// Splits a bar between values, giving very small ones enough width to see and point at.
public enum BarLayout {
    public static func widths(_ values: [Double], total width: Double, minimum: Double) -> [Double] {
        guard !values.isEmpty, width > 0 else { return values.map { _ in 0 } }
        // Not enough room for the minimum: share the bar equally.
        guard minimum * Double(values.count) < width else { return values.map { _ in width / Double(values.count) } }
        var small = Set<Int>()
        while true {
            let room = width - minimum * Double(small.count)
            let sum = values.indices.reduce(0.0) { small.contains($1) ? $0 : $0 + max(0, values[$1]) }
            let share: (Int) -> Double = { sum > 0 ? max(0, values[$0]) / sum * room : 0 }
            let more = values.indices.filter { !small.contains($0) && share($0) < minimum }
            if more.isEmpty { return values.indices.map { small.contains($0) ? minimum : share($0) } }
            if small.count + more.count == values.count { return values.map { _ in width / Double(values.count) } }
            small.formUnion(more)
        }
    }
}

/// Keeps hover cards on screen and out of the way.
public enum CardPlacement {
    /// Just below and right of the pointer, flipping to the other side where there is no room.
    public static func near(_ p: CGPoint, size: CGSize, in area: CGRect) -> CGPoint {
        let x = p.x + 20 + size.width <= area.maxX ? p.x + 20 : p.x - 16 - size.width
        let y = p.y + 22 + size.height <= area.maxY ? p.y + 22 : p.y - 14 - size.height
        return clamp(CGPoint(x: x, y: y), size, area)
    }

    /// Next to a tile without covering it if possible. A tile that fills the map gets the card in its far corner.
    public static func beside(_ target: CGRect?, start: CGPoint, size: CGSize, in area: CGRect) -> CGPoint {
        guard let t = target else { return clamp(CGPoint(x: start.x + 26, y: start.y - size.height / 2), size, area) }
        let gap: CGFloat = 12
        let options = [
            CGPoint(x: t.maxX + gap, y: t.midY - size.height / 2),
            CGPoint(x: t.midX - size.width / 2, y: t.maxY + gap),
            CGPoint(x: t.midX - size.width / 2, y: t.minY - gap - size.height),
            CGPoint(x: t.minX - gap - size.width, y: t.midY - size.height / 2),
        ]
        for option in options {
            let spot = clamp(option, size, area)
            if !CGRect(origin: spot, size: size).intersects(t) { return spot }
        }
        return clamp(CGPoint(x: t.maxX - gap - size.width, y: t.maxY - gap - size.height), size, area)
    }

    private static func clamp(_ p: CGPoint, _ size: CGSize, _ area: CGRect) -> CGPoint {
        CGPoint(x: max(area.minX, min(p.x, area.maxX - size.width)), y: max(area.minY, min(p.y, area.maxY - size.height)))
    }
}

/// A value that chases a goal smoothly and never overshoots. Changing the goal halfway keeps the current speed,
/// so there is no jolt, and the result is the same at any frame rate.
public struct Follower: Sendable {
    public private(set) var value: Double
    public private(set) var speed = 0.0
    public init(_ value: Double = 0) { self.value = value }

    /// `stiffness` sets how quickly it arrives: about 5 divided by it, in seconds.
    public mutating func chase(_ goal: Double, for time: Double, stiffness: Double) {
        guard time > 0 else { return }
        let gap = value - goal, decay = exp(-stiffness * time)
        let carry = (speed + stiffness * gap) * time
        value = goal + (gap + carry) * decay
        speed = (speed - stiffness * carry) * decay
    }

    public mutating func jump(to goal: Double) { value = goal; speed = 0 }
}
