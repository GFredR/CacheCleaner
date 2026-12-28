import Foundation
import CryptoKit

/// 「空间洞察」里展示的大文件项
struct LargeFileItem: Identifiable, Hashable {
    let id: UUID
    let url: URL
    let size: Int64

    init(url: URL, size: Int64) {
        self.id = UUID()
        self.url = url
        self.size = size
    }

    var sizeString: String { SizeFormatter.string(from: size) }
}

/// 一组重复文件（size 相同 + 内容哈希相同）
struct DuplicateGroup: Identifiable {
    let id = UUID()
    /// 组内每个文件的单文件大小
    let size: Int64
    var files: [LargeFileItem]

    var sizeString: String { SizeFormatter.string(from: size) }

    /// 可释放的冗余大小 = size ×（保留 1 份外的数量）
    var wastedBytes: Int64 {
        size * Int64(max(0, files.count - 1))
    }
    var wastedString: String { SizeFormatter.string(from: wastedBytes) }
}

/// 重复文件扫描结果
struct DuplicateScanResult {
    /// 重复组（按可释放量降序）
    let groups: [DuplicateGroup]
    /// 因小于 minBytes 阈值而未参与判重的「疑似重复」文件数：
    /// 这些文件 size 撞车（同尺寸 ≥2 个）但低于阈值，被刻意跳过，只报告数量不列条目
    let ignoredSmallFiles: Int
}

/// 只读空间扫描器：最大文件 + 重复文件检测。
/// 全程只读（不标记删除、不写磁盘状态），可增量汇报进度、可取消。
final class LargeFileScanner {

    /// 扫描目录内最大的 N 个大文件
    func scanLargeFiles(
        at url: URL,
        limit: Int,
        isCancelled: @escaping () -> Bool = { false },
        onProgress: @escaping (Int) -> Void = { _ in }
    ) async -> [LargeFileItem] {
        await Task.detached(priority: .userInitiated) {
            Self.scanLargeFilesSync(at: url, limit: limit, onProgress: onProgress, isCancelled: isCancelled)
        }.value
    }

    /// 扫描重复文件：三级漏斗——size 粗分组 → 首/尾 4KB 采样哈希粗筛 → 全量哈希精确判重
    /// - Parameter minBytes: 判重最小体积（字节）；小于该值的文件不参与哈希（计入 ignoredSmallFiles）
    func scanDuplicates(
        at url: URL,
        minBytes: Int64 = 0,
        isCancelled: @escaping () -> Bool = { false },
        onProgress: @escaping (Int) -> Void = { _ in }
    ) async -> DuplicateScanResult {
        await Task.detached(priority: .userInitiated) {
            Self.scanDuplicatesSync(at: url, minBytes: minBytes, onProgress: onProgress, isCancelled: isCancelled)
        }.value
    }

    // MARK: - 同步核心

    private static func scanLargeFilesSync(
        at url: URL,
        limit: Int,
        onProgress: (Int) -> Void,
        isCancelled: () -> Bool
    ) -> [LargeFileItem] {
        var heap: [LargeFileItem] = []
        var processed = 0
        forEachRegularFile(at: url, isCancelled: isCancelled) { fileURL, size in
            processed += 1
            if processed % 200 == 0 { onProgress(processed) }
            if size <= 0 { return }
            let item = LargeFileItem(url: fileURL, size: size)
            if heap.count < limit {
                heap.append(item)
                heap.sort { $0.size > $1.size }
            } else if size > heap.last?.size ?? 0 {
                heap[heap.count - 1] = item
                heap.sort { $0.size > $1.size }
            }
        }
        return heap
    }

    /// 采样块大小（首/尾各 4KB）；文件 ≤ 2×该值时采样已覆盖整个文件，采样哈希即等价全量
    private static let sampleChunkLimit = 4096

    private static func scanDuplicatesSync(
        at url: URL,
        minBytes: Int64,
        onProgress: (Int) -> Void,
        isCancelled: () -> Bool
    ) -> DuplicateScanResult {
        // 第一遍：按 size 收集（内存里只留 path + size，符合只读扫描）
        var bySize: [Int64: [URL]] = [:]
        var processed = 0
        forEachRegularFile(at: url, isCancelled: isCancelled) { fileURL, size in
            processed += 1
            if processed % 200 == 0 { onProgress(processed) }
            if size <= 0 { return }
            bySize[size, default: []].append(fileURL)
        }
        if isCancelled() { return DuplicateScanResult(groups: [], ignoredSmallFiles: 0) }

        // 阈值以下的「疑似重复」：size 撞车但低于阈值，刻意跳过哈希（只报告数量）
        let ignoredSmallFiles = bySize
            .filter { $0.key < minBytes && $0.value.count >= 2 }
            .reduce(0) { $0 + $1.value.count }

        // 第二遍：size 相同且 >=2 → 采样哈希粗筛 → 采样相同才做全量哈希精确判重
        // （绝大多数同尺寸不同内容的文件在采样阶段就被排除，避免全量 IO）
        var groups: [DuplicateGroup] = []
        var hashed = 0
        let candidates = bySize.filter { $0.key >= minBytes && $0.value.count >= 2 }
        let totalToHash = candidates.reduce(0) { $0 + $1.value.count }
        for (size, urls) in candidates {
            if isCancelled() { break }
            var bySample: [String: [URL]] = [:]
            for fileURL in urls {
                if isCancelled() { break }
                if let digest = sampleDigest(of: fileURL, size: size) {
                    bySample[digest, default: []].append(fileURL)
                }
                hashed += 1
                if hashed % 20 == 0, totalToHash > 0 {
                    onProgress(hashed)
                }
            }
            if size <= Int64(sampleChunkLimit * 2) {
                // 小文件（≤8KB）：采样已覆盖整个文件，采样哈希等价全量，无需再读一遍
                for sampleGroup in bySample.values where sampleGroup.count >= 2 {
                    groups.append(DuplicateGroup(size: size, files: sampleGroup.map { LargeFileItem(url: $0, size: size) }))
                }
                continue
            }
            for sampleGroup in bySample.values where sampleGroup.count >= 2 {
                if isCancelled() { break }
                var byHash: [String: [LargeFileItem]] = [:]
                for fileURL in sampleGroup {
                    if isCancelled() { break }
                    if let digest = sha256Digest(of: fileURL) {
                        byHash[digest, default: []].append(LargeFileItem(url: fileURL, size: size))
                    }
                }
                for items in byHash.values where items.count >= 2 {
                    groups.append(DuplicateGroup(size: size, files: items))
                }
            }
        }
        // 按可释放量降序
        return DuplicateScanResult(groups: groups.sorted { $0.wastedBytes > $1.wastedBytes },
                                   ignoredSmallFiles: ignoredSmallFiles)
    }

