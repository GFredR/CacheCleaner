import Foundation
import CoreGraphics
import ImageIO
import AppKit

/// 「空间洞察 · 相似图片」里的一条图片条目（size / 像素尺寸在指纹阶段一并取回）
struct SimilarImageItem: Identifiable, Hashable {
    let id: UUID
    let url: URL
    let size: Int64
    let pixelWidth: Int
    let pixelHeight: Int

    init(url: URL, size: Int64, pixelWidth: Int, pixelHeight: Int) {
        self.id = UUID()
        self.url = url
        self.size = size
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    /// 像素总数（保留建议的主排序键）
    var pixelCount: Int { pixelWidth * pixelHeight }
}

/// 一组视觉相似图片（不是字节级重复；字节级重复请用「重复文件」模式）
struct SimilarImageGroup: Identifiable {
    let id = UUID()
    var images: [SimilarImageItem]
    /// 建议保留项（SimilarImageKeepAdvisor：像素最多 > 文件最大 > 路径字典序）
    let suggestedKeepID: UUID

    /// 可释放量 = 其余图片体积合计（相对建议保留项）
    var wastedBytes: Int64 {
        guard let keep = images.first(where: { $0.id == suggestedKeepID }) else { return 0 }
        return images.filter { $0.id != keep.id }.reduce(0) { $0 + $1.size }
    }
    var wastedString: String { SizeFormatter.string(from: wastedBytes) }
}

/// 相似图片扫描结果
struct SimilarImageScanResult {
    /// 相似组（按可释放量降序；单张不成组不出现）
    let groups: [SimilarImageGroup]
    /// 因小于阈值未参与比对的图片数（刻意跳过，只报数量）
    let ignoredSmallImages: Int
}

/// 相似图片扫描器：把每张图缩到 17×16 灰度，做 dHash（水平相邻像素比较）+ 平均亮度，
/// 汉明距离 ≤ 阈值且亮度差 ≤ 护栏判定为相似。
///
/// 设计红线（SimilarImageScannerTests 钉死）：
/// 1. 只收已知图片扩展名的常规文件；指纹阶段解不出图（损坏/伪装扩展名）→ 跳过，绝不上报
/// 2. **纯色图护栏**：dHash 对纯色图全为 0 位——纯黑与纯白会撞出距离 0，
///    因此平均亮度差 > maxMeanLumaDiff 的一律不相似（防纯色/曝光差异误判）
/// 3. 相似 ≠ 相同：结论是「视觉相似」，UI 明确提示；删除只走废纸篓且每组保留一份
/// 4. 缩略图用 CGImageSourceCreateThumbnailAtIndex（不解码全图），全程只读
enum SimilarImageScanner {

    /// 已知图片扩展名（小写；伪装扩展名的文件由指纹阶段兜底跳过）
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "webp", "bmp"
    ]

    /// 指纹网格：17×16 灰度 → 水平相邻比较得 16×16 = 256 位
    static let gridWidth = 17
    static let gridHeight = 16

    /// 相似判定阈值：256 位汉明距离 ≤ 20（实测对缩放/轻度压缩噪声留足余量，对真不同图足够远）
    static let maxHammingDistance = 20
    /// 平均亮度护栏：亮度差超过该值（0–255）即使 dHash 相近也不判相似（纯色图红线）
    static let maxMeanLumaDiff = 24

    // MARK: - 指纹

    struct Fingerprint {
        let bits: [Bool]      // 256 位 dHash
        let meanLuma: Int     // 0–255 平均灰度
    }

    /// 读图片并生成指纹；解不出图返回 nil（调用方跳过该文件）
    static func fingerprint(at url: URL) -> Fingerprint? {
        let w = gridWidth, h = gridHeight
        var buffer = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(
            data: &buffer,
            width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
        ]
        // 缩略图不解码全图；损坏/伪装扩展名在此失败
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        ctx.interpolationQuality = .medium
        // 拉伸到固定网格（与标准 dHash 一致；宽高比信息另行保留在条目上）
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        // dHash：每行内水平相邻像素比较（左 > 右 → 位为 1 的方向约定固定即可）
        var bits = [Bool](repeating: false, count: 16 * h)
        var y = 0
        while y < h {
            let row = y * w
            var x = 0
            while x < 16 {
                bits[y * 16 + x] = buffer[row + x] > buffer[row + x + 1]
                x += 1
            }
            y += 1
        }
        let mean = buffer.reduce(0) { $0 + Int($1) } / (w * h)
        return Fingerprint(bits: bits, meanLuma: mean)
    }

    /// 汉明距离
    static func hammingDistance(_ a: [Bool], _ b: [Bool]) -> Int {
        zip(a, b).reduce(0) { $0 + ($1.0 != $1.1 ? 1 : 0) }
    }

