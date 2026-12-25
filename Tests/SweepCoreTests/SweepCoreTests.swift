import XCTest
@testable import SweepCore

final class SweepCoreTests: XCTestCase {
    var home = ""
    let fm = FileManager.default

    override func setUpWithError() throws {
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().path
        // resolvingSymlinksInPath can leave /var on a Mac; realpath gives the true location.
        home = (realpath(base, nil).map { p in defer { free(p) }; return String(cString: p) } ?? base) + "/sweep-" + UUID().uuidString
        try fm.createDirectory(atPath: home, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(atPath: home) }

    @discardableResult
    func file(_ relative: String, mb: Double = 0, text: String = "x") -> String {
        let path = home + "/" + relative
        try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let data = mb > 0 ? Data((0..<Int(mb * 1_000_000)).map { UInt8(truncatingIfNeeded: $0) }) : Data(text.utf8)
        XCTAssertTrue(fm.createFile(atPath: path, contents: data))
        return path
    }
    func scan(_ c: SweepCategory) -> [SweepItem] { DiskScanner(home: home, largeFileThreshold: 3_000_000).scan(c) }
    func item(_ relative: String, _ rule: Rule, risk: Risk = .safe) -> SweepItem {
        SweepItem(path: home + "/" + relative, name: "x", note: "", category: .caches, risk: risk, rule: rule)
    }
    func refused(_ i: SweepItem, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try SafetyGuard(home: home).check(i), i.path, file: file, line: line)
        _ = Cleaner(home: home).remove([i], mode: .permanent)
    }

    // MARK: Finding

    func testCachesSkipSystemOnesAndUseFriendlyNames() {
        file("Library/Caches/BraveSoftware/a", mb: 2); file("Library/Caches/com.apple.Safari/a", mb: 2)
        file("Library/Caches/com.example.Thing/a", mb: 3); file("Library/Caches/tiny/a")
        let found = scan(.caches)
        XCTAssertEqual(found.map(\.name), ["com.example.Thing", "Brave"])
        XCTAssertEqual(found[0].bundleIDs, ["com.example.Thing"])
        XCTAssertTrue(found.allSatisfy { $0.risk == .safe })
    }

    func testProjectBuildsNeedTheirProjectFile() {
        file("Desktop/app/pubspec.yaml"); file("Desktop/app/build/x", mb: 2); file("Desktop/app/lib/main.dart", mb: 2)
        file("Desktop/web/package.json"); file("Desktop/web/node_modules/a/node_modules/b", mb: 2)
        file("Desktop/web/build/icon.icns", mb: 2)          // icons, not build output
        file("Desktop/random/target/thesis.doc", mb: 2)      // just a folder called target
        XCTAssertEqual(Set(scan(.projects).map(\.path)), [home + "/Desktop/app/build", home + "/Desktop/web/node_modules"])
    }

