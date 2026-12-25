import XCTest
@testable import CacheCleanerCore

/// 应用卸载扫描器测试：App 发现 / 关联数据匹配 / 系统红线 / 残留判定
final class AppUninstallScannerTests: XCTestCase {

    private var tempRoot: URL!
    private var fakeHome: URL { tempRoot.appendingPathComponent("home") }
    private var fakeApps: URL { tempRoot.appendingPathComponent("Apps") }

    override func setUpWithError() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-uninstall-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoot = dir
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fakeApps, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    /// 造假 .app：Contents/Info.plist（bundle id + name）+ 2KB 可执行占位文件
    @discardableResult
    private func makeApp(_ dir: URL, name: String, bundleID: String?) throws -> URL {
        let appURL = dir.appendingPathComponent("\(name).app")
        try FileManager.default.createDirectory(
            at: appURL.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        var entries = ""
        if let bundleID {
            entries += "<key>CFBundleIdentifier</key><string>\(bundleID)</string>"
        }
        entries += "<key>CFBundleName</key><string>\(name)</string>"
        let info = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>\(entries)</dict></plist>
        """
        try info.write(to: appURL.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
        try Data(repeating: 0x41, count: 2048).write(to: appURL.appendingPathComponent("Contents/MacOS/\(name)"))
        return appURL
    }

    private func mkdir(_ relative: String) throws {
        try FileManager.default.createDirectory(
            at: fakeHome.appendingPathComponent(relative), withIntermediateDirectories: true)
    }

    // MARK: - 主流程

    func testScanFindsAppAndRelatedItems() async throws {
        try makeApp(fakeApps, name: "Foo", bundleID: "com.foo.bar")
        try mkdir("Library/Application Support/com.foo.bar")
        try mkdir("Library/Caches/com.foo.bar")
        // 缓存目录放内容：空目录体积为 0，无法验证统计
        try Data(repeating: 0x2, count: 128).write(to: fakeHome.appendingPathComponent("Library/Caches/com.foo.bar/blob.bin"))
        try mkdir("Library/Preferences")
        try Data([0x1]).write(to: fakeHome.appendingPathComponent("Library/Preferences/com.foo.bar.plist"))
        try mkdir("Library/Containers/com.foo.bar/Data")
        try mkdir("Library/Application Support/Foo")                   // 名称精确 → 谨慎
        try mkdir("Library/Group Containers/group.ABC.com.foo.bar")    // 包含 bundle id → 谨慎
        try mkdir("Library/Group Containers/group.other.app")          // 不包含 → 不命中

        let result = await AppUninstallScanner.scanAll(appDirectories: [fakeApps], home: fakeHome)
        XCTAssertEqual(result.apps.count, 1)
        let app = try XCTUnwrap(result.apps.first)
        XCTAssertEqual(app.name, "Foo")
        XCTAssertEqual(app.bundleID, "com.foo.bar")
        XCTAssertGreaterThan(app.bundleSize, 0)

        let names = app.relatedItems.map { $0.url.lastPathComponent }
        XCTAssertTrue(names.contains("com.foo.bar"))
        XCTAssertTrue(names.contains("Foo"))
        XCTAssertTrue(names.contains("group.ABC.com.foo.bar"))
        XCTAssertFalse(names.contains("group.other.app"), "目录名不含 bundle id 不得命中")

        // 谨慎标记：沙盒容器 / 名称匹配 / 组容器谨慎；bundle id 精确匹配安全
        XCTAssertEqual(app.relatedItems.first { $0.kind == .containers }?.isCautious, true)
        XCTAssertEqual(app.relatedItems.first { $0.kind == .groupContainers }?.isCautious, true)
        let caches = app.relatedItems.first { $0.kind == .caches && $0.url.lastPathComponent == "com.foo.bar" }
        XCTAssertEqual(caches?.isCautious, false)
        let supportByName = app.relatedItems.first { $0.url.lastPathComponent == "Foo" }
        XCTAssertEqual(supportByName?.isCautious, true)
        let supportByID = app.relatedItems.first { $0.kind == .applicationSupport && $0.url.lastPathComponent == "com.foo.bar" }
        XCTAssertEqual(supportByID?.isCautious, false)

        // 关联项体积已统计
        let cachesItem = try XCTUnwrap(app.relatedItems.first { $0.kind == .caches })
        XCTAssertGreaterThan(cachesItem.size, 0)

        // 偏好设置是文件条目也有体积
        let prefs = try XCTUnwrap(app.relatedItems.first { $0.kind == .preferences })
        XCTAssertGreaterThan(prefs.size, 0)

        // 已安装 App 的目录不得出现在残留里
        XCTAssertTrue(result.orphans.isEmpty)
    }

    // MARK: - 系统红线

    /// com.apple.* 应用绝不提供卸载，其目录绝不上报残留
    func testAppleAppsNeverOfferedAndNeverReportedAsLeftovers() async throws {
        try makeApp(fakeApps, name: "SystemThing", bundleID: "com.apple.thing")
        try mkdir("Library/Application Support/com.apple.thing")
        try mkdir("Library/Containers/com.apple.thing")

        let result = await AppUninstallScanner.scanAll(appDirectories: [fakeApps], home: fakeHome)
        XCTAssertTrue(result.apps.isEmpty, "com.apple.* 应用绝不提供卸载")
        XCTAssertTrue(result.orphans.isEmpty, "com.apple.* 目录绝不上报残留")
    }

    // MARK: - 残留判定

    func testVendorDirWithoutDotNeverReportedAsLeftover() async throws {
        try mkdir("Library/Application Support/Google")        // vendor 共享目录（无点号）→ 不上报
        try mkdir("Library/Application Support/com.old.app")   // bundle id 样式 → 残留（谨慎）
        try mkdir("Library/Caches/com.old.app")                // 残留（安全类）
        try mkdir("Library/Preferences")
        try Data([0x1]).write(to: fakeHome.appendingPathComponent("Library/Preferences/com.old.app.plist"))

        let result = await AppUninstallScanner.scanAll(appDirectories: [fakeApps], home: fakeHome)
        XCTAssertTrue(result.apps.isEmpty)
        XCTAssertFalse(result.orphans.contains { $0.url.lastPathComponent == "Google" },
                       "无点号 vendor 目录绝不上报，避免误删共享数据")
        XCTAssertEqual(result.orphans.count, 3, "Application Support / Caches / Preferences 各一条")
        XCTAssertEqual(result.orphans.filter { $0.isCautious }.count, 1, "仅 Application Support 标谨慎")
        for kind in [RelatedKind.applicationSupport, .caches, .preferences] {
            XCTAssertTrue(result.orphans.contains { $0.kind == kind }, "缺少 \(kind.rawValue) 残留条目")
        }
    }

    /// 已安装 App 的名称目录（如 Logs/Notes）不算残留，而应命中为该 App 的关联数据
    func testInstalledNameProtectsDirsFromLeftoverScan() async throws {
        try makeApp(fakeApps, name: "Notes", bundleID: "net.demo.notes")
        try mkdir("Library/Logs/Notes")
        let result = await AppUninstallScanner.scanAll(appDirectories: [fakeApps], home: fakeHome)
        XCTAssertEqual(result.apps.count, 1)
        XCTAssertTrue(result.orphans.isEmpty)
        XCTAssertTrue(result.apps[0].relatedItems.contains { $0.kind == .logs && $0.isCautious })
    }

    /// isOrphanCandidate 直测：红线与豁免
    func testOrphanCandidateRules() {
        let bids: Set<String> = ["com.foo.bar"]
        let names: Set<String> = ["foo"]
        XCTAssertFalse(AppUninstallScanner.isOrphanCandidate("Google", bundleIDs: bids, names: names), "无点号不上报")
        XCTAssertFalse(AppUninstallScanner.isOrphanCandidate("com.apple.helpd", bundleIDs: bids, names: names), "com.apple.* 红线")
        XCTAssertFalse(AppUninstallScanner.isOrphanCandidate("com.foo.bar", bundleIDs: bids, names: names), "已安装 bundle id")
        XCTAssertTrue(AppUninstallScanner.isOrphanCandidate("com.old.app", bundleIDs: bids, names: names))
    }

    // MARK: - 发现

    func testNestedAppDiscoveryTwoLevels() async throws {
        let vendor = fakeApps.appendingPathComponent("Adobe")
        try FileManager.default.createDirectory(at: vendor, withIntermediateDirectories: true)
        try makeApp(vendor, name: "Photoshop", bundleID: "com.adobe.photoshop")
        let result = await AppUninstallScanner.scanAll(appDirectories: [fakeApps], home: fakeHome)
        XCTAssertEqual(result.apps.count, 1)
        XCTAssertEqual(result.apps.first?.bundleID, "com.adobe.photoshop")
    }

    /// 无 Info.plist / 非 bundle 目录跳过；~/Applications 同名去重
    func testBrokenBundleSkipped() async throws {
        let broken = fakeApps.appendingPathComponent("Broken.app")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try makeApp(fakeApps, name: "Dup", bundleID: "net.demo.dup")
        let homeApps = fakeHome.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: homeApps, withIntermediateDirectories: true)
        try makeApp(homeApps, name: "Dup", bundleID: "net.demo.dup")

        let result = await AppUninstallScanner.scanAll(appDirectories: [fakeApps, homeApps], home: fakeHome)
        XCTAssertEqual(result.apps.count, 1, "无 bundle id 的 Broken.app 跳过；同 bundle id 按 bundle id 去重")
        XCTAssertEqual(result.apps.first?.bundleID, "net.demo.dup")
    }
}
