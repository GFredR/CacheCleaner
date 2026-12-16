import Foundation

/// 根据 bundle id 反查 App 显示名（如 com.tencent.xinWeChat → 微信）。
///
/// 旧实现按 bundle id 逐个遍历 `/Applications`、逐个 App 读 Info.plist，且未命中的 bundle id
/// 不缓存 —— 扫描几十上百个缓存目录时会造成 O(缓存项 × App 数) 次磁盘读取。
/// 现在首次调用时一次性建立「bundle id → 显示名」全表并缓存（含未命中列表，后续 O(1) 查询）。
enum AppNameMapper {

    private static var nameMap: [String: String]?
    /// 后台扫描任务会并发查询，加锁防数据竞争
    private static let cacheLock = NSLock()

    static func displayName(forBundleID bundleID: String) -> String? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if nameMap == nil {
            nameMap = buildMap()
        }
        return nameMap?[bundleID]
    }

    /// 枚举常见 App 目录一次，读取每个 App 的 Info.plist 建表
    private static func buildMap() -> [String: String] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        let searchDirs = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Library/CoreServices/Applications"),
            home.appendingPathComponent("Applications")
        ]

        var map: [String: String] = [:]
        for dir in searchDirs {
            guard let apps = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for app in apps where app.pathExtension == "app" {
                let plistURL = app.appendingPathComponent("Contents/Info.plist")
                guard let data = try? Data(contentsOf: plistURL),
                      let plist = try? PropertyListSerialization.propertyList(
                        from: data, options: [], format: nil
                      ) as? [String: Any],
                      let bid = plist["CFBundleIdentifier"] as? String,
                      map[bid] == nil
                else { continue }

                let name = (plist["CFBundleDisplayName"] as? String)
                    ?? (plist["CFBundleName"] as? String)
                    ?? app.deletingPathExtension().lastPathComponent
                map[bid] = name
            }
        }
        return map
    }
}
