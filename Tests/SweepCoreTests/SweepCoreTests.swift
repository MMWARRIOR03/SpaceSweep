import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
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

    // MARK: Disk map

    func tree(_ relative: String = "") -> FolderTree { FolderTree.scan(relative.isEmpty ? home : home + "/" + relative)! }

    func testTreeMatchesDirectMeasuringAtEveryLevel() throws {
        for i in 0..<30 { for j in 0..<6 { file("x/d\(i % 5)/e\(i)/f\(j)", mb: j == 0 ? 1.2 : 0.02) } }
        try fm.linkItem(atPath: home + "/x/d0/e0/f0", toPath: home + "/x/d1/link")
        try fm.createSymbolicLink(atPath: home + "/x/loop", withDestinationPath: home)
        let t = tree()
        XCTAssertEqual(t.root.bytes, Disk.measure(home).bytes)
        XCTAssertEqual(t.root.items, 1 + 5 + 30 + 180 + 2)
        XCTAssertEqual(t.node(at: home + "/x/d2/e7")?.bytes, Disk.measure(home + "/x/d2/e7").bytes)
        func verify(_ n: FolderNode) {
            guard n.isFolder else { return }
            let own = Disk.info(t.path(of: n))!.bytes
            XCTAssertEqual(n.bytes, own + n.smallBytes + n.children.reduce(0) { $0 + $1.bytes }, n.name)
            XCTAssertEqual(n.children.map(\.bytes), n.children.map(\.bytes).sorted(by: >))
            n.children.forEach(verify)
        }
        verify(t.root)
    }

    func testBrowsingReadsMemoryNotDisk() throws {
        file("a/b/c/big", mb: 3)
        let t = tree()
        try fm.removeItem(atPath: home + "/a")
        XCTAssertEqual(t.node(at: home + "/a/b/c")?.children.first?.name, "big")
    }

    func testSmallItemsAreAddedUpAndListedOnRequest() {
        file("a/big", mb: 3); file("a/one", mb: 0.1); file("a/folder/two", mb: 0.2)
        let t = tree("a")
        XCTAssertEqual(t.root.children.map(\.name), ["big"]); XCTAssertEqual(t.root.smallCount, 2)
        let small = t.smallItems(in: t.root)
        XCTAssertEqual(small.map(\.name), ["folder", "one"])
        XCTAssertEqual(small.reduce(0) { $0 + $1.bytes }, t.root.smallBytes)
    }

    func testRemovingUpdatesEveryLevel() throws {
        file("a/b/big", mb: 3); file("a/b/other", mb: 2); file("a/c", mb: 4)
        let t = tree()
        XCTAssertEqual(t.node(at: home + "/a")?.children.map(\.name), ["b", "c"])
        try fm.removeItem(atPath: home + "/a/b/big")
        t.remove(t.node(at: home + "/a/b/big")!)
        let fresh = tree()
        XCTAssertEqual(t.root.bytes, fresh.root.bytes); XCTAssertEqual(t.root.items, fresh.root.items)
        XCTAssertEqual(t.node(at: home + "/a")?.children.map(\.name), ["c", "b"])
    }

    func testTreeScanCancelsAndFailsCleanly() {
        file("a/b", mb: 1)
        let p = ScanProgress(); p.cancel()
        XCTAssertNil(FolderTree.scan(home, progress: p)); XCTAssertNil(FolderTree.scan(home + "/missing"))
    }

    func testTilesFillTheSpaceWithoutOverlap() {
        let area = CGRect(x: 10, y: 20, width: 640, height: 400)
        for values in [[1.0], [220, 49.6, 34.3, 14, 7.5, 4.5, 3.3, 0.007], [3, 9, 1, 0, 5], Array(repeating: 2, count: 40)] {
            let tiles = TileMap.layout(values, in: area)
            let total = values.reduce(0, +)
            for (v, r) in zip(values, tiles) {
                XCTAssertEqual(Double(r.width * r.height), v / total * 640 * 400, accuracy: 0.5)
                XCTAssertTrue(area.insetBy(dx: -0.01, dy: -0.01).contains(r) || v == 0)
            }
            for i in tiles.indices { for j in tiles.indices where j > i {
                let o = tiles[i].intersection(tiles[j]); XCTAssertTrue(o.isNull || o.width * o.height < 0.01)
            } }
        }
        XCTAssertEqual(TileMap.layout([0, 0], in: area), [.zero, .zero]); XCTAssertEqual(TileMap.layout([1], in: .zero), [.zero])
    }

    func testMapPlanHasNoSliversAndAccountsForEverything() {
        file("u/me/big", mb: 9); file("u/me/mid/x", mb: 4); file("u/me/low", mb: 1.1); file("u/me/tiny", mb: 0.01)
        let t = tree("u"), me = t.node(at: home + "/u/me")!
        let area = CGRect(x: 0, y: 0, width: 300, height: 200)
        let plan = TileMap.plan(me, in: area, smallest: 6000)
        XCTAssertEqual(plan.tiles.map(\.node.name), ["big", "mid"])
        XCTAssertEqual(plan.restCount, 2)
        XCTAssertEqual(plan.tiles.reduce(0) { $0 + $1.node.bytes } + plan.restBytes, me.bytes)
        XCTAssertNil(plan.rest)
        for r in plan.tiles.map(\.frame) { XCTAssertGreaterThan(min(r.width, r.height), 30) }
        XCTAssertNotNil(TileMap.plan(me, in: area, smallest: 4000).tiles.first { $0.node.name == "low" })
        // Nothing big enough: one tile for the lot.
        let lump = TileMap.plan(me, in: area, smallest: 1_000_000)
        XCTAssertTrue(lump.tiles.isEmpty); XCTAssertEqual(Double(lump.rest?.width ?? 0), 300, accuracy: 0.001)
        XCTAssertTrue(TileMap.plan(me, in: .zero).tiles.isEmpty)
    }

    func testShortcutsThroughNearlySingleFolders() {
        file("u/me/a/deep/x", mb: 6); file("u/me/b", mb: 3)
        let t = tree("u")
        XCTAssertEqual(t.root.firstBranch.name, "me")
        XCTAssertEqual(t.root.hotspot?.name, "deep")
        XCTAssertNil(t.node(at: home + "/u/me/a")?.hotspot)
        let deep = t.node(at: home + "/u/me/a/deep")!
        XCTAssertTrue(deep.isInside(t.root)); XCTAssertFalse(t.root.isInside(deep))
        XCTAssertEqual(deep.branch(under: t.node(at: home + "/u/me")!)?.name, "a"); XCTAssertNil(t.root.branch(under: deep))
    }

    func testHoverCardsStayOnScreenAndClearOfTheirTile() {
        let area = CGRect(x: 340, y: 0, width: 560, height: 480), size = CGSize(width: 280, height: 150)
        for x in stride(from: 340.0, through: 900, by: 70) { for y in stride(from: 0.0, through: 480, by: 60) {
            let p = CGPoint(x: x, y: y)
            let near = CGRect(origin: CardPlacement.near(p, size: size, in: area), size: size)
            XCTAssertTrue(area.contains(near), "\(p)"); XCTAssertFalse(near.contains(p), "\(p)")
        } }
        for t in [CGRect(x: 340, y: 0, width: 200, height: 480), CGRect(x: 840, y: 440, width: 60, height: 40), CGRect(x: 340, y: 0, width: 560, height: 300),
                  CGRect(x: 600, y: 200, width: 40, height: 40)] {
            let card = CGRect(origin: CardPlacement.beside(t, start: .zero, size: size, in: area), size: size)
            XCTAssertTrue(area.contains(card)); XCTAssertFalse(card.intersects(t), "\(t)")
        }
        for t in [area, nil] { XCTAssertTrue(area.contains(CGRect(origin: CardPlacement.beside(t, start: .zero, size: size, in: area), size: size))) }
    }

    func testFollowerIsSmoothAndFrameRateIndependent() {
        var slow = Follower(0), fast = Follower(0), last = 0.0
        for _ in 0..<15 { slow.chase(100, for: 1.0 / 60, stiffness: 24) }
        for _ in 0..<30 {
            fast.chase(100, for: 1.0 / 120, stiffness: 24)
            XCTAssertGreaterThanOrEqual(fast.value, last); XCTAssertLessThanOrEqual(fast.value, 100); last = fast.value
        }
        XCTAssertEqual(slow.value, fast.value, accuracy: 0.0001)
        XCTAssertGreaterThan(fast.value, 97) // Nearly there after a quarter of a second.
        // A new goal halfway through: no jump in position or speed.
        var f = Follower(0)
        for _ in 0..<6 { f.chase(100, for: 1.0 / 120, stiffness: 24) }
        let before = f
        f.chase(-50, for: 0.0001, stiffness: 24)
        XCTAssertEqual(f.value, before.value, accuracy: 0.2); XCTAssertEqual(f.speed, before.speed, accuracy: before.speed * 0.02)
        for _ in 0..<240 { f.chase(-50, for: 1.0 / 120, stiffness: 24) }
        XCTAssertEqual(f.value, -50, accuracy: 0.001)
    }

    func testBarKeepsSmallPartsVisible() {
        let w = BarLayout.widths([17.7, 5.9, 9.7, 0.7, 2.8, 9.2, 72.7], total: 700, minimum: 14)
        XCTAssertEqual(w.reduce(0, +), 700, accuracy: 0.001)
        XCTAssertTrue(w.allSatisfy { $0 >= 14 }); XCTAssertEqual(w[3], 14)
        XCTAssertEqual(w[0] / w[6], 17.7 / 72.7, accuracy: 0.001)
        XCTAssertEqual(BarLayout.widths([1, 100, 100], total: 30, minimum: 14), [10, 10, 10])
        XCTAssertEqual(BarLayout.widths([5], total: 90, minimum: 14), [90]); XCTAssertEqual(BarLayout.widths([], total: 90, minimum: 14), [])
    }

    func testOnlyOrdinaryFilesCanBePickedInTheMap() throws {
        let ok = ["Desktop/old.mov", "Documents/Projects/thing", "Library/Caches/com.x.y/data", "Developer/sdk"]
        let no = [".zshrc", ".config/x", "Desktop/app/.git", "Library/Containers/com.x/Data", "Library/Developer/Xcode", "Library/Arduino15",
                  "Library/Application Support/Code", "Library/Caches/com.apple.x/data", "Library/Caches", "Documents", "Virtual Machines.localized/W.vmwarevm",
                  "Documents/W.vmwarevm/disk", "Pictures/Photos Library.photoslibrary", "Pictures/Photos Library.photoslibrary/originals",
                  "Desktop/Tool.app/Contents"]
        for p in ok + no { file(p + "/f") }
        let safety = SafetyGuard(home: home)
        for p in ok { XCTAssertNoThrow(try safety.check(item(p, .chosen, risk: .review)), p) }
        for p in no { refused(item(p, .chosen, risk: .review)); XCTAssertTrue(fm.fileExists(atPath: home + "/" + p + "/f"), p) }
        refused(SweepItem(path: "/Applications/Foo.app", name: "", note: "", category: .large, risk: .review, rule: .chosen))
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

    func testClearingOneTypeLeavesTheOthersAlone() {
        file("Library/Caches/a/x", mb: 2); file("Library/Logs/b/x", mb: 2)
        file("Downloads/One.dmg", mb: 2); file("Downloads/Two.pkg", mb: 2); file("Virtual Machines.localized/W.vmwarevm/d", mb: 2)
        var items: [SweepCategory: [SweepItem]] = [:]
        for c in SweepCategory.allCases { items[c] = scan(c) }
        // Everything ticked except one installer.
        let ticked = Set(items.values.joined().map(\.id)).subtracting([home + "/Downloads/Two.pkg"])
        let picked = SweepSelection.targets(in: items, ticked: ticked, only: .installers)
        XCTAssertEqual(picked.map(\.name), ["One.dmg"])
        XCTAssertNil(Cleaner(home: home).remove(picked, mode: .permanent)[0].problem)
        XCTAssertFalse(fm.fileExists(atPath: home + "/Downloads/One.dmg"))
        for kept in ["Downloads/Two.pkg", "Library/Caches/a/x", "Library/Logs/b/x"] { XCTAssertTrue(fm.fileExists(atPath: home + "/" + kept), kept) }
        XCTAssertEqual(Set(SweepSelection.targets(in: items, ticked: ticked).map(\.name)), ["a", "b", "One.dmg"])
        XCTAssertTrue(SweepSelection.targets(in: items, ticked: ticked, only: .machines).isEmpty)
        XCTAssertTrue(SweepSelection.targets(in: items, ticked: [], only: .caches).isEmpty)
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
