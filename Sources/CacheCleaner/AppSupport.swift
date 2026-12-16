import Foundation

/// 线程安全的取消标志：因为后台统计/删除跑在 `Task.detached` 里，
/// `Task.isCancelled` 只反映当前 task 自身、不会被父级取消传播，
/// 因此用显式标志让用户点「取消」能真正中断后台工作。
final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _cancelled
    }

    func cancel() {
        lock.lock()
        _cancelled = true
        lock.unlock()
    }

    func reset() {
        lock.lock()
        _cancelled = false
        lock.unlock()
    }
}

/// 安全相关开关的键与默认值集中定义。
/// 缓存清理页（CacheCleanerModel）和目录分析页（DirectoryAnalysisView 的 @AppStorage）
/// 必须共用同一份默认值：任何一处写死 false 都会让「默认移入废纸篓」在某个入口悄悄失效。
enum SafetyPreferences {
    static let skipRunningAppsKey = "skipRunningApps"
    static let useTrashKey = "useTrash"
    static let forceTrashForSystemKey = "forceTrashForSystem"

    /// 三个保护开关均安全优先：默认开启
    static let skipRunningAppsDefault = true
    static let useTrashDefault = true
    static let forceTrashForSystemDefault = true

    /// 按「已存储值 ?? 默认值」读取移入废纸篓开关（无副作用，供各入口复用）
    static func storedUseTrash(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: useTrashKey) as? Bool ?? useTrashDefault
    }
}

/// 运行时本地化辅助：中文原文即 key（与 SwiftUI LocalizedStringKey 查表方式一致），
/// 供 ViewModel / Model 中动态拼接的字符串按表查询，避免 `Text(String)` 绕过本地化。
extension String {
    var localized: String {
        NSLocalizedString(self, comment: "")
    }

    /// 带参数的格式化本地化：key 形如 "已选 %lld 项 · 可释放 %@"
    func localized(_ args: CVarArg...) -> String {
        String(format: NSLocalizedString(self, comment: ""), arguments: args)
    }
}

/// 白名单持久化：缓存清理页与目录分析页共用同一份（UserDefaults）。
/// 保证「用户设置的白名单」在两条删除路径下都是全局保护。
enum WhitelistStore {
    static let key = "whitelist"

    static func paths() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    /// 命中白名单（目录边界前缀匹配）
    static func isWhitelisted(_ url: URL) -> Bool {
        CacheCleanerService.isWhitelisted(url, whitelist: Set(paths()))
    }

    static func add(_ path: String) {
        var list = paths()
        guard !list.contains(path) else { return }
        list.append(path)
        UserDefaults.standard.set(list, forKey: key)
    }

    static func remove(_ path: String) {
        var list = paths()
        list.removeAll { $0 == path }
        UserDefaults.standard.set(list, forKey: key)
    }
}