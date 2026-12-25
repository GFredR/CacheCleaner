import Foundation

/// 应用卸载执行器：App 本体与关联数据全部移入废纸篓。
///
/// 红线：**强制走废纸篓**，不受「永久删除」开关影响——卸载关联数据可能含用户文档，
/// 可恢复是最后一道保险。白名单命中的条目跳过并计数。
enum AppUninstallService {

    struct Result {
        let trashedBytes: Int64
        let trashedCount: Int
        let skippedCount: Int
        let failedPaths: [String]
        /// 成功移入废纸篓的原始 URL（调用方据此更新列表）
        let trashedURLs: [URL]
    }

    /// 逐条目移入废纸篓；单条失败不中断。调用方需预先去重。
    /// - Parameters:
    ///   - items: (url, size) 列表；size 用于累计移入废纸篓字节数
    ///   - whitelist: 白名单（路径前缀，目录边界匹配），命中的条目跳过
    static func trash(
        items: [(url: URL, size: Int64)],
        whitelist: Set<String>,
        isCancelled: () -> Bool = { false }
    ) -> Result {
        let fm = FileManager.default
        var trashedBytes: Int64 = 0
        var trashedCount = 0
        var skippedCount = 0
        var failed: [String] = []
        var trashedURLs: [URL] = []
        for item in items {
            if isCancelled() { break }
            if CacheCleanerService.isWhitelisted(item.url, whitelist: whitelist) {
                skippedCount += 1
                continue
            }
            do {
                try fm.trashItem(at: item.url, resultingItemURL: nil)
                trashedCount += 1
                trashedBytes += max(0, item.size)
                trashedURLs.append(item.url)
            } catch {
                failed.append(item.url.path)
            }
        }
        return Result(trashedBytes: trashedBytes, trashedCount: trashedCount,
                      skippedCount: skippedCount, failedPaths: failed, trashedURLs: trashedURLs)
    }
}
