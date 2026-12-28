import Foundation
import Observation
import SweepCore

enum Pane: Hashable {
    case home
    case category(SweepCategory)
    case map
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
    /// The one category that was cleared, or nil for everything selected.
    let only: SweepCategory?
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
    /// What had been measured when the current category started, to show its own running total.
    private(set) var bytesBefore: Int64 = 0
    private(set) var space = VolumeSpace.current()
    private(set) var fullDiskAccess = MacBridge.hasFullDiskAccess

    var confirming = false
    /// What the confirmation covers: one category, or nil for everything selected.
    private(set) var clearing: SweepCategory?
    private(set) var cleaning = false
    private(set) var cleanedCount = 0
    private(set) var cleaningTotal = 0
    var summary: CleanSummary?

    let map = MapModel()
    private var progress: ScanProgress?

    init() {
        map.onRemoved = { [weak self] paths in
            self?.forget(paths)
            self?.refreshStatus()
        }
    }

    /// Drops scan results that were removed from the disk map, or sat inside something that was.
    private func forget(_ paths: [String]) {
        for c in SweepCategory.allCases {
            items[c]?.removeAll { item in paths.contains { item.path == $0 || item.path.hasPrefix($0 + "/") } }
        }
        selected.formIntersection(allItems.map(\.id))
    }

    // MARK: Totals

    var allItems: [SweepItem] { SweepCategory.allCases.flatMap { items[$0] ?? [] } }
    var selectedItems: [SweepItem] { selectedItems(only: nil) }
    func selectedItems(only category: SweepCategory?) -> [SweepItem] {
        SweepSelection.targets(in: items, ticked: selected, only: category)
    }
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
        livePath = ""; liveBytes = 0; bytesBefore = 0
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
                bytesBefore = progress.bytes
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

    /// Asks before clearing. Pass a category to leave every other category alone.
    func askToClear(only category: SweepCategory? = nil) {
        guard !cleaning, phase == .ready, !selectedItems(only: category).isEmpty else { return }
        clearing = category
        confirming = true
    }

    /// Closes the finished screen, going back to the category that was cleared if anything is left in it.
    func finish() {
        let only = summary?.only
        summary = nil
        if let only, !(items[only] ?? []).isEmpty { pane = .category(only) }
    }

    func clean(_ mode: RemovalMode) {
        let only = clearing, targets = selectedItems(only: only)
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
            map.forget(removed.map(\.path))
            summary = CleanSummary(mode: mode, only: only, removed: removed, skipped: results.filter { $0.problem != nil })
            cleaning = false
            refreshStatus()
        }
    }
}
