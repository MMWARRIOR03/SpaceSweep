import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct SizeResult: Sendable, Equatable {
    public var bytes: Int64 = 0
    /// Folders macOS would not let us open.
    public var denied = 0
}

public struct FileInfo: Sendable {
    public enum Kind: Sendable { case file, directory, link, other }
    public let kind: Kind
    /// Space really used on disk, not the advertised length. Matters for sparse files such as Docker.raw.
    public let bytes: Int64
    public let modified: Date
    let device: UInt64
    let inode: UInt64
    let links: UInt64
    let cloudOnly: Bool
}

public enum Disk {
    public static func info(_ path: String) -> FileInfo? {
        var s = stat()
        guard lstat(path, &s) == 0 else { return nil }
        return convert(s)
    }

    private static func convert(_ s: stat) -> FileInfo {
        let kind: FileInfo.Kind
        switch s.st_mode & S_IFMT {
        case S_IFREG: kind = .file
        case S_IFDIR: kind = .directory
        case S_IFLNK: kind = .link
        default: kind = .other
        }
        #if canImport(Darwin)
        let time = s.st_mtimespec
        let cloud = s.st_flags & 0x4000_0000 != 0 // SF_DATALESS: stored in iCloud only
        #else
        let time = s.st_mtim
        let cloud = false
        #endif
        return FileInfo(kind: kind, bytes: Int64(s.st_blocks) * 512,
                        modified: Date(timeIntervalSince1970: Double(time.tv_sec)),
                        device: UInt64(truncatingIfNeeded: s.st_dev), inode: UInt64(s.st_ino),
                        links: UInt64(s.st_nlink), cloudOnly: cloud)
    }

    /// Names inside a folder, or nil if it can't be opened.
    public static func list(_ path: String) -> [String]? {
        guard let dir = opendir(path) else { return nil }
        defer { closedir(dir) }
        var names: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
            }
            if name != "." && name != ".." { names.append(name) }
        }
        return names
    }

    /// Visits everything directly inside a folder. Returns false if macOS won't open it.
    static func eachEntry(_ path: String, _ visit: (String, FileInfo) -> Void) -> Bool {
        guard let dir = opendir(path) else { return false }
        defer { closedir(dir) }
        let fd = dirfd(dir)
        while let entry = readdir(dir) {
            var s = stat()
            let name: String? = withUnsafePointer(to: &entry.pointee.d_name) {
                let c = UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self)
                // Relative to the open folder, which is much faster than looking up the full path each time.
                guard fstatat(fd, c, &s, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
                return String(cString: c)
            }
            guard let name, name != ".", name != ".." else { continue }
            visit(name, convert(s))
        }
        return true
    }

    /// Total space used by a file or folder. Never follows links or crosses to another disk.
    public static func measure(_ path: String, progress: ScanProgress? = nil) -> SizeResult {
        var result = SizeResult()
        guard let root = info(path) else { return result }
        result.bytes = root.bytes
        guard root.kind == .directory, !root.cloudOnly else { return result }

        var stack = [path]
        var seenLinks = Set<UInt64>()
        while let folder = stack.popLast() {
            if progress?.isCancelled == true { return result }
            progress?.visit(folder)
            let opened = eachEntry(folder) { name, i in
                guard i.device == root.device else { return }
                if i.kind != .directory && i.links > 1 && !seenLinks.insert(i.inode).inserted { return }
                result.bytes += i.bytes
                if i.kind == .directory && !i.cloudOnly { stack.append(folder + "/" + name) }
            }
            if !opened { result.denied += 1 }
        }
        return result
    }

    /// Measures several paths at once, keeping their order.
    public static func measureAll(_ paths: [String], progress: ScanProgress? = nil,
                                  each: (@Sendable (Int, SizeResult) -> Void)? = nil) -> [SizeResult] {
        guard !paths.isEmpty else { return [] }
        let box = ResultBox(count: paths.count)
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            if progress?.isCancelled == true { return }
            let m = measure(paths[i], progress: progress)
            box.set(i, m)
            each?(i, m)
        }
        return box.values
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var values: [SizeResult]
        init(count: Int) { values = Array(repeating: SizeResult(), count: count) }
        func set(_ i: Int, _ m: SizeResult) { lock.lock(); values[i] = m; lock.unlock() }
    }
}

public struct VolumeSpace: Sendable, Equatable {
    public let total: Int64
    /// Available space as System Settings shows it. Includes `purgeable`.
    public let free: Int64
    /// The part of `free` that still holds files macOS will remove by itself when space is needed.
    public let purgeable: Int64
    public var used: Int64 { max(0, total - free) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    public init(total: Int64, empty: Int64, available: Int64? = nil) {
        self.total = total
        free = min(total, max(empty, available ?? empty))
        purgeable = max(0, free - empty)
    }

    public static func current(path: String = NSHomeDirectory()) -> VolumeSpace {
        let a = try? FileManager.default.attributesOfFileSystem(forPath: path)
        #if os(macOS)
        let available = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
        #else
        let available: Int64? = nil
        #endif
        return VolumeSpace(total: (a?[.systemSize] as? NSNumber)?.int64Value ?? 0,
                           empty: (a?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0,
                           available: available)
    }
}

/// Finder-style sizes: 1 GB is 1,000,000,000 bytes.
public func formatBytes(_ n: Int64) -> String {
    let units = ["bytes", "KB", "MB", "GB", "TB"]
    var value = Double(max(0, n)), i = 0
    while value >= 999.5 && i < units.count - 1 { value /= 1000; i += 1 }
    if i == 0 { return "\(Int(value)) bytes" }
    let decimals = i >= 3 && value < 99.95 ? 1 : 0
    return String(format: "%.\(decimals)f %@", value, units[i] as NSString)
}
