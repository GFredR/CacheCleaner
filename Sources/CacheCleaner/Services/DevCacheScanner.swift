import Foundation

/// 开发者缓存规则：一条 = 一个真实存在的可清理目录
struct DevCacheRule {
    /// 工具显示名（列表条目名 & 「按应用」分组名）
    let tool: String
    /// 归组 id（「按应用」模式下的聚合键），与其他 group 命名空间隔离
    let groupID: String
    /// 相对用户主目录的路径（POSIX 分隔，不以 / 开头）
    let relativePath: String
    /// true = 纯缓存可再生（默认可勾选）；false = 谨慎（重建耗时但可恢复，不参与「一键勾选安全项」）
    let isSafe: Bool
    /// 列表条目显示名（本地化 key）：同组内多条目用不同名字区分，不靠路径猜
    let displayName: String
    /// 说明（注释与测试可读性用）
    let note: String
}

/// 开发者缓存扫描器：只收「已知、有名有姓」的开发工具缓存路径，绝不猜、不做模糊模式匹配。
///
/// 规则来源：2026-12 家目录 655G 磁盘清理实战中逐一验证过的真实路径（DeviceSupport 17G、
/// DocumentationCache 3.2G、Previews 2.7G、Gradle/Maven/uv/CocoaPods 合计 20G+）。
///
/// 设计红线（由 DevCacheScannerTests 钉死）：
/// 1. 只收**目录**，不收文件——现有 discover/清理管线都按目录内容清空设计
/// 2. 不与 CacheScanner 内置扫描重复：`DerivedData` 已由 `discoverCandidates()` 直接收录，
///    本表再收会出现重复条目、双份统计
/// 3. 用户资产不入表：`Archives`（上架存档）、`CoreSimulator`（模拟器设备与应用数据）、
///    `.android`（AVD 定义）、`Library/Application Support`（项目数据）、`Library/Containers`（App 数据）
/// 4. 重建耗时的条目（DeviceSupport 类）必须 `isSafe == false`：可再生但重连真机要等，
///    绝不默认勾选
/// 5. 表内路径不得重复
enum DevCacheScanner {

    /// Xcode 自身缓存的归组 id。只有这一组（以及 DerivedData）的运行状态跟随 Xcode 是否在运行；
    /// 其余工具缓存（Gradle/Maven/uv/CocoaPods/npm）不能因为 Xcode 开着就标成「运行中」。
    static let xcodeGroupID = "dev:xcode"

    /// 规则表。新增工具时追加条目即可；测试会校验禁区与一致性。
    static let rules: [DevCacheRule] = [
        // MARK: Xcode
        DevCacheRule(tool: "Xcode", groupID: xcodeGroupID,
                     relativePath: "Library/Developer/Xcode/DocumentationCache", isSafe: true,
                     displayName: "Xcode · 文档缓存",
                     note: "Xcode 离线文档缓存，缺失时自动重新下载"),
        DevCacheRule(tool: "Xcode", groupID: xcodeGroupID,
                     relativePath: "Library/Developer/Xcode/UserData/Previews", isSafe: true,
                     displayName: "Xcode · 预览缓存",
                     note: "SwiftUI Preview 缓存，重新预览时自动重建"),
        DevCacheRule(tool: "Xcode", groupID: xcodeGroupID,
                     relativePath: "Library/Developer/Xcode/iOS DeviceSupport", isSafe: false,
                     displayName: "Xcode · iOS 真机符号",
                     note: "iOS 真机符号缓存；删除后重连设备需重新生成（首次连接明显变慢）"),
        DevCacheRule(tool: "Xcode", groupID: xcodeGroupID,
                     relativePath: "Library/Developer/Xcode/watchOS DeviceSupport", isSafe: false,
                     displayName: "Xcode · watchOS 真机符号",
                     note: "watchOS 真机符号缓存；同上，删除后重连 Apple Watch 需重新生成"),

        // MARK: Gradle
        DevCacheRule(tool: "Gradle", groupID: "dev:gradle",
                     relativePath: ".gradle/caches", isSafe: true,
                     displayName: "Gradle · 构建缓存",
                     note: "Gradle 构建缓存，下次构建自动重新下载（建议已配置镜像源）"),

        // MARK: Maven
        // 谨慎：仓库里不只有下载缓存，还可能有 `mvn install` 安装的本地产物（无远端可重下），
        // 删掉就得重新 build 才能恢复，因此不参与一键勾选安全项。
        DevCacheRule(tool: "Maven", groupID: "dev:maven",
                     relativePath: ".m2/repository", isSafe: false,
                     displayName: "Maven · 本地仓库",
                     note: "Maven 本地仓库：可能含 mvn install 本地产物（不可从远端恢复），需手动勾选"),

        // MARK: uv
        DevCacheRule(tool: "uv", groupID: "dev:uv",
                     relativePath: ".cache/uv", isSafe: true,
                     displayName: "uv · 包缓存",
                     note: "uv Python 包缓存，重新安装时按需下载"),

        // MARK: CocoaPods
        DevCacheRule(tool: "CocoaPods", groupID: "dev:cocoapods",
                     relativePath: ".cocoapods/repos/trunk", isSafe: true,
                     displayName: "CocoaPods · 规格库缓存",
                     note: "CocoaPods trunk 规格库，CDN 模式下按需重新拉取"),

        // MARK: npm
        DevCacheRule(tool: "npm", groupID: "dev:npm",
                     relativePath: ".npm/_cacache", isSafe: true,
                     displayName: "npm · 下载缓存",
                     note: "npm 下载缓存，重新安装时按需下载"),
    ]

    /// 展开主目录并校验存在性的目录扫描。只返回真实存在的目录。
    static func discoverDevCaches(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [ScanCandidate] {
        let fm = FileManager.default
        var candidates: [ScanCandidate] = []
        for rule in rules {
            let url = home.appendingPathComponent(rule.relativePath)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            candidates.append(ScanCandidate(
                url: url,
                category: .developer,
                bundleID: rule.groupID,
                displayName: rule.displayName.localized,
                isCautious: !rule.isSafe
            ))
        }
        return candidates
    }

    /// 「按应用」分组的组名：同 groupID 的多条目显示名不同（如 Xcode 的 4 条缓存），
    /// 组名统一回落到工具名；其余来源（bundleID 非 dev: 前缀）不命中，返回 nil
    static func toolName(forGroupID groupID: String) -> String? {
        rules.first { $0.groupID == groupID }?.tool
    }
}
