import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import CacheCleanerCore

/// 相似图片扫描器测试：指纹/分组/纯色护栏/阈值/保留建议
/// 夹具全部由 CoreGraphics 现场生成 PNG（灰度图案闭包逐像素着色），不依赖任何资源文件
final class SimilarImageScannerTests: XCTestCase {

    private var tempRoot: URL!

    override func setUpWithError() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-similar-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoot = dir
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    // MARK: - 夹具

    /// 按闭包逐像素生成灰度 PNG（w×h），闭包入参为归一化坐标 0..<1
    @discardableResult
    private func makePNG(
        _ relative: String,
        width: Int = 128, height: Int = 128,
        pixel: (_ nx: Double, _ ny: Double) -> UInt8
    ) throws -> URL {
        let url = tempRoot.appendingPathComponent(relative)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let (w, h) = (width, height)
        var buffer = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                buffer[y * w + x] = pixel(Double(x) / Double(w), Double(y) / Double(h))
            }
        }
        var bytes = buffer
        guard let ctx = CGContext(
            data: &bytes, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let image = ctx.makeImage() else {
            throw XCTSkip("无法创建图形上下文")
        }
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw XCTSkip("无法创建 PNG 目标")
        }
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    private func writeJunk(_ relative: String, ext: String, content: String = "not an image <<<") throws -> URL {
        let url = tempRoot.appendingPathComponent("\(relative).\(ext)")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.data(using: .utf8)!.write(to: url)
        return url
    }

    /// 平滑对角渐变（缩放不变：归一化坐标下同一函数）
    private let gradient: (Double, Double) -> UInt8 = { nx, ny in
        UInt8(max(0, min(255, Int((nx + ny) * 127.5))))
    }

    /// 8 像素棋盘
    private func checkerboard(_ nx: Double, _ ny: Double) -> UInt8 {
        let x = Int(nx * 128) / 8, y = Int(ny * 128) / 8
        return (x + y) % 2 == 0 ? 30 : 220
    }

    // MARK: - 指纹

    func testHammingDistance() {
        let a = [true, false, true, true]
        let b = [true, false, false, false]
        // 差异在第 2、3 位（true→false ×2）
        XCTAssertEqual(SimilarImageScanner.hammingDistance(a, b), 2)
        XCTAssertEqual(SimilarImageScanner.hammingDistance(a, a), 0)
        XCTAssertEqual(SimilarImageScanner.hammingDistance([], []), 0)
        let c = [true, false, true, false]
        XCTAssertEqual(SimilarImageScanner.hammingDistance(a, c), 1)
    }

    func testFingerprintOfSolidColors() throws {
        let black = try makePNG("black.png") { _, _ in 0 }
        let fp = try XCTUnwrap(SimilarImageScanner.fingerprint(at: black))
        XCTAssertEqual(fp.meanLuma, 0)
        XCTAssertEqual(fp.bits.count, SimilarImageScanner.gridHeight * 16)
    }

    // MARK: - 分组

    func testIdenticalCopiesGrouped() async throws {
        let a = try makePNG("a/img.png", pixel: gradient)
        let b = try makePNG("b/img.png", pixel: gradient)
        let result = await SimilarImageScanner.scanSimilarImages(at: tempRoot, minBytes: 0)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.groups.first?.images.count, 2)
        // 枚举根会解析符号链接（/var → /private/var），两侧都 resolve 后比较
        let paths = Set((result.groups.first?.images.map(\.url) ?? []).map { $0.resolvingSymlinksInPath().path })
        XCTAssertTrue(paths.contains(a.resolvingSymlinksInPath().path))
        XCTAssertTrue(paths.contains(b.resolvingSymlinksInPath().path))
    }

    /// 同一图案不同分辨率（128 与 256）：dHash 归一化坐标下位形一致 → 相似
    func testScaledVersionGrouped() async throws {
        _ = try makePNG("small/img.png", width: 128, height: 128, pixel: gradient)
        _ = try makePNG("big/img.png", width: 256, height: 256, pixel: gradient)
        let result = await SimilarImageScanner.scanSimilarImages(at: tempRoot, minBytes: 0)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.groups.first?.images.count, 2)
    }

    /// 红线：纯黑 vs 纯白 —— dHash 全 0 位会撞出距离 0，必须被平均亮度护栏拦下
    func testSolidBlackAndWhiteNotGrouped() async throws {
        _ = try makePNG("black.png") { _, _ in 0 }
        _ = try makePNG("white.png") { _, _ in 255 }
        let result = await SimilarImageScanner.scanSimilarImages(at: tempRoot, minBytes: 0)
        XCTAssertTrue(result.groups.isEmpty)
    }

    func testDifferentImagesNotGrouped() async throws {
        _ = try makePNG("grad/img.png", pixel: gradient)
        _ = try makePNG("checker/img.png", pixel: checkerboard)
        let result = await SimilarImageScanner.scanSimilarImages(at: tempRoot, minBytes: 0)
        XCTAssertTrue(result.groups.isEmpty)
    }

    func testNestedDirectoriesScanned() async throws {
        _ = try makePNG("deep/nested/one.png", pixel: gradient)
        _ = try makePNG("deep/other/two.png", pixel: gradient)
        let result = await SimilarImageScanner.scanSimilarImages(at: tempRoot, minBytes: 0)
        XCTAssertEqual(result.groups.count, 1)
    }

    // MARK: - 红线：坏文件与伪装扩展名

    /// 损坏 / 伪装扩展名（内容不是图）→ 指纹阶段解不出图 → 跳过绝不误报
    func testCorruptAndFakeExtensionSkipped() async throws {
        _ = try writeJunk("broken", ext: "png")
        _ = try writeJunk("fake", ext: "jpg")
        _ = try writeJunk("note", ext: "txt") // 非图片扩展名根本不收
        let result = await SimilarImageScanner.scanSimilarImages(at: tempRoot, minBytes: 0)
        XCTAssertTrue(result.groups.isEmpty)
    }

    /// 阈值：全部图片低于阈值 → 不比对、只报数量
    func testThresholdExcludesAllAndCounts() async throws {
        _ = try makePNG("a/img.png", pixel: gradient)
        _ = try makePNG("b/img.png", pixel: gradient)
        // 夹具 PNG 只有几 KB，用天文数字阈值全排除
        let result = await SimilarImageScanner.scanSimilarImages(at: tempRoot, minBytes: 1_000_000_000)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertEqual(result.ignoredSmallImages, 2)
    }

    // MARK: - 保留建议（纯函数，无 IO）

    func testKeepHighestPixelCount() {
        let lowResBigFile = SimilarImageItem(
            url: URL(fileURLWithPath: "/tmp/a.png"), size: 5_000, pixelWidth: 100, pixelHeight: 100)
        let highResSmallFile = SimilarImageItem(
            url: URL(fileURLWithPath: "/tmp/b.png"), size: 800, pixelWidth: 400, pixelHeight: 400)
        let keep = SimilarImageKeepAdvisor.recommendedKeep(in: [lowResBigFile, highResSmallFile])
        XCTAssertEqual(keep?.id, highResSmallFile.id)
    }

    func testKeepTiebreaksByFileSizeThenPath() {
        let a = SimilarImageItem(url: URL(fileURLWithPath: "/tmp/aaa.png"),
                                 size: 1_000, pixelWidth: 100, pixelHeight: 100)
        let b = SimilarImageItem(url: URL(fileURLWithPath: "/tmp/bbb.png"),
                                 size: 2_000, pixelWidth: 100, pixelHeight: 100)
        // 像素相同 → 文件大者保留
        XCTAssertEqual(SimilarImageKeepAdvisor.recommendedKeep(in: [a, b])?.id, b.id)
        let c = SimilarImageItem(url: URL(fileURLWithPath: "/tmp/ccc.png"),
                                 size: 1_000, pixelWidth: 100, pixelHeight: 100)
        // 全平 → 路径字典序小者保留
        XCTAssertEqual(SimilarImageKeepAdvisor.recommendedKeep(in: [a, c])?.id, a.id)
        XCTAssertNil(SimilarImageKeepAdvisor.recommendedKeep(in: []))
    }

    // MARK: - 尺寸读取

    func testPixelDimensions() throws {
        let url = try makePNG("dims.png", width: 320, height: 200, pixel: gradient)
        let dims = try XCTUnwrap(SimilarImageScanner.pixelDimensions(at: url))
        XCTAssertEqual(dims.width, 320)
        XCTAssertEqual(dims.height, 200)
        XCTAssertNil(SimilarImageScanner.pixelDimensions(at: tempRoot.appendingPathComponent("nope.png")))
    }
}
