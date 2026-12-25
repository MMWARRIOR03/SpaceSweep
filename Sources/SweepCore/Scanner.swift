import Foundation

public struct DiskScanner: Sendable {
    public let home: String
    public let largeFileThreshold: Int64
    public init(home: String = NSHomeDirectory(), largeFileThreshold: Int64 = 250_000_000) {
        self.home = home; self.largeFileThreshold = largeFileThreshold
    }

    /// Finds and measures everything in one category, biggest first.
    public func scan(_ category: SweepCategory, progress: ScanProgress = ScanProgress()) -> [SweepItem] {
        var items: [SweepItem]
        switch category {
        case .caches: items = children("Library/Caches", category: .caches, note: "Rebuilt automatically")
        case .logs: items = children("Library/Logs", category: .logs, note: "Not needed for the app to work")
        case .projects: items = projects(progress)
        case .packages: items = packages()
        case .installers: items = installers(progress)
        case .large: items = largeFiles(progress)
        case .machines: items = machines()
        }
        let sizes = Disk.measureAll(items.map(\.path), progress: progress) { _, m in progress.add(m.bytes) }
        for i in items.indices { items[i].size = sizes[i].bytes }
        // Tiny entries only add noise.
        return items.filter { $0.size >= 1_000_000 }.sorted { ($0.size, $1.path) > ($1.size, $0.path) }
    }

    // MARK: Simple folders

    private func children(_ relative: String, category: SweepCategory, note: String) -> [SweepItem] {
        let folder = home + "/" + relative
        return (Disk.list(folder) ?? []).compactMap { name in
            let path = folder + "/" + name
            guard !Rules.isSystemOwned(name), let info = Disk.info(path), info.kind != .link else { return nil }
            let known = Rules.knownCaches[name]
            let ids = known?.ids ?? (name.split(separator: ".").count >= 3 ? [name] : [])
            return SweepItem(path: path, name: known?.name ?? name, note: note, category: category, risk: .safe,
                             rule: .childOf(relative), modified: info.modified, bundleIDs: ids)
        }
    }

    private func packages() -> [SweepItem] {
        typealias Entry = (path: String, name: String, note: String, risk: Risk)
        let fixed: [Entry] = [
            (".gradle/caches", "Gradle downloads", "Downloaded again when you build", .safe),
            (".npm/_cacache", "npm downloads", "Downloaded again when needed", .safe),
            (".cargo/registry/cache", "Cargo downloads", "Downloaded again when needed", .safe),
            (".bun/install/cache", "Bun downloads", "Downloaded again when needed", .safe),
            (".m2/repository", "Maven downloads", "Check first: may include libraries you installed by hand", .review),
            (".nuget/packages", "NuGet packages", "Downloaded again on restore", .review),
            (".pub-cache/hosted", "Dart and Flutter packages", "Run flutter pub get in each project afterwards", .review),
            ("go/pkg/mod", "Go modules", "Read-only files: use “go clean -modcache” instead", .guided),
            ("Library/Arduino15/staging", "Arduino downloads", "Leftovers from installing boards", .safe),
            ("Library/Developer/Xcode/DerivedData", "Xcode build data", "Rebuilt the next time you build", .safe),
            ("Library/Developer/Xcode/DerivedDataWorkaroundTemp", "Xcode temporary data", "Rebuilt when needed", .safe),
            ("Library/Developer/Xcode/iOS DeviceSupport", "iPhone debugging files", "Copied again when you connect the device", .review),
            ("Library/Developer/Xcode/Archives", "Xcode archives", "Check first: needed to read crash reports of released apps", .review),
            ("Library/Developer/CoreSimulator/Devices", "iOS simulators", "Remove in Xcode › Settings › Components", .guided),
        ]
        var items = fixed.compactMap { e -> SweepItem? in
            let path = home + "/" + e.path
            guard let info = Disk.info(path), info.kind == .directory else { return nil }
            let xcode = e.path.contains("/Xcode/") || e.path.contains("CoreSimulator")
            return SweepItem(path: path, name: e.name, note: e.note, category: .packages, risk: e.risk,
                             rule: e.risk == .guided ? .guided : .exact(e.path), modified: info.modified,
                             bundleIDs: xcode ? ["com.apple.dt.Xcode"] : [],
                             managedBy: e.path.contains("CoreSimulator") ? "com.apple.dt.Xcode" : nil)
        }
        for editor in Rules.editorFolders {
            let folder = home + "/" + editor + "/extensions"
            items += Rules.obsoleteExtensions(in: folder).map {
                SweepItem(path: folder + "/" + $0, name: $0, note: "Old version, already replaced by \(editor.dropFirst())",
                          category: .packages, risk: .safe, rule: .obsoleteExtension,
                          modified: Disk.info(folder + "/" + $0)?.modified)
            }
        }
        return items
    }

    // MARK: Projects

    /// Folders in home that never contain projects.
    private static let skipAtHome: Set<String> = ["Library", "Applications", "Movies", "Music", "Pictures", "Public",
        "Virtual Machines.localized", "VirtualBox VMs", "Parallels", "miniconda3", "anaconda3", "google-cloud-sdk", "go"]

    private func isBundle(_ name: String) -> Bool {
        let types = ["app", "photoslibrary", "imovielibrary", "xcarchive", "framework", "vmwarevm", "utm", "pvm",
                     "fcpbundle", "logicx", "bundle", "xcodeproj", "musiclibrary", "tvlibrary"]
        return types.contains((name as NSString).pathExtension.lowercased())
    }

