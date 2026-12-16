import XCTest
@testable import CacheCleanerCore

final class CacheCleanerServiceTests: XCTestCase {

    private let wl: Set<String> = ["/Users/x/Library/Caches/WeChat"]

    // MARK: - clean：真实删除流程

    private func makeCacheDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-clean-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func fakeItem(url: URL) -> CacheItem {
        CacheItem(url: url, name: "test", category: .application, bundleID: "com.test.app", size: 0)
    }

    func testCleanDeletesContentsKeepsDir() throws {
        let dir = makeCacheDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(repeating: 0, count: 100).write(to: dir.appendingPathComponent("a.bin"))
        try Data(repeating: 0, count: 200).write(to: dir.appendingPathComponent("b.bin"))

        let result = CacheCleanerService.clean(
            items: [fakeItem(url: dir)],
            toTrash: false,
            skipRunning: false,
            whitelist: [],
            forceTrashForSystem: false,
            isCancelled: { false }
        )

        XCTAssertEqual(result.failedPaths, [])
        XCTAssertEqual(result.skippedPaths, [])
        XCTAssertEqual(result.freedBytes, 300, "应释放 300 字节")
        // 内容已删，但目录本身保留（App 可重建）
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 0)
    }

    func testCleanSkipsWhitelistedPath() throws {
        let dir = makeCacheDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(repeating: 0, count: 50).write(to: dir.appendingPathComponent("c.bin"))

        let result = CacheCleanerService.clean(
            items: [fakeItem(url: dir)],
            toTrash: false,
            skipRunning: false,
            whitelist: [dir.path],
            forceTrashForSystem: false,
            isCancelled: { false }
        )

        XCTAssertEqual(result.skippedPaths, [dir.path], "命中白名单应被跳过")
        XCTAssertEqual(result.freedBytes, 0)
        // 内容必须原样保留
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("c.bin").path))
    }

    func testCleanReportsNonexistentAsFailed() {
        let missing = URL(fileURLWithPath: "/tmp/cc-does-not-exist-\(UUID().uuidString)")
        let result = CacheCleanerService.clean(
            items: [fakeItem(url: missing)],
            toTrash: false,
            skipRunning: false,
            whitelist: [],
            forceTrashForSystem: false,
            isCancelled: { false }
        )
        XCTAssertEqual(result.failedPaths, [missing.path], "不存在的目录应计入失败")
    }

    // 空目录没有可删内容，应视为"已清空"而非失败，避免留在重试列表并误报失败
    func testCleanEmptyDirNotReportedAsFailed() throws {
        let dir = makeCacheDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let result = CacheCleanerService.clean(
            items: [fakeItem(url: dir)],
            toTrash: false,
            skipRunning: false,
            whitelist: [],
            forceTrashForSystem: false,
            isCancelled: { false }
        )
        XCTAssertEqual(result.failedPaths, [], "空目录不应计入失败")
        XCTAssertEqual(result.freedBytes, 0)
        // 目录本身保留
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
    }

    // MARK: - 白名单目录边界匹配

    func testWhitelistMatchesExactPath() {
        XCTAssertTrue(CacheCleanerService.isWhitelisted(
            URL(fileURLWithPath: "/Users/x/Library/Caches/WeChat"),
            whitelist: wl
        ))
    }

    func testWhitelistMatchesSubPath() {
        XCTAssertTrue(CacheCleanerService.isWhitelisted(
            URL(fileURLWithPath: "/Users/x/Library/Caches/WeChat/ab/c"),
            whitelist: wl
        ))
    }

    // 关键修复点：前缀误匹配
    func testWhitelistDoesNotMatchPrefixCollision() {
        XCTAssertFalse(CacheCleanerService.isWhitelisted(
            URL(fileURLWithPath: "/Users/x/Library/Caches/WeChatData"),
            whitelist: wl
        ))
        XCTAssertFalse(CacheCleanerService.isWhitelisted(
            URL(fileURLWithPath: "/Users/x/Library/Caches/WeChatHelper"),
            whitelist: wl
        ))
    }

    func testWhitelistDoesNotMatchUnrelated() {
        XCTAssertFalse(CacheCleanerService.isWhitelisted(
            URL(fileURLWithPath: "/Users/x/Library/Caches/OtherApp"),
            whitelist: wl
        ))
    }

    // MARK: - 空白名单

    func testEmptyWhitelistNeverMatches() {
        let url = URL(fileURLWithPath: "/Users/x/Library/Caches/Anything")
        XCTAssertFalse(CacheCleanerService.isWhitelisted(url, whitelist: []))
    }

    // MARK: - 多条白名单

    func testMultipleWhitelistEntries() {
        let multi: Set<String> = [
            "/Users/x/Library/Caches/WeChat",
            "/Users/x/Library/Developer/Xcode/DerivedData/ProjectA"
        ]
        XCTAssertTrue(CacheCleanerService.isWhitelisted(
            URL(fileURLWithPath: "/Users/x/Library/Developer/Xcode/DerivedData/ProjectA/foo.o"),
            whitelist: multi
        ))
        XCTAssertFalse(CacheCleanerService.isWhitelisted(
            URL(fileURLWithPath: "/Users/x/Library/Developer/Xcode/DerivedData/ProjectB/foo.o"),
            whitelist: multi
        ))
    }

    // 回归：部分删除曾按整个目录删除前大小计入释放量（虚报未删掉的剩余内容）
    func testPartialRemovalCountsOnlyDeletedBytes() throws {
        try XCTSkipIf(getuid() == 0, "root 身份下只读目录仍可删除，用例不适用")
        let dir = makeCacheDir()
        defer {
            let sub = dir.appendingPathComponent("sub")
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sub.path)
            // 清理被移入废纸篓的 good.bin 不属于本用例；直接清目录即可
            try? FileManager.default.removeItem(at: dir)
        }
        try Data(repeating: 1, count: 100).write(to: dir.appendingPathComponent("good.bin"))
        let sub = dir.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data(repeating: 2, count: 200).write(to: sub.appendingPathComponent("locked.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: sub.path)

        let result = CacheCleanerService.clean(
            items: [fakeItem(url: dir)],
            toTrash: false,
            skipRunning: false,
            whitelist: [],
            forceTrashForSystem: false,
            isCancelled: { false }
        )

        XCTAssertEqual(result.partialPaths, [dir.path], "只删掉一半应记为部分删除")
        XCTAssertEqual(result.freedBytes, 100, "只应累计实际删掉的 good.bin（100 字节）")
        XCTAssertEqual(result.trashedBytes, 0)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertEqual(result.failures.first?.reason, .permission)
    }

    // 回归：用户中途停止时，尚未处理的项不能从列表/勾选中丢失（旧实现会当成功项移除）
    func testCancelledItemsAreReportedNotFailed() {
        let dir = makeCacheDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let items = [fakeItem(url: dir)]
        let result = CacheCleanerService.clean(
            items: items,
            toTrash: false,
            skipRunning: false,
            whitelist: [],
            forceTrashForSystem: false,
            isCancelled: { true }
        )
        XCTAssertEqual(result.cancelledPaths, [dir.path])
        XCTAssertEqual(result.failedPaths, [])
        XCTAssertEqual(result.freedBytes, 0)
    }
}
