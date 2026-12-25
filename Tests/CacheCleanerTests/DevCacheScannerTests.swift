import XCTest
@testable import CacheCleanerCore

/// 开发者缓存规则表的禁区与一致性测试。
///
/// 这张表是「删用户磁盘上东西」的规则清单，写错一条就是不可恢复的损失，
/// 所以禁区用测试钉死，不靠自觉：
/// - 上架存档 / 模拟器数据 / AVD 定义 / 项目与 App 数据绝不入表
/// - 不与 CacheScanner 内置扫描重复（DerivedData 已收录）
/// - 重建耗时的 DeviceSupport 类必须标 cautious（不参与一键勾选）
/// - 表内路径不重复、不越出主目录
final class DevCacheScannerTests: XCTestCase {

    private var paths: [String] { DevCacheScanner.rules.map { $0.relativePath } }

    // MARK: - 禁区：用户资产与重复条目

    /// 这些目录是「删了丢真东西」或「重复统计」的红线，任何一条都不允许出现在规则表里
    func testForbiddenPathsNeverAppear() {
        let forbidden = [
            "Library/Developer/Xcode/Archives",    // 上架存档（xcarchive），删了丢构建记录
            "Library/Developer/Xcode/DerivedData", // 已由 CacheScanner 内置扫描收录，再收会双份统计
            "Library/Developer/CoreSimulator",     // 模拟器设备数据（含沙盒应用数据，非缓存）
            ".android",                            // AVD 定义与调试数据
            "Library/Application Support",         // 项目 / App 数据（Mango、Telegram postbox 等）
            "Library/Containers",                  // 沙盒 App 数据（聊天记录所在）
            "Library/Mobile Documents",            // iCloud 同步数据
            "steamapps",                           // Steam 游戏本体
            ".gradle/wrapper",                     // Gradle 发行版本体，删除会触发全量重新下载
            ".gradle/daemon",                      // 运行日志虽可再生，但 daemon 目录含版本锁，不入表保持最小面
        ]
        for rule in DevCacheScanner.rules {
            for bad in forbidden {
                XCTAssertFalse(
                    rule.relativePath.hasPrefix(bad),
                    "规则表禁区被违反：\(rule.relativePath) 命中 \(bad)"
                )
            }
        }
    }

    /// Xcode/UserData 下只允许 Previews 一个子目录（UserData 其余是 IDE 配置与 inspector 数据）
    func testUserDataAllowlist() {
        for rule in DevCacheScanner.rules where rule.relativePath.hasPrefix("Library/Developer/Xcode/UserData") {
            XCTAssertEqual(
                rule.relativePath, "Library/Developer/Xcode/UserData/Previews",
                "\(rule.relativePath) 不在 UserData 允许清单里（只允许 Previews）"
            )
        }
    }

    // MARK: - DeviceSupport 必须谨慎

    /// 真机符号删除后重连设备要重新生成（首次连接明显变慢），绝不能标 safe（否则一键勾选默认带走）
    func testDeviceSupportAlwaysCautious() {
        for rule in DevCacheScanner.rules where rule.relativePath.contains("DeviceSupport") {
            XCTAssertFalse(
                rule.isSafe,
                "\(rule.relativePath) 是重建耗时条目，必须 isSafe == false"
            )
        }
    }

    /// Maven 本地仓库可能含 `mvn install` 的本地产物（无远端可重下），必须谨慎、不参与一键勾选
    func testMavenRepositoryIsCautious() {
        let maven = DevCacheScanner.rules.filter { $0.relativePath == ".m2/repository" }
        XCTAssertEqual(maven.count, 1, "规则表应有且仅有一条 .m2/repository")
        XCTAssertFalse(maven[0].isSafe, ".m2/repository 含本地产物，必须 isSafe == false（谨慎）")
    }

    // MARK: - 运行中判定（dev 缓存与 Xcode 运行状态解耦）

    /// 只有 Xcode 自己的缓存跟随 Xcode 运行状态；Gradle/Maven/uv/CocoaPods/npm 不会被标成「运行中」
    func testRunningStateOnlyFollowsXcodeForXcodeOwnedCaches() {
        let xcodeRunning = true
        let home = URL(fileURLWithPath: "/Users/test")
        func cand(_ path: String, group: String?) -> ScanCandidate {
            ScanCandidate(url: home.appendingPathComponent(path), category: .developer, bundleID: group)
        }
        // Xcode 自己的两类：dev:xcode 规则项 + DerivedData（bundleID 为 nil）
        XCTAssertTrue(CacheScanner.isCandidateInUse(
            cand("Library/Developer/Xcode/DocumentationCache", group: DevCacheScanner.xcodeGroupID),
            xcodeRunning: xcodeRunning, runningBundleIDs: ["com.apple.dt.Xcode"], nameTokens: ["xcode"]
        ))
        XCTAssertTrue(CacheScanner.isCandidateInUse(
            cand("Library/Developer/Xcode/DerivedData/App-abc", group: nil),
            xcodeRunning: xcodeRunning, runningBundleIDs: ["com.apple.dt.Xcode"], nameTokens: ["xcode"]
        ))
        // 非 Xcode 的开发者缓存：Xcode 开着也不算运行中
        for (path, group) in [
            (".gradle/caches", "dev:gradle"),
            (".m2/repository", "dev:maven"),
            (".cache/uv", "dev:uv"),
            (".cocoapods/repos/trunk", "dev:cocoapods"),
            (".npm/_cacache", "dev:npm"),
        ] {
            XCTAssertFalse(CacheScanner.isCandidateInUse(
                cand(path, group: group),
                xcodeRunning: xcodeRunning, runningBundleIDs: ["com.apple.dt.Xcode"], nameTokens: ["xcode", "studio"]
            ), "\(group) 不应因 Xcode 运行而被标为运行中")
        }
        // Xcode 未运行 → dev:xcode 也不算运行中
        XCTAssertFalse(CacheScanner.isCandidateInUse(
            cand("Library/Developer/Xcode/DocumentationCache", group: DevCacheScanner.xcodeGroupID),
            xcodeRunning: false, runningBundleIDs: [], nameTokens: []
        ))
    }