    /// Walks ordinary folders in home. `enter` decides whether to go inside a folder.
    private func walk(_ progress: ScanProgress, maxDepth: Int, enter: (String, String) -> Bool,
                      file: (String, FileInfo) -> Void = { _, _ in }) {
        var stack: [(String, Int)] = []
        for name in Disk.list(home) ?? [] where !name.hasPrefix(".") && !Self.skipAtHome.contains(name) {
            let path = home + "/" + name
            guard let i = Disk.info(path) else { continue }
            if i.kind == .file { file(path, i) }
            if i.kind == .directory, !i.cloudOnly, !isBundle(name), enter(path, name) { stack.append((path, 1)) }
        }
        while let (dir, depth) = stack.popLast() {
            if progress.isCancelled { return }
            progress.visit(dir)
            for name in Disk.list(dir) ?? [] {
                let path = dir + "/" + name
                guard let i = Disk.info(path) else { continue }
                if i.kind == .file { file(path, i) }
                if i.kind == .directory, !i.cloudOnly, depth < maxDepth, !isBundle(name), enter(path, name) {
                    stack.append((path, depth + 1))
                }
            }
        }
    }

    private func projects(_ progress: ScanProgress) -> [SweepItem] {
        var items: [SweepItem] = []
        walk(progress, maxDepth: 9, enter: { path, name in
            if let match = Rules.projectArtifact(path) {
                let apps = name == "build" ? Rules.finishedApps(in: path) : []
                let note: String, risk: Risk
                if !apps.isEmpty {
                    risk = .review
                    note = "Contains finished apps: " + apps.prefix(3).joined(separator: ", ") + (apps.count > 3 ? "…" : "")
                } else {
                    risk = Rules.isUnrepeatable(match.note) ? .review : .safe
                    note = match.note
                }
                let project = URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
                items.append(SweepItem(path: path, name: "\(project) · \(match.label)", note: note, category: .projects,
                                       risk: risk, rule: .projectArtifact, modified: Disk.info(path)?.modified))
                return false
            }
            // Leave SDKs alone, and don't look inside hidden or dependency folders.
            return !name.hasPrefix(".") && name != "node_modules" && !Rules.exists(path + "/bin/flutter")
        })
        return items
    }

    // MARK: Files

    private func installers(_ progress: ScanProgress) -> [SweepItem] {
        var items: [SweepItem] = []
        walk(progress, maxDepth: 4, enter: { path, name in
            !name.hasPrefix(".") && Rules.projectArtifact(path) == nil && !Rules.exists(path + "/bin/flutter")
        }, file: { path, info in
            guard Rules.installerTypes.contains((path as NSString).pathExtension.lowercased()) else { return }
            items.append(SweepItem(path: path, name: (path as NSString).lastPathComponent,
                                   note: "Only needed to install the app again", category: .installers,
                                   risk: .review, rule: .installer, modified: info.modified))
        })
        return items
    }

    private func largeFiles(_ progress: ScanProgress) -> [SweepItem] {
        var items: [SweepItem] = []
        let limit = largeFileThreshold
        // Movies, Music and Pictures are skipped by walk(), so their libraries never show up here.
        walk(progress, maxDepth: 12, enter: { path, name in
            !name.hasPrefix(".") && Rules.projectArtifact(path) == nil
        }, file: { path, info in
            guard info.bytes >= limit,
                  !Rules.installerTypes.contains((path as NSString).pathExtension.lowercased()) else { return }
            items.append(SweepItem(path: path, name: (path as NSString).lastPathComponent, note: "Your file: open it before deciding",
                                   category: .large, risk: .review, rule: .largeFile, modified: info.modified))
        })
        return items
    }

    // MARK: Things to remove in their own app

    private func machines() -> [SweepItem] {
        var items: [SweepItem] = []
        func add(_ path: String, _ name: String, _ note: String, app: String?) {
            guard let info = Disk.info(path) else { return }
            items.append(SweepItem(path: path, name: name, note: note, category: .machines, risk: .guided, rule: .guided,
                                   modified: info.modified, managedBy: app))
        }
        func each(_ folder: String, _ ext: String, _ kind: String, app: String, _ note: String) {
            for n in Disk.list(home + "/" + folder) ?? [] where n.hasSuffix(ext) && !n.hasPrefix(".") {
                add(home + "/" + folder + "/" + n, String(n.dropLast(ext.count)) + " (\(kind))", note, app: app)
            }
        }
        let vm = "Delete it in the app. Everything inside is erased"
        each("Virtual Machines.localized", ".vmwarevm", "VMware", app: "com.vmware.fusion", vm)
        each("Library/Containers/com.utmapp.UTM/Data/Documents", ".utm", "UTM", app: "com.utmapp.UTM", vm)
        each("Parallels", ".pvm", "Parallels", app: "com.parallels.desktop.console", vm)
        for n in Disk.list(home + "/VirtualBox VMs") ?? [] where !n.hasPrefix(".") {
            add(home + "/VirtualBox VMs/" + n, n + " (VirtualBox)", vm, app: "org.virtualbox.app.VirtualBox")
        }
        each(".android/avd", ".avd", "Android emulator", app: "com.google.android.studio", "Delete it in Android Studio › Device Manager")
        add(home + "/Library/Containers/com.docker.docker/Data/vms", "Docker images and volumes",
            "Clean up in Docker Desktop. Volumes may hold databases", app: "com.docker.docker")
        add(home + "/.ollama/models", "Ollama models", "Remove with “ollama rm” and the model’s name", app: "com.electron.ollama")
        add(home + "/.lmstudio/models", "LM Studio models", "Remove in LM Studio", app: "ai.elementlabs.lmstudio")
        add(home + "/.cache/huggingface", "Hugging Face models", "Remove with “hf cache rm” or “huggingface-cli delete-cache”", app: nil)
        return items
    }
}
