import Foundation
import Combine

/// 「启动项」视图模型：扫描三类 launchd 域；移除一律把 .plist 移入废纸篓（强制，不受开关影响）。
/// 默认只勾选失效项（plist 损坏 / 程序已不存在）；正常启动项改变应用行为，必须用户手动勾选。
@MainActor
final class StartupItemModel: ObservableObject {

    @Published var items: [StartupItem] = []
    /// 被红线排除的系统项数量（仅计数）
    @Published private(set) var systemCount = 0
    @Published private(set) var isScanning = false
    /// 勾选的启动项 id（默认 = 全部失效项）
    @Published var selectedIDs: Set<UUID> = []
    @Published private(set) var isWorking = false
    @Published var report: RemoveReport?

    struct RemoveReport {
        let trashedCount: Int
        let skippedCount: Int
        let failedPaths: [String]

        var summary: String {
            var text = "已移入废纸篓 %lld 个启动项，重启或注销后彻底生效".localized(Int64(trashedCount))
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

        Task { [weak self] in
            guard let self else { return }
            let result = await Task.detached(priority: .userInitiated) {
                StartupItemScanner.scanAll(isCancelled: { flag.isCancelled })
            }.value

            // 代次不匹配 = 已有更新的扫描，旧任务不得写回
            guard self.scanGeneration == generation, !flag.isCancelled else { return }
            self.items = result.items
            self.systemCount = result.systemCount
            // 默认只勾选失效项；正常项改变应用行为，须用户手动勾选
            self.selectedIDs = Set(result.items.filter { $0.isBroken }.map(\.id))
            self.isScanning = false
        }
    }

    func cancelScan() {
        scanFlag?.cancel()
        scanGeneration += 1
        isScanning = false
    }

    // MARK: - 勾选

    func toggle(_ id: UUID) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) }
        else { selectedIDs.insert(id) }
    }

    var selectedItems: [StartupItem] {
        items.filter { selectedIDs.contains($0.id) }
    }

    var selectedBrokenCount: Int {
        selectedItems.filter { $0.isBroken }.count
    }

    // MARK: - 移除

    /// 移除勾选的启动项：.plist 逐个移入废纸篓（强制），单条失败不中断；成功项从列表移除。
    func removeSelected() {
        let targets = selectedItems
        guard !targets.isEmpty, !isWorking, !isScanning else { return }
        isWorking = true
        report = nil
        Task { [weak self] in
            guard let self else { return }
            let entries = targets.map { ($0.plistURL, AppUninstallScanner.itemSize(at: $0.plistURL)) }
            let result = await Task.detached(priority: .userInitiated) {
                AppUninstallService.trash(items: entries, whitelist: Set(WhitelistStore.paths()))
            }.value

            self.isWorking = false
            self.report = RemoveReport(
                trashedCount: result.trashedCount,
                skippedCount: result.skippedCount,
                failedPaths: result.failedPaths
            )
            // 成功移入废纸篓的从列表移除；失败/跳过保留
            let trashed = Set(result.trashedURLs.map { $0.standardizedFileURL.path })
            self.items.removeAll { trashed.contains($0.plistURL.standardizedFileURL.path) }
            self.selectedIDs.subtract(targets.map(\.id))
            // 写入清理历史（启动项永远走废纸篓；deletedCount 记移除条数）
            if result.trashedCount > 0 {
                CleanHistoryStore.add(CleanHistoryEntry(
                    source: .startupItems,
                    useTrash: true,
                    freedBytes: 0,
                    trashedBytes: result.trashedBytes,
                    deletedCount: result.trashedCount,
                    failedCount: result.failedPaths.count,
                    skippedCount: result.skippedCount
                ))
            }
        }
    }
}
