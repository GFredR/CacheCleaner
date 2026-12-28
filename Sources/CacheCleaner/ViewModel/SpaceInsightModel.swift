import Foundation
import AppKit
import Combine

/// 「空间洞察」视图模型：选目录后只读扫描最大文件 / 重复文件
@MainActor
final class SpaceInsightModel: ObservableObject {

    @Published var rootURL: URL?
    @Published var rootName: String = ""
    @Published var largestFiles: [LargeFileItem] = []
    @Published var duplicateGroups: [DuplicateGroup] = []
    @Published var isScanning = false
    /// 当前展示模式；只能通过 `selectMode(_:)` 修改（Picker 用自定义 Binding 调用），
    /// 切换模式与「是否需要补扫」由同一处决定，不会脱节
    @Published private(set) var mode: Mode = .largest
    @Published var scannedCount = 0

    // 重复文件判重
    /// 判重最小体积（字节）：小于该值的文件不参与哈希判重（清理价值小、噪音大），默认 1MB
    @Published var duplicateMinBytes: Int64 = 1_048_576
    /// 因小于阈值未参与判重的「疑似重复」文件数（size 撞车但被阈值跳过）
    @Published private(set) var duplicateIgnoredSmallFiles = 0

    // 相似图片（视觉相似，非字节级重复）
    @Published var similarGroups: [SimilarImageGroup] = []
    /// 因小于阈值未参与比对的图片数
    @Published private(set) var similarIgnoredSmallImages = 0
    /// 参与比对的图片最小体积，默认 100 KB
    @Published var similarMinBytes: Int64 = 100_000

    // 大文件勾选删除
    @Published var selectedLargeFileIDs: Set<UUID> = []
    // 删除进行中（重入保护）
    @Published private(set) var isDeleting = false
    // 删除结果反馈
    @Published var deleteReport: DeleteReport?

    enum Mode: String, CaseIterable, Identifiable, Hashable {
        case largest = "最大文件"
        case duplicates = "重复文件"
        case similar = "相似图片"
        var id: String { rawValue }
        var label: String { rawValue.localized }
    }

    /// 相似图片的参与下限选项（图片比判重更便宜，下限可更低）
    enum SimilarMinBytesOption: CaseIterable, Identifiable {
        case kb100, mb1, mb10, all
        var bytes: Int64 {
            switch self {
            case .kb100: return 100_000
            case .mb1: return 1_048_576
            case .mb10: return 10_485_760
            case .all: return 0
            }
        }
        var label: String {
            switch self {
            case .kb100: return "≥ 100 KB"
            case .mb1: return "≥ 1 MB"
            case .mb10: return "≥ 10 MB"
            case .all: return "不限"
            }
        }
        var id: Int64 { bytes }
    }

    /// 判重最小体积选项（重复文件列表的阈值 Picker）
    enum MinBytesOption: CaseIterable, Identifiable {
        case mb1, mb10, mb100, all
        var bytes: Int64 {
            switch self {
            case .mb1: return 1_048_576
            case .mb10: return 10_485_760
            case .mb100: return 104_857_600
            case .all: return 0
            }
        }
        var label: String {
            switch self {
            case .mb1: return "≥ 1 MB"
            case .mb10: return "≥ 10 MB"
            case .mb100: return "≥ 100 MB"
            case .all: return "不限"
            }
        }
        var id: Int64 { bytes }
    }

    /// 一次删除操作的结果，供 UI 提示移入废纸篓量 / 失败项
    struct DeleteReport {
        /// 成功移入废纸篓的字节数（清空废纸篓后空间才真正释放；失败项绝不计入）
        let trashedBytes: Int64
        let trashedCount: Int
        let failedPaths: [String]
        var summary: String {
            let size = SizeFormatter.string(from: trashedBytes)
            if failedPaths.isEmpty {
                return "已移入废纸篓 %lld 个文件，共 %@（清空废纸篓后释放）"
                    .localized(Int64(trashedCount), size)
            }
            return "已移入废纸篓 %lld 个文件，共 %@（清空废纸篓后释放）；失败 %lld 个：%@"
                .localized(Int64(trashedCount), size, Int64(failedPaths.count), failedPaths.joined(separator: "、"))
        }
    }

    private let scanner = LargeFileScanner()
    private var scanTask: Task<Void, Never>?
    private var scanFlag: CancellationFlag?
    /// 扫描代次：取消/重扫后旧任务的进度与结果回调全部丢弃，避免旧的 isScanning=false 覆盖新扫描
    private var scanGeneration = 0
    /// 已完成过扫描的模式：切回已扫描模式直接展示缓存结果（即使结果为空也不反复重扫）
    private var completedModes: Set<Mode> = []