    /// 同组多条目显示名必须互不相同（目录视图靠它区分），groupID → 工具名映射必须唯一
    func testDisplayNamesDistinctAndToolNameMappingConsistent() {
        let displayNames = DevCacheScanner.rules.map { $0.displayName }
        XCTAssertEqual(displayNames.count, Set(displayNames).count, "存在重复显示名：\(displayNames)")
        for rule in DevCacheScanner.rules {
            XCTAssertEqual(
                DevCacheScanner.toolName(forGroupID: rule.groupID), rule.tool,
                "\(rule.groupID) 的工具名映射不一致"
            )
        }
        // Xcode 的 4 条缓存：同一组、4 个不同显示名
        let xcode = DevCacheScanner.rules.filter { $0.groupID == DevCacheScanner.xcodeGroupID }
        XCTAssertEqual(xcode.count, 4)
        XCTAssertEqual(Set(xcode.map { $0.displayName }).count, 4, "Xcode 组内显示名应互不相同")
    }

    // MARK: - 表一致性

    /// 同一路径出现两次会在 UI 列表里重复展示、清理时重复统计
    func testNoDuplicatePaths() {
        let all = paths
        XCTAssertEqual(all.count, Set(all).count, "规则表存在重复路径")
    }

    /// 路径必须是相对主目录的目录路径：不以 / 开头、不以 / 结尾、无 .. 逃逸、无 ~ 前缀
    func testPathFormat() {
        for p in paths {
            XCTAssertFalse(p.hasPrefix("/"), "\(p) 不能以 / 开头（相对主目录）")
            XCTAssertFalse(p.hasSuffix("/"), "\(p) 不能以 / 结尾")
            XCTAssertFalse(p.contains("~"), "\(p) 不能带 ~（discover 时统一用 home 参数展开）")
            XCTAssertFalse(p.contains(".."), "\(p) 不得包含 ..（防目录逃逸）")
        }
    }

    /// 展开后的 URL 必须仍落在主目录下（防逃逸的运行时行为验证）
    func testResolvedURLsStayInsideHome() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let standardized = home.standardizedFileURL.path + "/"
        for p in paths {
            let url = home.appendingPathComponent(p).standardizedFileURL
            XCTAssertTrue(
                url.path.hasPrefix(standardized),
                "\(url.path) 展开后越出了主目录"
            )
        }
    }

    // MARK: - discover 行为

    /// discover 只收真实存在的目录；在临时目录构造假结构验证通过/不过两侧
    func testDiscoveryOnlyReturnsExistingDirectories() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-cache-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 构造一个真实存在的 safe 目录（.gradle/caches）
        let fakeHome = tmp
        try FileManager.default.createDirectory(
            at: fakeHome.appendingPathComponent(".gradle/caches"),
            withIntermediateDirectories: true
        )

        let found = DevCacheScanner.discoverDevCaches(home: fakeHome)
        // 假 home 下只有 .gradle/caches 一个真实目录（Xcode/uv/CocoaPods/npm 等路径不存在）
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].category, .developer)
        XCTAssertEqual(found[0].bundleID, "dev:gradle")
        // 测试环境无主 bundle 词表，.localized 回落 key 本身
        XCTAssertEqual(found[0].displayName, "Gradle · 构建缓存")
        XCTAssertFalse(found[0].isCautious, "Gradle caches 是 safe 条目，不应标谨慎")
    }

    /// 文件（非目录）不得被 discover 收进来——规则表按目录内容清空设计，文件会得到 0 字节假条目
    func testDiscoverySkipsRegularFiles() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-cache-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // .npm/_cacache 在规则表里，这里故意建成普通文件（先建父目录 .npm，否则写文件本身就会失败）
        let npmDir = tmp.appendingPathComponent(".npm")
        try FileManager.default.createDirectory(at: npmDir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: npmDir.appendingPathComponent("_cacache"))

        let found = DevCacheScanner.discoverDevCaches(home: tmp)
        XCTAssertTrue(found.isEmpty, "普通文件不应被当作开发者缓存目录收录，实际: \(found.map { $0.url.path })")
    }
}
