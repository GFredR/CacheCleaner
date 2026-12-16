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
        model.scan(url: tempRoot)
        // 不等初始扫描结束就切到重复文件
        model.selectMode(.duplicates)
        await waitUntil { !model.isScanning && !model.duplicateGroups.isEmpty }
        XCTAssertEqual(model.mode, .duplicates)
        XCTAssertFalse(model.isScanning)
        XCTAssertEqual(model.duplicateGroups.count, 1)
    }
}
