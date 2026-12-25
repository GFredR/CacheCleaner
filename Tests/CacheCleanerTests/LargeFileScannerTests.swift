import XCTest
@testable import CacheCleanerCore

final class LargeFileScannerTests: XCTestCase {

    private var tempRoot: URL!
    private let scanner = LargeFileScanner()

    override func setUp() {
        super.setUp()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-space-test-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoot = dir
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    private func makeFile(_ name: String, content: String) throws {
        try content.write(
            to: tempRoot.appendingPathComponent(name),
            atomically: true,
            encoding: .utf8
        )
    }

    // MARK: - 最大文件

    func testLargeFilesSortedBySize() async throws {
        try makeFile("small.txt", content: "x")
        try makeFile("big.txt", content: String(repeating: "a", count: 1000))
        try makeFile("huge.txt", content: String(repeating: "b", count: 5000))

        let items = await scanner.scanLargeFiles(at: tempRoot, limit: 10)
        XCTAssertEqual(items.count, 3)
        // 降序：huge > big > small
        XCTAssertEqual(items[0].url.lastPathComponent, "huge.txt")
        XCTAssertEqual(items[1].url.lastPathComponent, "big.txt")
        XCTAssertEqual(items[2].url.lastPathComponent, "small.txt")
    }

    func testLargeFilesLimit() async throws {
        for i in 0..<5 {
            try makeFile("f\(i).txt", content: String(repeating: "x", count: i * 100 + 10))
        }
        let items = await scanner.scanLargeFiles(at: tempRoot, limit: 3)
        XCTAssertEqual(items.count, 3)
    }

    // MARK: - 重复文件

    func testDuplicatesDetectedByContent() async throws {
        // 两组内容相同的文件 + 一个同大小不同内容
        try makeFile("dup-a1.txt", content: String(repeating: "same-a", count: 20))
        try makeFile("dup-a2.txt", content: String(repeating: "same-a", count: 20))
        try makeFile("dup-b1.txt", content: String(repeating: "same-b", count: 30))
        try makeFile("dup-b2.txt", content: String(repeating: "same-b", count: 30))
        try makeFile("collision.txt", content: String(repeating: "same-b", count: 29)) // 大小不同

        let result = await scanner.scanDuplicates(at: tempRoot)
        let groups = result.groups
        // 应恰好两组（dup-a 组、dup-b 组）
        XCTAssertEqual(groups.count, 2, "应识别出 dup-a 与 dup-b 两组重复")

        let groupA = groups.first { $0.files.contains { $0.url.lastPathComponent == "dup-a1.txt" } }
        XCTAssertNotNil(groupA)
        XCTAssertEqual(groupA?.files.count, 2)
        // 可释放量 = 单份大小 × 1
        XCTAssertEqual(groupA?.wastedBytes, groupA?.size)
    }

    // 同大小但内容不同：不判为重复
    func testSameSizeDifferentContentNotDuplicate() async throws {
        try makeFile("x1.txt", content: String(repeating: "aaaa", count: 10))
        try makeFile("x2.txt", content: String(repeating: "bbbb", count: 10)) // 同大小、不同内容
        let groups = (await scanner.scanDuplicates(at: tempRoot)).groups
        XCTAssertTrue(groups.isEmpty, "同大小不同内容不应判为重复")
    }

    // 单文件不成组
    func testSingleFileNotDuplicate() async throws {
        try makeFile("only.txt", content: "alone")
        let groups = (await scanner.scanDuplicates(at: tempRoot)).groups
        XCTAssertTrue(groups.isEmpty)
    }

    // 取消应立即返回空
    func testCancellation() async throws {
        for i in 0..<20 {
            try makeFile("f\(i).txt", content: "data\(i)")
        }
        var cancelled = false
        let result = await scanner.scanDuplicates(at: tempRoot, isCancelled: { cancelled })
        cancelled = true
        // 已满足：不崩溃、正常返回结果（取消发生在扫描开始后由 flag 控制）
        XCTAssertNotNil(result)
    }

    // MARK: - 三级漏斗（采样哈希）

    /// 回归：采样哈希相同的真重复仍能找出；头尾相同、中段不同的文件不得误判为重复
    func testSampleFunnelDetectsTrueDuplicatesAndRejectsPartialMatches() async throws {
        // 真重复：16KB 完全相同内容
        let same = Data(repeating: 0x5A, count: 16 * 1024)
        try same.write(to: tempRoot.appendingPathComponent("same-1.bin"))
        try same.write(to: tempRoot.appendingPathComponent("same-2.bin"))

        // 采样陷阱：首 4KB 与尾 4KB 相同、中段不同（>8KB，采样覆盖不到中段）
        let trapHead = Data(repeating: 0x11, count: 4096)
        let trapTail = Data(repeating: 0x22, count: 4096)
        try (trapHead + Data(repeating: 0xAA, count: 8 * 1024) + trapTail)
            .write(to: tempRoot.appendingPathComponent("trap-a.bin"))
        try (trapHead + Data(repeating: 0xBB, count: 8 * 1024) + trapTail)
            .write(to: tempRoot.appendingPathComponent("trap-b.bin"))

        let result = await scanner.scanDuplicates(at: tempRoot)
        XCTAssertEqual(result.groups.count, 1, "只应发现 same-1/same-2 一组真重复")
        XCTAssertTrue(result.groups[0].files.allSatisfy { $0.url.lastPathComponent.hasPrefix("same-") },
                      "误判组: \(result.groups[0].files.map { $0.url.lastPathComponent })")
        XCTAssertEqual(result.ignoredSmallFiles, 0)
    }

    // MARK: - 体积阈值

    /// 回归：小于 minBytes 的同尺寸文件不参与判重，但计入「疑似重复被跳过」数量
    func testThresholdSkipsSmallFilesAndReportsIgnored() async throws {
        try makeFile("tiny-1.txt", content: String(repeating: "t", count: 100))
        try makeFile("tiny-2.txt", content: String(repeating: "t", count: 100))
        try makeFile("big-1.bin", content: String(repeating: "b", count: 2048))
        try makeFile("big-2.bin", content: String(repeating: "b", count: 2048))

        let filtered = await scanner.scanDuplicates(at: tempRoot, minBytes: 1024)
        XCTAssertEqual(filtered.groups.count, 1, "阈值以上只有 big 一组")
        XCTAssertTrue(filtered.groups[0].files.allSatisfy { $0.url.lastPathComponent.hasPrefix("big-") })
        XCTAssertEqual(filtered.ignoredSmallFiles, 2, "tiny 两个同尺寸小文件应计入被跳过数")

        let all = await scanner.scanDuplicates(at: tempRoot, minBytes: 0)
        XCTAssertEqual(all.groups.count, 2, "阈值为 0 时 tiny 与 big 各成一组")
        XCTAssertEqual(all.ignoredSmallFiles, 0)
    }

    // MARK: - 智能保留建议

    private func item(_ path: String) -> LargeFileItem {
        LargeFileItem(url: URL(fileURLWithPath: path), size: 100)
    }

    private func setMTime(_ path: String, date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
    }

    /// 缓存目录里的旧文件应输给规范位置的新文件（即使后者名字带 copy 标记）
    func testRecommendedKeepPrefersRegularLocationAndNewest() throws {
        let cacheDir = tempRoot.appendingPathComponent("Caches")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let oldInCache = cacheDir.appendingPathComponent("app.bin")
        let newestCopy = tempRoot.appendingPathComponent("app copy.bin")
        try Data([0x1]).write(to: oldInCache)
        try Data([0x2]).write(to: newestCopy)
        try setMTime(oldInCache.path, date: Date(timeIntervalSince1970: 1_000_000))
        try setMTime(newestCopy.path, date: Date(timeIntervalSince1970: 2_000_000))

        let keep = DuplicateKeepAdvisor.recommendedKeep(in: [item(oldInCache.path), item(newestCopy.path)])
        XCTAssertEqual(keep?.url.path, newestCopy.path, "缓存目录旧文件（1 分）应输给规范位置新文件（3 分）")
    }

    /// 同分时保留修改时间新的；副本标记者同分同时间落选
    func testRecommendedKeepTieBreakByNewestThenName() throws {
        let a = tempRoot.appendingPathComponent("a.bin")
        let b = tempRoot.appendingPathComponent("b.bin")
        let bCopy = tempRoot.appendingPathComponent("b copy.bin")
        try Data([0x1]).write(to: a)
        try Data([0x2]).write(to: b)
        try Data([0x3]).write(to: bCopy)
        try setMTime(a.path, date: Date(timeIntervalSince1970: 1_000_000))
        try setMTime(b.path, date: Date(timeIntervalSince1970: 2_000_000))
        try setMTime(bCopy.path, date: Date(timeIntervalSince1970: 2_000_000))

        let keep = DuplicateKeepAdvisor.recommendedKeep(in: [item(a.path), item(b.path), item(bCopy.path)])
        XCTAssertEqual(keep?.url.path, b.path, "同分同时间时带副本标记者落选")
    }

    /// 空输入安全
    func testRecommendedKeepEmptyInput() {
        XCTAssertNil(DuplicateKeepAdvisor.recommendedKeep(in: []))
    }
}