    // MARK: - 枚举与哈希

    /// 递归枚举常规文件并回调其大小；返回前已按符号链接跳过。
    /// internal：相似图片扫描器（SimilarImageScanner）复用同一枚举口径（跳链接/跳隐藏/跳包内）。
    static func forEachRegularFile(
        at url: URL,
        isCancelled: () -> Bool,
        _ body: (URL, Int64) -> Void
    ) {
        let fm = FileManager.default
        let rootURL = url.resolvingSymlinksInPath()
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsPackageDescendants, .skipsHiddenFiles]
        ) else { return }
        while let fileURL = enumerator.nextObject() as? URL {
            if isCancelled() { return }
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else { continue }
            if values.isSymbolicLink == true { continue }
            if values.isRegularFile != true { continue }
            body(fileURL, Int64(values.fileSize ?? 0))
        }
    }

    private static func sha256Digest(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        // 分块读，避免大文件一次读入内存
        var keepGoing = true
        while keepGoing {
            let chunk: Data
            do { chunk = try handle.read(upToCount: 1 << 20) ?? Data() }
            catch { return nil }
            if chunk.isEmpty { keepGoing = false }
            else { hasher.update(data: chunk) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 采样哈希：首 4KB + 尾 4KB + 文件长度。仅作全量哈希前的粗筛，绝不单独作为最终判重依据
    /// （例外：size ≤ 2×sampleChunkLimit 的小文件，采样已覆盖整个文件）
    private static func sampleDigest(of url: URL, size: Int64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            var hasher = SHA256()
            let head = try handle.read(upToCount: sampleChunkLimit) ?? Data()
            hasher.update(data: head)
            if size > Int64(head.count) {
                try handle.seek(toOffset: UInt64(max(0, size - Int64(sampleChunkLimit))))
                let tail = try handle.read(upToCount: sampleChunkLimit) ?? Data()
                hasher.update(data: tail)
            }
            // 长度入哈希：防止「头尾相同、中间不同」的两文件被误判为采样相同
            withUnsafeBytes(of: size.bigEndian) { hasher.update(data: Data($0)) }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        } catch {
            return nil
        }
    }
}

/// 「重复组保留哪一份」的推荐（纯函数）：打分高者优先保留。
/// 规则：不在缓存/临时/废纸篓目录（+2）> 修改时间较新（+1，可并列）> 文件名无副本标记（+1）；
/// 完全平分时按完整路径字典序（小者保留），结果稳定可复现。
/// 只做「建议」不做决定：是否清理、保留哪份始终由用户确认（确认弹窗会显示保留项）。
enum DuplicateKeepAdvisor {
    /// 命中即视为「非规范位置」（对完整路径的小写形式做子串匹配）
    private static let locationMarkers = ["/caches/", "/cache/", "/tmp/", "/temp/", "/.trash"]
    /// 文件名副本标记（大小写不敏感）
    private static let nameMarkers = ["copy", "副本"]

    static func recommendedKeep(in files: [LargeFileItem]) -> LargeFileItem? {
        guard !files.isEmpty else { return nil }
        let scored = files.map { file -> (item: LargeFileItem, score: Int, modified: Date, path: String) in
            let path = file.url.path
            let lower = path.lowercased()
            var score = 0
            if !locationMarkers.contains(where: { lower.contains($0) }) { score += 2 }
            let name = file.url.lastPathComponent.lowercased()
            let hasCopyMarker = nameMarkers.contains(where: { name.contains($0) })
                || file.url.lastPathComponent.range(of: #"\(\d+\)"#, options: .regularExpression) != nil
            if !hasCopyMarker { score += 1 }
            var modified = Date.distantPast
            if let values = try? file.url.resourceValues(forKeys: [.contentModificationDateKey]),
               let date = values.contentModificationDate {
                modified = date
            }
            return (file, score, modified, path)
        }
        // 修改时间最新的（可能并列）+1
        let newest = scored.map(\.modified).max() ?? .distantPast
        let ranked = scored.map { entry -> (item: LargeFileItem, score: Int, modified: Date, path: String) in
            entry.modified >= newest
                ? (item: entry.item, score: entry.score + 1, modified: entry.modified, path: entry.path)
                : entry
        }
        return ranked.max {
            if $0.score != $1.score { return $0.score < $1.score }
            if $0.modified != $1.modified { return $0.modified < $1.modified }
            // 完全平分：路径大者视为「更小」，使路径小者胜出（稳定）
            return $0.path > $1.path
        }?.item
    }
}