    /// 相似判定：dHash 距离 ≤ 阈值 且 平均亮度差 ≤ 护栏（纯色图红线）
    static func isSimilar(_ a: Fingerprint, _ b: Fingerprint) -> Bool {
        guard abs(a.meanLuma - b.meanLuma) <= maxMeanLumaDiff else { return false }
        return hammingDistance(a.bits, b.bits) <= maxHammingDistance
    }

    // MARK: - 扫描

    /// 扫描目录下的相似图片组
    /// - Parameter minBytes: 参与比对的图片最小体积（字节），默认 100 KB（小图噪声大、清理价值低）
    static func scanSimilarImages(
        at url: URL,
        minBytes: Int64 = 100_000,
        isCancelled: @escaping () -> Bool = { false },
        onProgress: @escaping (Int) -> Void = { _ in }
    ) async -> SimilarImageScanResult {
        await Task.detached(priority: .userInitiated) {
            Self.scanSync(at: url, minBytes: minBytes, onProgress: onProgress, isCancelled: isCancelled)
        }.value
    }

    private static func scanSync(
        at url: URL,
        minBytes: Int64,
        onProgress: (Int) -> Void,
        isCancelled: () -> Bool
    ) -> SimilarImageScanResult {
        var candidates: [(url: URL, size: Int64)] = []
        var ignoredSmallImages = 0
        var processed = 0
        LargeFileScanner.forEachRegularFile(at: url, isCancelled: isCancelled) { fileURL, size in
            processed += 1
            if processed % 200 == 0 { onProgress(processed) }
            guard imageExtensions.contains(fileURL.pathExtension.lowercased()) else { return }
            if size < minBytes {
                ignoredSmallImages += 1
                return
            }
            if size <= 0 { return }
            candidates.append((fileURL, size))
        }
        if isCancelled() {
            return SimilarImageScanResult(groups: [], ignoredSmallImages: 0)
        }

        // 指纹阶段：解不出图的跳过（伪装扩展名/损坏文件绝不上报）
        var fingerprints: [(item: SimilarImageItem, fp: Fingerprint)] = []
        for (index, candidate) in candidates.enumerated() {
            if isCancelled() { break }
            let dims = pixelDimensions(at: candidate.url)
            guard let dims else { continue }
            guard let fp = fingerprint(at: candidate.url) else { continue }
            fingerprints.append((
                SimilarImageItem(url: candidate.url, size: candidate.size,
                                 pixelWidth: dims.width, pixelHeight: dims.height),
                fp
            ))
            if (index + 1) % 10 == 0 { onProgress(index + 1) }
        }
        if isCancelled() {
            return SimilarImageScanResult(groups: [], ignoredSmallImages: 0)
        }

        // 贪心分组：按体积降序，与每组代表元（首张）比对，命中入组否则新组。O(n·组数) 足够。
        var clusters: [[(item: SimilarImageItem, fp: Fingerprint)]] = []
        for entry in fingerprints {
            if let idx = clusters.firstIndex(where: { isSimilar($0[0].fp, entry.fp) }) {
                clusters[idx].append(entry)
            } else {
                clusters.append([entry])
            }
        }

        let groups = clusters.compactMap { members -> SimilarImageGroup? in
            guard members.count >= 2 else { return nil }
            let items = members.map(\.item)
            let keep = SimilarImageKeepAdvisor.recommendedKeep(in: items) ?? items[0]
            return SimilarImageGroup(images: items, suggestedKeepID: keep.id)
        }
        .sorted { $0.wastedBytes > $1.wastedBytes }
        return SimilarImageScanResult(groups: groups, ignoredSmallImages: ignoredSmallImages)
    }

    /// 图片像素尺寸（不解码全图：CGImageSourceCopyPropertiesAtIndex）
    static func pixelDimensions(at url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return (width, height)
    }
}

/// 「相似组保留哪一张」的推荐（纯函数）：像素最多（清晰度最高）> 文件体积最大 > 路径字典序小者。
/// 只做「建议」不做决定：是否清理由用户确认（确认弹窗显示保留项）。
enum SimilarImageKeepAdvisor {
    static func recommendedKeep(in images: [SimilarImageItem]) -> SimilarImageItem? {
        guard !images.isEmpty else { return nil }
        return images.max { lhs, rhs in
            if lhs.pixelCount != rhs.pixelCount { return lhs.pixelCount < rhs.pixelCount }
            if lhs.size != rhs.size { return lhs.size < rhs.size }
            // 平分：路径大者视为「更小」，使路径小者胜出（稳定）
            return lhs.url.path > rhs.url.path
        }
    }
}

/// 行缩略图缓存（UI 用）：CGImageSourceThumbnail 生成小图 + NSCache，内存不足自动淘汰
enum ImageThumbnailStore {
    private static let cache = NSCache<NSURL, NSImage>()

    static func thumbnail(at url: URL, maxPixel: Int = 64) -> NSImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}
