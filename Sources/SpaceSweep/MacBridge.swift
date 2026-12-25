import AppKit
import SweepCore

/// Small wrappers around macOS services.
@MainActor
enum MacBridge {
    private static var icons: [String: NSImage] = [:]

    static func icon(for item: SweepItem) -> NSImage {
        if let cached = icons[item.id] { return cached }
        let ids = item.bundleIDs + [item.managedBy].compactMap { $0 }
        let app = ids.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        let image = NSWorkspace.shared.icon(forFile: app?.path ?? item.path)
        icons[item.id] = image
        return image
    }

    static func icon(forPath path: String) -> NSImage {
        if let cached = icons[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons[path] = image
        return image
    }

    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    static func canOpen(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    static func openApp(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    static func openTrash() {
        NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
    }

    /// Names of open apps that use any of these items.
    static func runningApps(using items: [SweepItem]) -> [String] {
        let wanted = Set(items.flatMap(\.bundleIDs).map { $0.lowercased() })
        let names = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard let id = app.bundleIdentifier?.lowercased(), wanted.contains(id) else { return nil }
            return app.localizedName
        }
        return Array(Set(names)).sorted()
    }

    /// Without Full Disk Access macOS hides some folders, so sizes come out too small.
    static var hasFullDiskAccess: Bool {
        let handle = FileHandle(forReadingAtPath: NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db")
        try? handle?.close()
        return handle != nil
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
