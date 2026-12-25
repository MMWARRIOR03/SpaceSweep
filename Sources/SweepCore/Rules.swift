import Foundation

public enum Rules {
    /// Recognises build output by the project file next to it, not by folder name alone.
    /// A folder called "build" with no Flutter or Gradle project beside it may hold real work (app icons, for example).
    public static func projectArtifact(_ path: String) -> (label: String, note: String)? {
        let url = URL(fileURLWithPath: path)
        let parent = url.deletingLastPathComponent().path
        func beside(_ names: String...) -> Bool { names.contains { exists(parent + "/" + $0) } }
        func above(_ names: String...) -> Bool {
            let up = URL(fileURLWithPath: parent).deletingLastPathComponent().path
            return names.contains { exists(up + "/" + $0) }
        }
        switch url.lastPathComponent {
        case "node_modules" where beside("package.json"):
            return ("node_modules", "Restore with npm, yarn or pnpm install")
        case "build" where beside("pubspec.yaml"):
            return ("Flutter build", "Rebuilt the next time you build the app")
        case "build" where beside("build.gradle", "build.gradle.kts"):
            return ("Gradle build", "Rebuilt the next time you build")
        case ".dart_tool" where beside("pubspec.yaml"):
            return ("Dart tool files", "Restore with flutter pub get")
        case ".gradle" where beside("settings.gradle", "settings.gradle.kts", "gradlew"):
            return ("Gradle files", "Rebuilt the next time you build")
        case "Pods" where beside("Podfile"):
            return ("CocoaPods", "Restore with pod install")
        case "target" where beside("Cargo.toml"):
            return ("Rust build", "Rebuilt by cargo build")
        case "target" where beside("pom.xml"):
            return ("Maven build", "Rebuilt by mvn package")
        case ".next" where beside("package.json"):
            return ("Next.js build", "Rebuilt by npm run build")
        case ".build" where beside("Package.swift"):
            return ("Swift build", "Rebuilt by swift build")
        case "venv" where exists(path + "/pyvenv.cfg"), ".venv" where exists(path + "/pyvenv.cfg"):
            guard beside("requirements.txt", "pyproject.toml", "Pipfile", "setup.py", "environment.yml")
                    || above("requirements.txt", "pyproject.toml") else {
                return ("Python environment", "No requirements file found, so its packages may be hard to reinstall")
            }
            return ("Python environment", "Recreate it from your requirements file")
        default:
            return nil
        }
    }

    /// True when a Python environment has no list of packages to rebuild it from.
    static func isUnrepeatable(_ note: String) -> Bool { note.hasPrefix("No requirements") }

    /// Finished apps inside a build folder. They can be hard to recreate without the same signing keys.
    static func finishedApps(in folder: String, limit: Int = 4000) -> [String] {
        var found = Set<String>(), stack = [folder], visited = 0
        while let dir = stack.popLast(), visited < limit {
            visited += 1
            for name in Disk.list(dir) ?? [] {
                let lower = name.lowercased(), child = dir + "/" + name
                if [".ipa", ".aab", ".xcarchive", ".dmg", ".pkg"].contains(where: lower.hasSuffix)
                    || (lower.hasSuffix(".apk") && lower.contains("release")) {
                    found.insert(name); continue
                }
                if ["intermediates", "node_modules", "tmp"].contains(name) { continue }
                if Disk.info(child)?.kind == .directory { stack.append(child) }
            }
        }
        return found.sorted()
    }

    /// Extension folders an editor has itself marked as replaced and no longer lists as installed.
    static func obsoleteExtensions(in folder: String) -> [String] {
        guard let marks = json(folder + "/.obsolete") as? [String: Any],
              let installed = json(folder + "/extensions.json") as? [[String: Any]] else { return [] }
        let inUse = Set(installed.compactMap { $0["relativeLocation"] as? String })
        return marks.compactMap { key, value in
            guard (value as? Bool) == true, !inUse.contains(key), !key.contains("/"), !key.hasPrefix("."),
                  Disk.info(folder + "/" + key)?.kind == .directory else { return nil }
            return key
        }.sorted()
    }

    static let editorFolders = [".vscode", ".vscode-insiders", ".kiro", ".cursor", ".antigravity", ".antigravity-ide", ".windsurf"]
    static let installerTypes: Set<String> = ["dmg", "pkg", "mpkg", "xip", "iso"]

    static func exists(_ path: String) -> Bool { Disk.info(path) != nil }
    private static func json(_ path: String) -> Any? {
        FileManager.default.contents(atPath: path).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }

    /// Caches and logs that belong to macOS itself are left alone.
    static func isSystemOwned(_ name: String) -> Bool {
        let lower = name.lowercased()
        return name.hasPrefix(".") || lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple")
            || ["cloudkit", "familycircle", "geoservices", "siritts", "passkit", "metadata", "askpermissiond",
                "diagnosticreports", "coresimulator", "gamekit"].contains(lower)
    }

    /// Readable names and owning apps for cache folders not named after a bundle identifier.
    static let knownCaches: [String: (name: String, ids: [String])] = [
        "BraveSoftware": ("Brave", ["com.brave.Browser"]),
        "Google": ("Google Chrome and Android Studio", ["com.google.Chrome", "com.google.android.studio"]),
        "Firefox": ("Firefox", ["org.mozilla.firefox"]),
        "Mozilla": ("Mozilla", ["org.mozilla.firefox"]),
        "JetBrains": ("JetBrains IDEs", ["com.jetbrains.intellij", "com.jetbrains.intellij.ce", "com.jetbrains.pycharm",
                                         "com.jetbrains.pycharm.ce", "com.jetbrains.WebStorm"]),
        "com.spotify.client": ("Spotify", ["com.spotify.client"]),
        "com.epicgames.EpicGamesLauncher": ("Epic Games Launcher", ["com.epicgames.EpicGamesLauncher"]),
        "us.zoom.xos": ("Zoom", ["us.zoom.xos"]),
        "Microsoft Edge": ("Microsoft Edge", ["com.microsoft.edgemac"]),
        "pip": ("Python pip", []), "go-build": ("Go build cache", []), "Homebrew": ("Homebrew downloads", []),
        "CocoaPods": ("CocoaPods", []), "electron": ("Electron downloads", []), "node-gyp": ("node-gyp", []),
        "ms-playwright": ("Playwright browsers", []), "ms-playwright-go": ("Playwright browsers (Go)", []),
        "vscode-cpptools": ("VS Code C++ tools", ["com.microsoft.VSCode"]),
        "arduino": ("Arduino builds", []), "typescript": ("TypeScript", []), "Yarn": ("Yarn", []),
    ]
}
