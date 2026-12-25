import Foundation
import Observation
import SweepCore

enum Pane: Hashable {
    case home
    case category(SweepCategory)
    case explorer
}

enum Phase: Equatable {
    case idle, scanning, ready
}

/// Runs slow file work away from the interface.
func inBackground<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { done in
        DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) }
    }
}

struct CleanSummary {
    let mode: RemovalMode
    let removed: [SweepItem]
    let skipped: [RemovalResult]
    var bytes: Int64 { removed.reduce(0) { $0 + $1.size } }
}

@MainActor
@Observable
final class AppModel {
    var pane: Pane = .home
    private(set) var phase: Phase = .idle
    private(set) var items: [SweepCategory: [SweepItem]] = [:]
    var selected: Set<String> = []
    private(set) var scanningNow: SweepCategory?
    private(set) var livePath = ""
    private(set) var liveBytes: Int64 = 0
    private(set) var space = VolumeSpace.current()
    private(set) var fullDiskAccess = MacBridge.hasFullDiskAccess

    var confirming = false
    private(set) var cleaning = false
    private(set) var cleanedCount = 0
    private(set) var cleaningTotal = 0
    var summary: CleanSummary?

    private var progress: ScanProgress?

    // MARK: Totals

    var allItems: [SweepItem] { SweepCategory.allCases.flatMap { items[$0] ?? [] } }
    var selectedItems: [SweepItem] { allItems.filter { selected.contains($0.id) } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    func total(_ c: SweepCategory) -> Int64 { (items[c] ?? []).reduce(0) { $0 + $1.size } }
    func selectedTotal(_ c: SweepCategory) -> Int64 {
        (items[c] ?? []).reduce(0) { $0 + (selected.contains($1.id) ? $1.size : 0) }
    }
    func total(_ r: Risk) -> Int64 { allItems.reduce(0) { $0 + ($1.risk == r ? $1.size : 0) } }

    func refreshStatus() {
        space = VolumeSpace.current()
        fullDiskAccess = MacBridge.hasFullDiskAccess
    }

    // MARK: Scanning

    func startScan() {
        guard phase != .scanning, !cleaning, !confirming else { return }
        let progress = ScanProgress()
        self.progress = progress
        items = [:]; selected = []; summary = nil
        livePath = ""; liveBytes = 0
        pane = .home
        phase = .scanning
        refreshStatus()

        Task {
            // Update the screen a few times a second rather than once per file.
            while phase == .scanning, self.progress === progress {
                livePath = progress.currentPath
                liveBytes = progress.bytes
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
        Task {
            let scanner = DiskScanner()
            for category in SweepCategory.allCases {
                scanningNow = category
                let found = await inBackground { scanner.scan(category, progress: progress) }
                if progress.isCancelled { break }
                items[category] = found
                selected.formUnion(found.filter { $0.risk == .safe }.map(\.id))
            }
            scanningNow = nil
            if progress.isCancelled {
                items = [:]; selected = []
                phase = .idle
            } else {
                phase = .ready
            }
            refreshStatus()
        }
    }

    func cancelScan() { progress?.cancel() }

    // MARK: Selecting

    func toggle(_ item: SweepItem) {
        guard item.risk != .guided else { return }
        if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
    }

    func setSelected(_ list: [SweepItem], _ on: Bool) {
        let ids = list.filter { $0.risk != .guided }.map(\.id)
        if on { selected.formUnion(ids) } else { selected.subtract(ids) }
    }

    // MARK: Cleaning

    func clean(_ mode: RemovalMode) {
        let targets = selectedItems
        confirming = false
        guard !targets.isEmpty, !cleaning else { return }
        cleaning = true
        cleanedCount = 0
        cleaningTotal = targets.count
        pane = .home
        Task {
            let cleaner = Cleaner()
            var results: [RemovalResult] = []
            for item in targets {
                results += await inBackground { cleaner.remove([item], mode: mode) }
                cleanedCount += 1
            }
            let removed = results.filter { $0.problem == nil }.map(\.item)
            let gone = Set(removed.map(\.id))
            for c in SweepCategory.allCases { items[c]?.removeAll { gone.contains($0.id) } }
            selected.subtract(gone)
            summary = CleanSummary(mode: mode, removed: removed, skipped: results.filter { $0.problem != nil })
            cleaning = false
            refreshStatus()
        }
    }
}

/// Browses real folder sizes, one level at a time.
@MainActor
@Observable
final class ExplorerModel {
    private(set) var folder = NSHomeDirectory()
    private(set) var entries: [FolderEntry]?
    private(set) var loading = false
    private(set) var blocked = false
    private(set) var liveBytes: Int64 = 0
    private var cache: [String: [FolderEntry]] = [:]
    private var progress: ScanProgress?

    var total: Int64 { (entries ?? []).reduce(0) { $0 + $1.bytes } }
    var deniedCount: Int { (entries ?? []).reduce(0) { $0 + $1.denied } }

    /// Folders from home down to the current one.
    var trail: [(name: String, path: String)] {
        let home = NSHomeDirectory()
        var result = [(name: "Home", path: home)], path = home
        for part in folder.dropFirst(home.count).split(separator: "/") {
            path += "/" + part
            result.append((name: String(part), path: path))
        }
        return result
    }

    func open(_ path: String, fresh: Bool = false) {
        progress?.cancel()
        folder = path
        blocked = false
        if !fresh, let known = cache[path] { entries = known; loading = false; return }
        let progress = ScanProgress()
        self.progress = progress
        entries = nil; loading = true; liveBytes = 0
        Task {
            while loading, self.progress === progress {
                liveBytes = progress.bytes
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        Task {
            let found = await inBackground { Explorer.contents(of: path, progress: progress) }
            guard self.progress === progress, !progress.isCancelled else { return }
            loading = false
            blocked = found == nil
            entries = found
            if let found { cache[path] = found }
        }
    }

    func stop() {
        progress?.cancel()
        progress = nil
        loading = false
    }
}
