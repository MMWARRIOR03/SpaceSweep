import Foundation

public enum SweepCategory: String, CaseIterable, Identifiable, Sendable {
    case caches, projects, packages, logs, installers, large, machines
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .caches: return "App Caches"
        case .projects: return "Project Builds"
        case .packages: return "Developer Tools"
        case .logs: return "Logs"
        case .installers: return "Installers"
        case .large: return "Large Files"
        case .machines: return "VMs & Models"
        }
    }

    public var summary: String {
        switch self {
        case .caches: return "Temporary files that apps rebuild when they need them."
        case .projects: return "Build output and dependencies inside your code projects. Source code is never listed."
        case .packages: return "Package downloads, Xcode leftovers and outdated editor extensions."
        case .logs: return "Old activity and crash logs written by apps."
        case .installers: return "Disk images and installer packages you may be finished with."
        case .large: return "Your biggest files. Nothing here is ever selected for you."
        case .machines: return "Virtual machines, Docker, emulators and AI models. Remove these in their own app."
        }
    }

    public var symbol: String {
        switch self {
        case .caches: return "square.stack.3d.up"
        case .projects: return "hammer"
        case .packages: return "shippingbox"
        case .logs: return "doc.text"
        case .installers: return "arrow.down.circle"
        case .large: return "doc.richtext"
        case .machines: return "desktopcomputer"
        }
    }
}

public enum Risk: Int, Sendable, Comparable {
    /// Rebuilt or downloaded again automatically. Selected by default.
    case safe
    /// Might matter. Never selected by default.
    case review
    /// Shown for information. This app will not delete it.
    case guided
    public static func < (a: Risk, b: Risk) -> Bool { a.rawValue < b.rawValue }
}

/// Why an item was listed. Checked again immediately before anything is removed.
public enum Rule: Sendable, Equatable {
    /// A direct child of this folder (path relative to home).
    case childOf(String)
    /// Exactly this path (relative to home).
    case exact(String)
    case projectArtifact
    case obsoleteExtension
    case installer
    case largeFile
    /// Picked by hand in the disk map.
    case chosen
    case guided
}

public struct SweepItem: Identifiable, Sendable, Equatable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let note: String
    public let category: SweepCategory
    public let risk: Risk
    public let rule: Rule
    public var size: Int64
    public var modified: Date?
    /// Bundle identifiers of apps that use this item, for the "quit first" warning.
    public var bundleIDs: [String]
    /// The app to open for guided items.
    public var managedBy: String?

    public init(path: String, name: String, note: String, category: SweepCategory, risk: Risk, rule: Rule,
                size: Int64 = 0, modified: Date? = nil, bundleIDs: [String] = [], managedBy: String? = nil) {
        self.path = path; self.name = name; self.note = note; self.category = category
        self.risk = risk; self.rule = rule; self.size = size; self.modified = modified
        self.bundleIDs = bundleIDs; self.managedBy = managedBy
    }
}

/// Shared between the scanning threads and the interface.
public final class ScanProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _path = ""
    private var _bytes: Int64 = 0
    private var _items = 0
    private var _cancelled = false
    public init() {}
    public var currentPath: String { lock.lock(); defer { lock.unlock() }; return _path }
    public var bytes: Int64 { lock.lock(); defer { lock.unlock() }; return _bytes }
    public var items: Int { lock.lock(); defer { lock.unlock() }; return _items }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    public func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    func visit(_ path: String) { lock.lock(); _path = path; lock.unlock() }
    func add(_ n: Int64, items: Int = 0) { lock.lock(); _bytes += n; _items += items; lock.unlock() }
}