    func testFinishedAppsAreNotPreselected() {
        file("Documents/shop/pubspec.yaml")
        file("Documents/shop/build/app/outputs/flutter-apk/app-release.apk", mb: 2)
        file("Documents/shop/build/app/intermediates/other.ipa", mb: 1)
        let found = scan(.projects)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].risk, .review)
        XCTAssertTrue(found[0].note.contains("app-release.apk"))
        XCTAssertFalse(found[0].note.contains("other.ipa"))
    }

    func testPythonEnvironmentWithoutRequirementsNeedsReview() {
        file("Desktop/a/venv/pyvenv.cfg", mb: 2); file("Desktop/b/.venv/pyvenv.cfg", mb: 2); file("Desktop/b/requirements.txt")
        let risks = Dictionary(uniqueKeysWithValues: scan(.projects).map { ($0.path, $0.risk) })
        XCTAssertEqual(risks[home + "/Desktop/a/venv"], .review)
        XCTAssertEqual(risks[home + "/Desktop/b/.venv"], .safe)
    }

    func testFlutterSDKIsLeftAlone() {
        file("Developer/flutter/bin/flutter"); file("Developer/flutter/packages/t/pubspec.yaml")
        file("Developer/flutter/packages/t/.dart_tool/x", mb: 2)
        XCTAssertTrue(scan(.projects).isEmpty)
    }

    func testOnlyReplacedEditorExtensionsAreListed() {
        for v in ["1", "2", "3"] { file(".kiro/extensions/ai-\(v)/x", mb: 2) }
        file(".kiro/extensions/.obsolete", text: #"{"ai-1":true,"ai-3":true,"ai-2":false,"../../Documents":true}"#)
        file(".kiro/extensions/extensions.json", text: #"[{"relativeLocation":"ai-3"}]"#)
        XCTAssertEqual(scan(.packages).map(\.name), ["ai-1"])
    }

    func testInstallersAndLargeFilesAreNeverPreselected() {
        file("Downloads/Old.dmg", mb: 4); file("Downloads/movie.mov", mb: 4); file("Downloads/small.txt", mb: 1)
        file("Pictures/Photos Library.photoslibrary/big", mb: 4)
        XCTAssertEqual(scan(.installers).map(\.name), ["Old.dmg"])
        XCTAssertEqual(scan(.large).map(\.name), ["movie.mov"])
        XCTAssertTrue((scan(.installers) + scan(.large)).allSatisfy { $0.risk == .review })
    }

    func testVirtualMachinesAreGuidedOnly() {
        file("Virtual Machines.localized/Win.vmwarevm/disk", mb: 2)
        file("Library/Containers/com.utmapp.UTM/Data/Documents/Kali.utm/disk", mb: 2)
        let found = scan(.machines)
        XCTAssertEqual(found.count, 2)
        found.forEach { refused($0) }
        XCTAssertTrue(fm.fileExists(atPath: home + "/Virtual Machines.localized/Win.vmwarevm/disk"))
    }

    // MARK: Measuring

    func testSizesCountRealSpaceOnce() throws {
        let a = file("m/a", mb: 2)
        try fm.linkItem(atPath: a, toPath: home + "/m/hardlink")
        try fm.createSymbolicLink(atPath: home + "/m/loop", withDestinationPath: home + "/m")
        let sparse = home + "/m/sparse"
        _ = fm.createFile(atPath: sparse, contents: nil)
        let h = FileHandle(forWritingAtPath: sparse)!; try h.truncate(atOffset: 500_000_000); try h.close()
        let bytes = Disk.measure(home + "/m").bytes
        XCTAssertGreaterThanOrEqual(bytes, 2_000_000); XCTAssertLessThan(bytes, 2_200_000)
    }

    func testCancelStopsEarly() {
        for i in 0..<20 { file("Library/Caches/c\(i)/x", mb: 1.5) }
        let p = ScanProgress(); p.cancel()
        XCTAssertTrue(DiskScanner(home: home).scan(.caches, progress: p).isEmpty)
    }

    func testExplorerSortsBySize() {
        file("x/small", mb: 1); file("x/big/y", mb: 3)
        XCTAssertEqual(Explorer.contents(of: home + "/x")?.map(\.name), ["big", "small"])
        XCTAssertNil(Explorer.contents(of: home + "/missing"))
    }

    func testByteFormatting() {
        XCTAssertEqual(formatBytes(0), "0 bytes"); XCTAssertEqual(formatBytes(1_500_000), "2 MB")
        XCTAssertEqual(formatBytes(17_500_000_000), "17.5 GB"); XCTAssertEqual(formatBytes(999_900_000), "1.0 GB")
        XCTAssertEqual(formatBytes(461_000_000_000), "461 GB")
    }

    func testAvailableSpaceMatchesSystemSettings() {
        let s = VolumeSpace(total: 494, empty: 64, available: 69)
        XCTAssertEqual(s.free, 69); XCTAssertEqual(s.purgeable, 5); XCTAssertEqual(s.used, 425)
        // macOS sometimes reports nothing useful here.
        XCTAssertEqual(VolumeSpace(total: 494, empty: 64, available: 0).free, 64)
        XCTAssertEqual(VolumeSpace(total: 494, empty: 64).purgeable, 0)
    }

    // MARK: Refusing

    func testProtectedPlacesAreRefused() {
        file(".ssh/id"); file("Documents/work.txt"); file("Library/Application Support/A/x"); file("Library/Keychains/k")
        for p in ["Documents", "Library", "Library/Caches", "Desktop", ".ssh", ".SSH", ".ssh/id", "Library/Keychains/k",
                  "Library/Application Support/A", "library/application support/A"] {
            refused(item(p, .exact(p))); refused(item(p, .largeFile))
        }
        refused(SweepItem(path: home, name: "", note: "", category: .large, risk: .safe, rule: .exact("")))
        refused(SweepItem(path: "/etc/hosts", name: "", note: "", category: .large, risk: .safe, rule: .largeFile))
        refused(SweepItem(path: home + "-other/x", name: "", note: "", category: .large, risk: .safe, rule: .largeFile))
        XCTAssertTrue(fm.fileExists(atPath: home + "/.ssh/id")); XCTAssertTrue(fm.fileExists(atPath: home + "/Documents/work.txt"))
    }

    func testPathTricksAreRefused() {
        file("Documents/work.txt"); file("Library/Caches/a/x")
        for p in ["Library/Caches/../../Documents", "Library/Caches/./a", "Library/Caches//a", "Library/Caches/a/"] {
            refused(item(p, .childOf("Library/Caches")))
        }
        refused(item("Documents/work.txt", .childOf("Documents")))
        refused(item("Library/Caches/a/x", .childOf("Library/Caches")))
        XCTAssertTrue(fm.fileExists(atPath: home + "/Documents/work.txt"))
    }

    func testLinksAreRefused() throws {
        file("Documents/work/x"); file("Library/Caches/ok/x")
        try fm.createSymbolicLink(atPath: home + "/Library/Caches/link", withDestinationPath: home + "/Documents/work")
        refused(item("Library/Caches/link", .childOf("Library/Caches")))
        // Whole Caches folder swapped for a link after the scan.
        try fm.moveItem(atPath: home + "/Library/Caches", toPath: home + "/Library/Real")
        try fm.createSymbolicLink(atPath: home + "/Library/Caches", withDestinationPath: home + "/Documents")
        refused(item("Library/Caches/work", .childOf("Library/Caches")))
        XCTAssertTrue(fm.fileExists(atPath: home + "/Documents/work/x"))
    }

    func testChangesSinceTheScanAreCaught() throws {
        file("Desktop/app/pubspec.yaml"); file("Desktop/app/build/x", mb: 2)
        let found = scan(.projects)[0]
        file("Desktop/app/build/ios/ipa/app.ipa")
        refused(found)
        try fm.removeItem(atPath: home + "/Desktop/app/build/ios"); try fm.removeItem(atPath: home + "/Desktop/app/pubspec.yaml")
        refused(found)
        XCTAssertTrue(fm.fileExists(atPath: home + "/Desktop/app/build/x"))
    }

    // MARK: Removing

    func testRemovesOnlyWhatWasAsked() {
        file("Library/Caches/a/x", mb: 2); file("Library/Caches/b/x", mb: 2)
        let a = scan(.caches).filter { $0.name == "a" }
        let r = Cleaner(home: home).remove(a, mode: .permanent)
        XCTAssertNil(r[0].problem)
        XCTAssertFalse(fm.fileExists(atPath: home + "/Library/Caches/a")); XCTAssertTrue(fm.fileExists(atPath: home + "/Library/Caches/b"))
        XCTAssertEqual(Cleaner(home: home).remove(a, mode: .permanent)[0].problem, "Already gone")
    }

    func testTrashModeNeverDeletes() {
        file("Library/Caches/a/x", mb: 2)
        let r = Cleaner(home: home, trash: { _ in throw SafetyError(reason: "no trash") }).remove(scan(.caches), mode: .trash)
        XCTAssertEqual(r[0].problem, "no trash")
        XCTAssertTrue(fm.fileExists(atPath: home + "/Library/Caches/a/x"))
    }

    func testEveryPreselectedItemPassesTheSafetyCheck() throws {
        file("Library/Caches/a/x", mb: 2); file("Library/Logs/b/x", mb: 2); file(".gradle/caches/x", mb: 2)
        file("Library/Arduino15/staging/x", mb: 2); file("Library/Developer/Xcode/DerivedData/x", mb: 2)
        file("Desktop/r/Cargo.toml"); file("Desktop/r/target/x", mb: 2); file("Downloads/o.pkg", mb: 2)
        var n = 0
        for c in SweepCategory.allCases { for i in scan(c) where i.risk != .guided { n += 1; try SafetyGuard(home: home).check(i) } }
        XCTAssertEqual(n, 7)
    }
}
