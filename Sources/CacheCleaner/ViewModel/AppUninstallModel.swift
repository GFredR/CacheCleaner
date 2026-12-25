import Foundation
import Combine

/// 「应用卸载」视图模型：扫描已安装 App 与残留条目；卸载 / 清理一律移入废纸篓（强制）。
@MainActor
final class AppUninstallModel: ObservableObject {

    enum Mode: String, CaseIterable, Identifiable {
        case installed = "已安装"
        case orphans = "残留"
        var id: String { rawValue }
        var label: String { rawValue.localized }
    }

    @Published var mode: Mode = .installed
    /// 已安装 App（按总占用降序）。仅模型自身与测试写回，UI 不要直接改
    @Published var apps: [InstalledAppInfo] = []
    /// 残留条目（按大小降序）。仅模型自身与测试写回，UI 不要直接改
    @Published var orphans: [AppRelatedItem] = []
    @Published private(set) var isScanning = false
    @Published private(set) var scannedCount = 0
    @Published private(set) var scanTotal = 0
    /// 勾选的关联项 id（谨慎项默认不勾选，需手动勾）
    @Published var selectedRelatedIDs: Set<UUID> = []
    /// 勾选的残留条目 id（谨慎项默认不勾选）
    @Published var selectedOrphanIDs: Set<UUID> = []
    @Published private(set) var isWorking = false
    @Published var report: UninstallReport?

    struct UninstallReport {
        let trashedBytes: Int64
        let trashedCount: Int
        let skippedCount: Int
        let failedPaths: [String]

        var summary: String {
            var text = "已移入废纸篓 %lld 项，共 %@（清空废纸篓后释放）"
                .localized(Int64(trashedCount), SizeFormatter.string(from: trashedBytes))
            if skippedCount > 0 {
                text += "；%lld 项被白名单跳过".localized(Int64(skippedCount))
            }
            if !failedPaths.isEmpty {
                text += "；失败 %lld 项：%@".localized(Int64(failedPaths.count), failedPaths.joined(separator: "、"))
            }
            return text
        }
    }

    private var scanGeneration = 0
    private var scanFlag: CancellationFlag?

    // MARK: - 扫描

    func startScan() {
        guard !isScanning else { return }
        scanGeneration += 1
        let generation = scanGeneration
        let flag = CancellationFlag()
        scanFlag = flag
        isScanning = true
        scannedCount = 0
        scanTotal = 0

        Task { [weak self] in
            guard let self else { return }
            let result = await Task.detached(priority: .userInitiated) {
                await AppUninstallScanner.scanAll(isCancelled: { flag.isCancelled }) { done, total in
                    Task { @MainActor [weak self] in
                        guard let self, self.scanGeneration == generation else { return }
                        self.scannedCount = done
                        self.scanTotal = total
                    }
                }
            }.value

            // 代次不匹配 = 已有更新的扫描，旧任务不得写回
            guard self.scanGeneration == generation, !flag.isCancelled else { return }
            self.apps = result.apps.sorted { $0.totalSize > $1.totalSize }
            self.orphans = result.orphans.sorted { $0.size > $1.size }
            // 默认勾选：全部安全项；谨慎项必须手动勾选
            self.selectedRelatedIDs = Set(self.apps.flatMap { $0.relatedItems.filter { !$0.isCautious }.map(\.id) })
            self.selectedOrphanIDs = Set(self.orphans.filter { !$0.isCautious }.map(\.id))
            self.isScanning = false
        }
    }

    func cancelScan() {
        scanFlag?.cancel()
        scanGeneration += 1
        isScanning = false
    }

    // MARK: - 勾选

    func toggleRelated(_ id: UUID) {
        if selectedRelatedIDs.contains(id) { selectedRelatedIDs.remove(id) }
        else { selectedRelatedIDs.insert(id) }
    }

    func toggleOrphan(_ id: UUID) {
        if selectedOrphanIDs.contains(id) { selectedOrphanIDs.remove(id) }
        else { selectedOrphanIDs.insert(id) }
    }

    func selectedRelatedItems(for app: InstalledAppInfo) -> [AppRelatedItem] {
        app.relatedItems.filter { selectedRelatedIDs.contains($0.id) }
    }

    var selectedOrphans: [AppRelatedItem] {
        orphans.filter { selectedOrphanIDs.contains($0.id) }
    }

    var selectedOrphanBytes: Int64 {
        selectedOrphans.reduce(0) { $0 + $1.size }
    }

    // MARK: - 卸载与清理

    /// 卸载：App 本体（必含）+ 勾选的关联项 → 全部移入废纸篓。
    /// App 本体成功后从列表移除，残留列表中同路径项同步移除；本体失败则保留行并更新关联项。
    func uninstall(app: InstalledAppInfo) {
        guard !isWorking, !isScanning else { return }
        let related = app.relatedItems.filter { selectedRelatedIDs.contains($0.id) }
        var items: [(url: URL, size: Int64)] = [(app.appURL, app.bundleSize)]
        items.append(contentsOf: related.map { ($0.url, $0.size) })
        performTrash(items: items) { [weak self] _, trashedURLs in
            guard let self else { return }
            if trashedURLs.contains(app.appURL) {
                self.apps.removeAll { $0.id == app.id }
                let removedPaths = Set(related.map { $0.url.standardizedFileURL.path })
                self.orphans.removeAll { removedPaths.contains($0.url.standardizedFileURL.path) }
                self.selectedRelatedIDs.subtract(related.map(\.id))
            } else if let idx = self.apps.firstIndex(where: { $0.id == app.id }) {
                // App 本体失败/被白名单跳过：保留行，只移除已成功清理的关联项
                self.apps[idx].relatedItems.removeAll { trashedURLs.contains($0.url) }
            }
        }
    }

    /// 清理勾选的残留条目（一律移入废纸篓）
    func cleanSelectedOrphans() {
        let targets = selectedOrphans
        guard !targets.isEmpty, !isWorking, !isScanning else { return }
        performTrash(items: targets.map { ($0.url, $0.size) }) { [weak self] _, trashedURLs in
            guard let self else { return }
            self.orphans.removeAll { trashedURLs.contains($0.url) }
            self.selectedOrphanIDs.subtract(targets.map(\.id))
        }
    }

    /// 统一执行：后台移入废纸篓 + 报告 + 写清理历史；onComplete 在主线程回调
    private func performTrash(
        items: [(url: URL, size: Int64)],
        completion: @escaping @MainActor (AppUninstallService.Result, Set<URL>) -> Void
    ) {
        isWorking = true
        report = nil
        Task { [weak self] in
            guard let self else { return }
            let result = await Task.detached(priority: .userInitiated) {
                AppUninstallService.trash(items: items, whitelist: Set(WhitelistStore.paths()))
            }.value

            self.isWorking = false
            self.report = UninstallReport(
                trashedBytes: result.trashedBytes,
                trashedCount: result.trashedCount,
                skippedCount: result.skippedCount,
                failedPaths: result.failedPaths
            )
            // 写入清理历史（应用卸载永远走废纸篓）
            if result.trashedBytes > 0 {
                CleanHistoryStore.add(CleanHistoryEntry(
                    source: .appUninstall,
                    useTrash: true,
                    freedBytes: 0,
                    trashedBytes: result.trashedBytes,
                    deletedCount: result.trashedCount,
                    failedCount: result.failedPaths.count,
                    skippedCount: result.skippedCount
                ))
            }
            completion(result, Set(result.trashedURLs))
        }
    }
}
