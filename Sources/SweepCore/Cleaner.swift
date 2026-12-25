import Foundation

public enum RemovalMode: String, CaseIterable, Sendable {
    case trash, permanent
}

public struct SafetyError: Error, LocalizedError, Equatable {
    public let reason: String
    public var errorDescription: String? { reason }
}

/// The last check before removal. It trusts nothing from the scan: every condition is tested again on disk.
public struct SafetyGuard: Sendable {
    public let home: String
    public init(home: String = NSHomeDirectory()) { self.home = home }

    /// Never removed, never removed from, and never removed as part of a larger folder.
    static let sealed = [".ssh", ".gnupg", ".aws", ".kube", ".config/gcloud", "Library/Keychains", "Library/Mail", "Library/Messages",
                         "Library/Mobile Documents", "Library/CloudStorage", "Library/Application Support",
                         "Library/Preferences", "Library/Safari", "Library/Calendars", "Library/Contacts"]
    /// Can hold removable things, but must never go as a whole.
    static let anchors = ["", "Desktop", "Documents", "Downloads", "Library", "Library/Caches", "Library/Logs",
                          "Library/Containers", "Library/Group Containers", "Library/Developer", "Movies", "Music",
                          "Pictures", "Applications", "Developer", "Public"]

    public func check(_ item: SweepItem) throws {
        func fail(_ why: String) -> SafetyError { SafetyError(reason: why) }
        let path = item.path
        guard item.risk != .guided, item.rule != .guided else { throw fail("This item must be removed in its own app") }
        guard path.hasPrefix(home + "/"), !home.isEmpty, home != "/" else { throw fail("Outside your home folder") }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { throw fail("The path is not valid") }

        guard let info = Disk.info(path) else { throw fail("Already gone") }
        guard info.kind == .file || info.kind == .directory else { throw fail("Links are never removed") }

        // No folder on the way there may be a link, or we could end up deleting somewhere else.
        var step = home
        for part in path.dropFirst(home.count + 1).split(separator: "/").dropLast() {
            step += "/" + part
            guard Disk.info(step)?.kind == .directory else { throw fail("The path goes through a link") }
        }

        // macOS ignores letter case in paths by default, so compare without it.
        let relative = String(path.dropFirst(home.count + 1)), lower = relative.lowercased()
        for s in Self.sealed.map({ $0.lowercased() }) where lower == s || lower.hasPrefix(s + "/") || s.hasPrefix(lower + "/") {
            throw fail("Protected location")
        }
        for a in Self.anchors.map({ $0.lowercased() }) where lower == a || a.hasPrefix(lower + "/") { throw fail("Protected folder") }

        let name = (path as NSString).lastPathComponent
        let parent = (relative as NSString).deletingLastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        switch item.rule {
        case .childOf(let folder):
            guard ["Library/Caches", "Library/Logs"].contains(folder), parent == folder, !Rules.isSystemOwned(name)
            else { throw fail("Not where it was found") }
        case .exact(let expected):
            guard relative == expected, info.kind == .directory else { throw fail("Not where it was found") }
        case .projectArtifact:
            guard info.kind == .directory, Rules.projectArtifact(path) != nil else { throw fail("No longer looks like build output") }
            // A finished app may have appeared since the scan.
            if item.risk == .safe, name == "build", !Rules.finishedApps(in: path).isEmpty {
                throw fail("A finished app was built here since the scan")
            }
        case .obsoleteExtension:
            let folder = (path as NSString).deletingLastPathComponent
            guard Rules.editorFolders.contains(where: { parent == $0 + "/extensions" }),
                  Rules.obsoleteExtensions(in: folder).contains(name) else { throw fail("The editor is using this version again") }
        case .installer:
            guard info.kind == .file, Rules.installerTypes.contains(ext) else { throw fail("Not an installer file") }
        case .largeFile:
            guard info.kind == .file else { throw fail("Not a file") }
        case .guided:
            throw fail("This item must be removed in its own app")
        }
    }
}

public struct RemovalResult: Identifiable, Sendable {
    public var id: String { item.id }
    public let item: SweepItem
    /// nil when the item was removed.
    public let problem: String?
}

public struct Cleaner: Sendable {
    public let safety: SafetyGuard
    private let trash: @Sendable (URL) throws -> Void

    public init(home: String = NSHomeDirectory(), trash: (@Sendable (URL) throws -> Void)? = nil) {
        safety = SafetyGuard(home: home)
        self.trash = trash ?? { url in
            #if os(macOS)
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            #else
            throw SafetyError(reason: "The Trash is only available on a Mac")
            #endif
        }
    }

    public func remove(_ items: [SweepItem], mode: RemovalMode, each: (@Sendable (RemovalResult) -> Void)? = nil) -> [RemovalResult] {
        items.map { item in
            var problem: String?
            do {
                try safety.check(item)
                let url = URL(fileURLWithPath: item.path)
                switch mode {
                case .trash: try trash(url)
                case .permanent: try FileManager.default.removeItem(at: url)
                }
            } catch let e as SafetyError {
                problem = e.reason
            } catch {
                problem = Disk.info(item.path) == nil ? nil : "macOS didn’t allow it, or the item is in use"
            }
            let result = RemovalResult(item: item, problem: problem)
            each?(result)
            return result
        }
    }
}

/// One row in the folder explorer.
public struct FolderEntry: Identifiable, Sendable, Equatable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let isFolder: Bool
    public let bytes: Int64
    public let denied: Int
}

public enum Explorer {
    /// Everything directly inside a folder with its real size, biggest first. nil if macOS blocks the folder.
    public static func contents(of folder: String, progress: ScanProgress = ScanProgress()) -> [FolderEntry]? {
        guard let names = Disk.list(folder) else { return nil }
        let base = folder == "/" ? "" : folder
        let sizes = Disk.measureAll(names.map { base + "/" + $0 }, progress: progress) { _, m in progress.add(m.bytes) }
        return zip(names, sizes).map { name, m in
            let path = base + "/" + name
            return FolderEntry(path: path, name: name, isFolder: Disk.info(path)?.kind == .directory, bytes: m.bytes, denied: m.denied)
        }.sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
    }
}
