import XCTest
@testable import CacheCleanerCore

/// 空间洞察模型回归测试（此前 0 个测试，模式切换/统计口径/竞态全靠手测）
@MainActor
final class SpaceInsightModelTests: XCTestCase {

    private var tempRoot: URL!

    override func setUp() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-space-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoot = dir.resolvingSymlinksInPath()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    private func makeFile(_ relative: String, bytes: Int) throws {
        let url = tempRoot.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            await Task.yield()
        }
    }

    /// 回归：Picker 直接写 model.mode 后 switchMode 的 `guard mode != newMode` 永远提前返回，
    /// 切到「重复文件」从不触发扫描、永远显示空列表。现在 selectMode 由 Picker Binding 调用。
    func testSelectModeTriggersDuplicatesScan() async throws {
        try makeFile("a.bin", bytes: 4096)
        try makeFile("dup/a_copy.bin", bytes: 4096)
        try makeFile("small.txt", bytes: 10)

        let model = SpaceInsightModel()
        model.duplicateMinBytes = 0 // 本用例只验证模式切换，关掉默认 1MB 阈值
        model.scan(url: tempRoot)
        await waitUntil { !model.isScanning && !model.largestFiles.isEmpty }
        XCTAssertEqual(model.mode, .largest)
        XCTAssertTrue(model.duplicateGroups.isEmpty, "尚未切到重复文件模式")

        model.selectMode(.duplicates)
        XCTAssertEqual(model.mode, .duplicates)
        await waitUntil { !model.isScanning && !model.duplicateGroups.isEmpty }
        XCTAssertEqual(model.duplicateGroups.count, 1, "切模式必须触发扫描并找出重复组")

        // 切回已扫描过的模式：直接使用缓存，不重新扫描
        model.selectMode(.largest)
        XCTAssertFalse(model.isScanning, "已扫过的模式直接展示缓存")
        XCTAssertFalse(model.largestFiles.isEmpty)
    }

    /// 回归：删除失败的文件曾被计入 freedBytes（先累加后 trashItem）。失败项不得进报告字节数。
    func testTrashFailureIsNotCountedAsFreed() async {
        let model = SpaceInsightModel()
        let missing = tempRoot.appendingPathComponent("does-not-exist-\(UUID().uuidString).bin")
        let item = LargeFileItem(url: missing, size: 1024)
        model.largestFiles = [item]
        model.selectedLargeFileIDs = [item.id]

        model.trashSelectedLargeFiles()
        await waitUntil { !model.isDeleting && model.deleteReport != nil }

        let report = model.deleteReport
        XCTAssertEqual(report?.trashedCount, 0)
        XCTAssertEqual(report?.trashedBytes, 0, "删除失败项绝不能计入移入废纸篓字节数")
        XCTAssertEqual(report?.failedPaths, [missing.path])
        XCTAssertTrue(report?.summary.contains("失败") == true)
    }

    /// 扫描进行中切模式：旧任务被取消后迟到回调不得把 isScanning 置回 false 或覆盖新结果
    func testSelectModeDuringScanKeepsNewScanState() async throws {
        try makeFile("a.bin", bytes: 4096)
        try makeFile("dup/a_copy.bin", bytes: 4096)

        let model = SpaceInsightModel()
        model.duplicateMinBytes = 0 // 本用例只验证扫描中切模式，关掉默认 1MB 阈值
        model.scan(url: tempRoot)
        // 不等初始扫描结束就切到重复文件
        model.selectMode(.duplicates)
        await waitUntil { !model.isScanning && !model.duplicateGroups.isEmpty }
        XCTAssertEqual(model.mode, .duplicates)
        XCTAssertFalse(model.isScanning)
        XCTAssertEqual(model.duplicateGroups.count, 1)
    }

    /// 阈值：默认 1MB 以下不判重但报告「疑似重复被跳过」；改阈值触发重扫并更新计数
    func testDuplicateThresholdFiltersAndRescans() async throws {
        try makeFile("big-1.bin", bytes: 2048)
        try makeFile("big-2.bin", bytes: 2048)   // 同内容（0x41 填充）→ 真重复
        try makeFile("tiny-1.txt", bytes: 100)
        try makeFile("tiny-2.txt", bytes: 100)

        let model = SpaceInsightModel()
        XCTAssertEqual(model.duplicateMinBytes, 1_048_576, "默认阈值应为 1MB")
        model.scan(url: tempRoot)
        model.selectMode(.duplicates)
        // 不能只等 isScanning==false：cancelScan 与新任务置位之间存在 false 窗口，须等结果落地
        await waitUntil { !model.isScanning && model.duplicateIgnoredSmallFiles == 4 }
        XCTAssertTrue(model.duplicateGroups.isEmpty, "默认阈值下 2KB 的重复不参与判重")
        XCTAssertEqual(model.duplicateIgnoredSmallFiles, 4, "tiny 与 big 两对同尺寸文件都应计入被跳过")

        model.setDuplicateMinBytes(0)
        await waitUntil { !model.isScanning && model.duplicateGroups.count == 2 }
        XCTAssertEqual(model.duplicateGroups.count, 2, "阈值放开后 tiny 与 big 各成一组")
        XCTAssertEqual(model.duplicateIgnoredSmallFiles, 0)
    }

    /// 清理多余副本：保留「建议保留」的那份（规范位置/最新），而不是盲留第一份
    func testCleanupDuplicateGroupKeepsRecommended() async throws {
        let cacheDir = tempRoot.appendingPathComponent("Caches")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let oldInCache = cacheDir.appendingPathComponent("app.bin")
        let newestCopy = tempRoot.appendingPathComponent("app copy.bin")
        try Data([0x1]).write(to: oldInCache)
        try Data([0x2]).write(to: newestCopy)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)],
                                              ofItemAtPath: oldInCache.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000_000)],
                                              ofItemAtPath: newestCopy.path)

        let model = SpaceInsightModel()
        let group = DuplicateGroup(size: 1, files: [LargeFileItem(url: oldInCache, size: 1),
                                                    LargeFileItem(url: newestCopy, size: 1)])
        model.duplicateGroups = [group]

        model.cleanupDuplicateGroup(group.id)
        await waitUntil { !model.isDeleting && model.deleteReport != nil }

        XCTAssertEqual(model.deleteReport?.trashedCount, 1)
        XCTAssertEqual(model.deleteReport?.trashedBytes, 1)
        // 组内只剩 1 份时整组消失；被保留的必须是规范位置的新文件（即使名字带 copy 标记）
        XCTAssertTrue(model.duplicateGroups.isEmpty, "清理后只剩 1 份，组应从列表移除")
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldInCache.path),
                       "缓存目录的旧文件应被移入废纸篓")
        XCTAssertTrue(FileManager.default.fileExists(atPath: newestCopy.path),
                      "应保留规范位置的新文件")
    }
}
