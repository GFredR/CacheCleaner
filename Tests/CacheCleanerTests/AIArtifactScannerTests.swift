import XCTest
@testable import CacheCleanerCore

/// AI 产物规则表的禁区与一致性测试。
///
/// 这张表是「删用户磁盘上东西」的规则清单，写错一条就是不可恢复的损失，
/// 所以禁区用测试钉死，不靠自觉：
/// - 配置与用户资产绝不入表（.workbuddy / .ollama / .ssh / 各工具扩展配置目录）
/// - 会话记录必须标 cautious（不参与一键勾选）
/// - 表内路径不重复、不越出主目录
@MainActor
final class AIArtifactScannerTests: XCTestCase {

    private var paths: [String] { AIArtifactScanner.rules.map { $0.relativePath } }

    // MARK: - 禁区：配置与用户资产

    /// 这些目录/文件是「删了丢真东西」的红线，任何一条都不允许出现在规则表里
    func testForbiddenPathsNeverAppear() {
        let forbidden = [
            ".workbuddy",          // 当前 Agent 的记忆与 MCP 配置
            ".ollama",             // 本地模型是用户资产（误删要重新下几个 GB）
            ".ssh",                // 密钥
            ".cursor",             // Cursor 扩展与配置目录（只允许清 Application Support 下的缓存）
            ".windsurf",           // Windsurf 扩展与配置目录
            ".claude.json",        // Claude Code 全局配置
            ".claude/settings",    // 项目设置
            ".claude/agents",      // 自定义 agent 定义
            ".claude/commands",    // 自定义斜杠命令
            ".claude/skills",      // 自定义技能
            ".claude/mcp",         // MCP 配置
            ".codex/config.toml",  // Codex 配置
            ".codex/auth.json",    // Codex 凭据
            ".aider.chat.history", // 聊天历史（文件，且是用户内容）
            ".config",             // 通用配置目录，不碰
            "Application Support/Doubao/Default",       // 豆包主 Profile（含设置与站点数据）
            "Application Support/WorkBuddy/Session Storage",  // 登录态
            "Application Support/WorkBuddy/WebStorage",       // 站点存储
            "Application Support/WorkBuddy/User",             // 用户数据
        ]
        for rule in AIArtifactScanner.rules {
            for bad in forbidden {
                XCTAssertFalse(
                    rule.relativePath.hasPrefix(bad),
                    "规则表禁区被违反：\(rule.relativePath) 命中 \(bad)"
                )
            }
        }
    }

    /// AI 相关根目录（.claude/.codex/.gemini/.trae/.codebuddy/.qwen）下的条目必须来自显式允许清单，
    /// 防止将来往配置目录里随手加缓存条目
    func testAIDirEntriesWithinAllowlist() {
        let allowlist: [String: Set<String>] = [
            ".claude/": ["shell-snapshots", "statsig", "todos", "debug", "projects"],
            ".codex/": ["log", "sessions"],
            ".gemini/": ["tmp"],
            ".trae/": ["chat"],
            ".codebuddy/": ["logs", "diagnostics"],
            ".qwen/": ["tmp"],
        ]
        for rule in AIArtifactScanner.rules {
            for (prefix, allowed) in allowlist where rule.relativePath.hasPrefix(prefix) {
                let remainder = String(rule.relativePath.dropFirst(prefix.count))
                XCTAssertTrue(
                    allowed.contains(remainder),
                    "\(rule.relativePath) 不在允许清单里（允许：\(allowed.sorted())）"
                )
            }
        }
    }

    // MARK: - 会话记录必须谨慎

    /// 对话/会话历史删了就丢，绝不能标成 safe（否则一键勾选会默认带走）
    func testSessionHistoryAlwaysCautious() {
        let sessionPatterns = ["projects", "sessions", "history", "chat"]
        for rule in AIArtifactScanner.rules {
            let lastComponent = rule.relativePath.split(separator: "/").last.map(String.init) ?? ""
            if sessionPatterns.contains(lastComponent) {
                XCTAssertFalse(
                    rule.isSafe,
                    "\(rule.relativePath) 是会话记录，必须 isSafe == false"
                )
            }
        }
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

    /// discover 只收真实存在的目录；在临时目录构造假结构验证通过/不过两侧
    func testDiscoveryOnlyReturnsExistingDirectories() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-artifact-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 构造一个真实存在的 safe 目录（.claude/statsig）
        let fakeHome = tmp
        try FileManager.default.createDirectory(
            at: fakeHome.appendingPathComponent(".claude/statsig"),
            withIntermediateDirectories: true
        )

        let found = AIArtifactScanner.discoverAIArtifacts(home: fakeHome)
        // 假 home 下只有 statsig 一个真实目录（Claude 桌面版/Cursor 等 Library 路径不存在）
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].category, .ai)
        XCTAssertEqual(found[0].displayName, "Claude Code")
        XCTAssertEqual(found[0].bundleID, "ai:claude-code")
        XCTAssertFalse(found[0].isCautious, "statsig 是 safe 条目，不应标谨慎")
    }

    /// 文件（非目录）不得被 discover 收进来——规则表按目录内容清空设计，文件会得到 0 字节假条目
    func testDiscoverySkipsRegularFiles() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-artifact-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // .aider.tags.cache.v3 在规则表里，这里故意建成普通文件
        try Data("x".utf8).write(to: tmp.appendingPathComponent(".aider.tags.cache.v3"))

        let found = AIArtifactScanner.discoverAIArtifacts(home: tmp)
        XCTAssertTrue(found.isEmpty, "普通文件不应被当作 AI 产物目录收录，实际: \(found.map { $0.url.path })")
    }

    // MARK: - 一键勾选排除谨慎项

    /// selectAllSafe 不得带上 cautious 条目——这是防止对话记录被一键清掉的关键行为
    func testSelectAllSafeExcludesCautious() {
        let model = CacheCleanerModel()
        let safeItem = CacheItem(url: URL(fileURLWithPath: "/tmp/safe"),
                                 name: "safe", category: .ai)
        let cautiousItem = CacheItem(url: URL(fileURLWithPath: "/tmp/session"),
                                     name: "session", category: .ai, isCautious: true)
        model.items = [safeItem, cautiousItem]
        model.selectAllSafe()
        XCTAssertTrue(model.selectedIDs.contains(safeItem.id), "safe 项应被勾选")
        XCTAssertFalse(model.selectedIDs.contains(cautiousItem.id),
                       "谨慎项（会话记录）绝不能被一键勾选")
    }

    /// 手动全选（用户主动承担风险）仍然包含谨慎项
    func testSelectAllIncludesCautious() {
        let model = CacheCleanerModel()
        let cautiousItem = CacheItem(url: URL(fileURLWithPath: "/tmp/session"),
                                     name: "session", category: .ai, isCautious: true)
        model.items = [cautiousItem]
        model.selectAll()
        XCTAssertTrue(model.selectedIDs.contains(cautiousItem.id))
    }
}
