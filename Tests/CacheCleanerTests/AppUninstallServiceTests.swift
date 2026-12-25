import XCTest
@testable import CacheCleanerCore

/// 应用卸载执行器与视图模型测试：废纸篓执行 / 白名单跳过 / 谨慎项保护 / 列表更新
final class AppUninstallServiceTests: XCTestCase {

    private var tempRoot: URL!

    override func setUpWithError() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-uninstall-svc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoot = dir
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    // MARK: - Service

    func testTrashMovesItemsAndCountsBytes() throws {
        let dir = tempRoot.appendingPathComponent("app-dir")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 100).write(to: dir.appendingPathComponent("a.bin"))
        let file = tempRoot.appendingPathComponent("pref.plist")
        try Data(repeating: 2, count: 50).write(to: file)

        let result = AppUninstallService.trash(items: [(dir, 100), (file, 50)], whitelist: [])
        XCTAssertEqual(result.trashedCount, 2)
        XCTAssertEqual(result.trashedBytes, 150, "按传入 size 累计（部分失败也不虚报）")
        XCTAssertEqual(result.skippedCount, 0)
        XCTAssertTrue(result.failedPaths.isEmpty)
        XCTAssertEqual(result.trashedURLs.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempRoot.path), "父目录保留")
    }

    /// 白名单命中的条目跳过并保留
    func testWhitelistSkips() throws {
        let keep = tempRoot.appendingPathComponent("keep-dir")
        try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
        try Data([0x1]).write(to: keep.appendingPathComponent("x.bin"))
        let gone = tempRoot.appendingPathComponent("gone-dir")
        try FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)

        let result = AppUninstallService.trash(items: [(keep, 10), (gone, 20)], whitelist: [keep.path])
        XCTAssertEqual(result.trashedCount, 1)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path), "白名单目录必须保留")
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
    }

    func testMissingItemReportedFailed() {
        let missing = tempRoot.appendingPathComponent("nope.bin")
        let result = AppUninstallService.trash(items: [(missing, 10)], whitelist: [])
        XCTAssertEqual(result.trashedCount, 0)
        XCTAssertEqual(result.failedPaths, [missing.path])
        XCTAssertEqual(result.trashedBytes, 0)
    }
}

/// 视图模型：谨慎项默认不勾选、卸载列表更新、残留清理
@MainActor
final class AppUninstallModelTests: XCTestCase {

    private var tempRoot: URL!

    override func setUpWithError() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-uninstall-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoot = dir
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            await Task.yield()
        }
    }

    /// 卸载：App 本体 + 勾选的安全项进废纸篓；谨慎项未勾选绝不能被删；App 从列表移除
    func testUninstallRemovesAppAndRespectsCautiousSelection() async throws {
        let appURL = tempRoot.appendingPathComponent("Foo.app")
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 64).write(to: appURL.appendingPathComponent("bin"))
        let safe = AppRelatedItem(url: tempRoot.appendingPathComponent("safe-cache"), kind: .caches, size: 10, isCautious: false)
        try FileManager.default.createDirectory(at: safe.url, withIntermediateDirectories: true)
        let cautious = AppRelatedItem(url: tempRoot.appendingPathComponent("container"), kind: .containers, size: 20, isCautious: true)
        try FileManager.default.createDirectory(at: cautious.url, withIntermediateDirectories: true)
        let app = InstalledAppInfo(name: "Foo", bundleID: "com.foo.bar", appURL: appURL,
                                   bundleSize: 64, relatedItems: [safe, cautious])

        let model = AppUninstallModel()
        model.apps = [app]
        model.selectedRelatedIDs = [safe.id]   // 谨慎项默认不勾选（此处显式只勾安全项）

        model.uninstall(app: app)
        await waitUntil { !model.isWorking && model.report != nil }

        XCTAssertEqual(model.report?.trashedCount, 2, "App 本体 + 勾选的 1 个安全项")
        XCTAssertEqual(model.report?.trashedBytes, 74)
        XCTAssertTrue(model.apps.isEmpty, "App 本体成功清理后从列表移除")
        XCTAssertFalse(FileManager.default.fileExists(atPath: appURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: safe.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cautious.url.path),
                      "谨慎项未勾选绝不能被卸载")
    }

    /// 残留清理：只清理勾选项；谨慎项未勾选保留
    func testCleanSelectedOrphans() async throws {
        let safe = AppRelatedItem(url: tempRoot.appendingPathComponent("orphan-cache"), kind: .caches, size: 5, isCautious: false)
        try FileManager.default.createDirectory(at: safe.url, withIntermediateDirectories: true)
        let cautious = AppRelatedItem(url: tempRoot.appendingPathComponent("orphan-support"), kind: .applicationSupport, size: 7, isCautious: true)
        try FileManager.default.createDirectory(at: cautious.url, withIntermediateDirectories: true)

        let model = AppUninstallModel()
        model.orphans = [safe, cautious]
        model.selectedOrphanIDs = [safe.id]

        model.cleanSelectedOrphans()
        await waitUntil { !model.isWorking && model.report != nil }

        XCTAssertEqual(model.report?.trashedCount, 1)
        XCTAssertEqual(model.report?.trashedBytes, 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: safe.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cautious.url.path),
                      "谨慎残留未勾选必须保留")
        XCTAssertEqual(model.orphans.count, 1)
    }
}