    /// 选择目录
    func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "选择要分析的空间".localized
        if panel.runModal() == .OK, let url = panel.url {
            scan(url: url)
        }
    }

    /// 用给定目录直接开始（供程序化调用/测试）：重置两种模式的结果与完成标记
    func scan(url: URL) {
        cancelScan()
        rootURL = url
        rootName = url.lastPathComponent
        largestFiles = []
        duplicateGroups = []
        duplicateIgnoredSmallFiles = 0
        similarGroups = []
        similarIgnoredSmallImages = 0
        selectedLargeFileIDs = []
        deleteReport = nil
        completedModes = []
        scannedCount = 0
        startScan()
    }

    /// 切换展示模式（Picker 必须走这里，而不是直接改 `mode`）。
    /// 切到尚未扫描过的模式时自动开扫；已扫过的模式直接展示缓存结果（空结果也不反复重扫）。
    func selectMode(_ newMode: Mode) {
        guard mode != newMode else { return }
        mode = newMode
        if !completedModes.contains(newMode), rootURL != nil {
            cancelScan()
            startScan()
        }
    }

    /// 修改判重阈值：重复文件结果随之失效（已扫过的完成标记移除）；
    /// 当前正处于重复模式时立即重扫
    func setDuplicateMinBytes(_ bytes: Int64) {
        guard bytes != duplicateMinBytes else { return }
        duplicateMinBytes = bytes
        completedModes.remove(.duplicates)
        duplicateIgnoredSmallFiles = 0
        guard mode == .duplicates, rootURL != nil else { return }
        cancelScan()
        startScan()
    }

    /// 修改相似图片参与下限：结果随之失效；当前正处于相似模式时立即重扫
    func setSimilarMinBytes(_ bytes: Int64) {
        guard bytes != similarMinBytes else { return }
        similarMinBytes = bytes
        completedModes.remove(.similar)
        similarIgnoredSmallImages = 0
        guard mode == .similar, rootURL != nil else { return }
        cancelScan()
        startScan()
    }

    // MARK: - 操作

    func toggleLargeFileSelection(_ id: UUID) {
        if selectedLargeFileIDs.contains(id) { selectedLargeFileIDs.remove(id) }
        else { selectedLargeFileIDs.insert(id) }
    }
    func selectAllLargest() {
        selectedLargeFileIDs = Set(largestFiles.map(\.id))
    }
    func clearLargeFileSelection() {
        selectedLargeFileIDs = []
    }

    var selectedLargeFiles: [LargeFileItem] {
        largestFiles.filter { selectedLargeFileIDs.contains($0.id) }
    }
    var selectedLargeBytes: Int64 {
        selectedLargeFiles.reduce(0) { $0 + $1.size }
    }

    /// 在 Finder 中定位（只读动作，不删不改）
    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// 把勾选的大文件移到废纸篓（可恢复）；成功删除的从列表移除，失败的留在列表供重试
    func trashSelectedLargeFiles() {
        let targets = selectedLargeFiles
        guard !targets.isEmpty, !isDeleting else { return }
        performTrash(files: targets) { [weak self] trashedIDs in
            guard let self else { return }
            self.largestFiles.removeAll { trashedIDs.contains($0.id) }
            self.selectedLargeFileIDs = self.selectedLargeFileIDs.intersection(Set(self.largestFiles.map(\.id)))
        }
    }

    /// 清理某重复组的多余副本——保留「建议保留」的一份（DuplicateKeepAdvisor：规范位置 > 最新 > 无副本标记），
    /// 其余移入废纸篓；删除失败者留在组里
    func cleanupDuplicateGroup(_ groupID: UUID) {
        guard let group = duplicateGroups.first(where: { $0.id == groupID }),
              group.files.count >= 2, !isDeleting else { return }
        let keep = DuplicateKeepAdvisor.recommendedKeep(in: group.files) ?? group.files[0]
        let toTrash = group.files.filter { $0.id != keep.id }
        performTrash(files: toTrash) { [weak self] trashedIDs in
            guard let self else { return }
            let remaining = group.files.filter { $0.id != keep.id && !trashedIDs.contains($0.id) }
            let merged = DuplicateGroup(size: group.size, files: [keep] + remaining)
            if merged.files.count >= 2, let idx = self.duplicateGroups.firstIndex(where: { $0.id == groupID }) {
                self.duplicateGroups[idx] = merged
            } else {
                self.duplicateGroups.removeAll { $0.id == groupID }
            }
        }
    }

    /// 清理某相似图片组的多余副本——保留建议项（SimilarImageKeepAdvisor：像素最多 > 文件最大 > 路径字典序），
    /// 其余移入废纸篓；失败者留在组里
    func cleanupSimilarGroup(_ groupID: UUID) {
        guard let group = similarGroups.first(where: { $0.id == groupID }),
              group.images.count >= 2, !isDeleting else { return }
        let keep = group.images.first(where: { $0.id == group.suggestedKeepID }) ?? group.images[0]
        let toTrash = group.images.filter { $0.id != keep.id }
        // performTrash 以 LargeFileItem.id 回报；建立 LargeFileItem.id → SimilarImageItem.id 映射
        let pairs: [(large: LargeFileItem, similarID: UUID)] = toTrash.map {
            (LargeFileItem(url: $0.url, size: $0.size), $0.id)
        }
        performTrash(files: pairs.map { $0.large }) { [weak self] trashedIDs in
            guard let self else { return }
            let trashedSimilarIDs = Set(pairs.filter { trashedIDs.contains($0.large.id) }.map { $0.similarID })
            let remaining = group.images.filter { $0.id != keep.id && !trashedSimilarIDs.contains($0.id) }
            let merged = SimilarImageGroup(images: [keep] + remaining, suggestedKeepID: keep.id)
            if merged.images.count >= 2, let idx = self.similarGroups.firstIndex(where: { $0.id == groupID }) {
                self.similarGroups[idx] = merged
            } else {
                self.similarGroups.removeAll { $0.id == groupID }
            }
        }
    }

    /// 执行移到废纸篓；onComplete 在主线程回调，入参为已成功移除的 id 集合
    private func performTrash(
        files: [LargeFileItem],
        onComplete: @escaping @MainActor (_ trashedIDs: Set<UUID>) -> Void
    ) {
        isDeleting = true
        deleteReport = nil
        let urls = files.map(\.url)
        Task {
            let result = await Self.trashFiles(urls: urls)
            let trashedIDs = Set(files.filter { result.trashed.contains($0.url) }.map(\.id))
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isDeleting = false
                self.deleteReport = DeleteReport(
                    trashedBytes: result.trashedBytes,
                    trashedCount: result.trashed.count,
                    failedPaths: result.failedPaths
                )
                onComplete(trashedIDs)
            }
        }
    }

    /// 把一批文件移到废纸篓（后台执行）；全部走废纸篓、单条失败不中断。
    /// 字节数只在 trashItem 成功后才累加，失败项绝不计入释放量。
    private nonisolated static func trashFiles(urls: [URL]) async -> (trashed: [URL], failedPaths: [String], trashedBytes: Int64) {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var trashed: [URL] = []
            var failed: [String] = []
            var trashedBytes: Int64 = 0
            for url in urls {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
                do {
                    try fm.trashItem(at: url, resultingItemURL: nil)
                    trashed.append(url)
                    trashedBytes += size
                } catch {
                    failed.append(url.path)
                }
            }
            return (trashed, failed, trashedBytes)
        }.value
    }

    private func startScan() {
        guard let url = rootURL else { return }
        scanTask?.cancel()
        scanFlag?.cancel()
        scanGeneration += 1
        let generation = scanGeneration
        let flag = CancellationFlag()
        scanFlag = flag
        let targetMode = mode
        let minBytes = duplicateMinBytes
        scannedCount = 0

        scanTask = Task { [weak self] in
            guard let self else { return }
            guard self.scanGeneration == generation else { return }
            self.isScanning = true
            switch targetMode {
            case .largest:
                let items = await self.scanner.scanLargeFiles(
                    at: url,
                    limit: 50,
                    isCancelled: { flag.isCancelled },
                    onProgress: { [weak self] processed in
                        Task { @MainActor [weak self] in
                            guard let self, self.scanGeneration == generation else { return }
                            self.scannedCount = processed
                        }
                    }
                )
                await MainActor.run { [weak self] in
                    guard let self, self.scanGeneration == generation, !flag.isCancelled else { return }
                    self.largestFiles = items
                    self.selectedLargeFileIDs = []
                    self.completedModes.insert(targetMode)
                    self.isScanning = false
                }
            case .duplicates:
                let result = await self.scanner.scanDuplicates(
                    at: url,
                    minBytes: minBytes,
                    isCancelled: { flag.isCancelled },
                    onProgress: { [weak self] processed in
                        Task { @MainActor [weak self] in
                            guard let self, self.scanGeneration == generation else { return }
                            self.scannedCount = processed
                        }
                    }
                )
                await MainActor.run { [weak self] in
                    guard let self, self.scanGeneration == generation, !flag.isCancelled else { return }
                    self.duplicateGroups = result.groups
                    self.duplicateIgnoredSmallFiles = result.ignoredSmallFiles
                    self.completedModes.insert(targetMode)
                    self.isScanning = false
                }
            case .similar:
                let similarMinBytes = self.similarMinBytes
                let items = await SimilarImageScanner.scanSimilarImages(
                    at: url,
                    minBytes: similarMinBytes,
                    isCancelled: { flag.isCancelled },
                    onProgress: { [weak self] processed in
                        Task { @MainActor [weak self] in
                            guard let self, self.scanGeneration == generation else { return }
                            self.scannedCount = processed
                        }
                    }
                )
                await MainActor.run { [weak self] in
                    guard let self, self.scanGeneration == generation, !flag.isCancelled else { return }
                    self.similarGroups = items.groups
                    self.similarIgnoredSmallImages = items.ignoredSmallImages
                    self.completedModes.insert(targetMode)
                    self.isScanning = false
                }
            }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanFlag?.cancel()
        // 递增代次：旧任务的迟到完成回调（含取消分支）不得再写 isScanning / 结果数组
        scanGeneration += 1
        isScanning = false
    }
}
