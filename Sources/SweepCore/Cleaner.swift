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
        case .chosen:
            try checkChosen(relative, name: name, parent: parent)
        case .guided:
            throw fail("This item must be removed in its own app")
        }
    }

    /// Bundles that belong to an app. Neither they nor anything inside them can be picked in the disk map.
    static let ownedBundles: [String: String] = [
        "photoslibrary": "Managed by Photos", "musiclibrary": "Managed by Music", "tvlibrary": "Managed by TV",
        "imovielibrary": "Managed by iMovie", "vmwarevm": "Delete it in VMware Fusion", "utm": "Delete it in UTM",
        "pvm": "Delete it in Parallels", "vbox": "Delete it in VirtualBox",
    ]

    /// Extra limits for things picked by hand: ordinary files only, never app data, settings or hidden files.
    private func checkChosen(_ relative: String, name: String, parent: String) throws {
        let parts = relative.split(separator: "/").map(String.init)
        for part in parts {
            if let why = Self.ownedBundles[(part as NSString).pathExtension.lowercased()] { throw SafetyError(reason: why) }
            if part.hasPrefix(".") { throw SafetyError(reason: "Hidden files are kept: tools may rely on them") }
        }
        for part in parts.dropLast() where (part as NSString).pathExtension.lowercased() == "app" {
            throw SafetyError(reason: "Part of an app")
        }
        let first = parts[0].lowercased()
        if ["virtual machines.localized", "virtualbox vms", "parallels"].contains(first) {
            throw SafetyError(reason: "Delete virtual machines in their own app")
        }
        if first == "library" {
            let area = parts.count > 1 ? parts[1].lowercased() : ""
            guard parts.count > 2, area == "caches" || area == "logs" else { throw SafetyError(reason: "App data: remove it in its own app") }
            if Rules.isSystemOwned(parts[2]) { throw SafetyError(reason: "Belongs to macOS") }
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

/// Works out exactly which items a clean-up covers.
public enum SweepSelection {
    /// Ticked items, from one category or from all of them. Guided items are never included.
    public static func targets(in items: [SweepCategory: [SweepItem]], ticked: Set<String>, only category: SweepCategory? = nil) -> [SweepItem] {
        let categories = category.map { [$0] } ?? SweepCategory.allCases
        return categories.flatMap { items[$0] ?? [] }.filter { ticked.contains($0.id) && $0.risk != .guided }
    }
}
