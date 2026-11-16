import Foundation

/// AI 工具遗留产物规则：一条 = 一个真实存在的可清理目录
struct AIArtifactRule {
    /// 工具显示名（列表条目名 & 「按应用」分组名）
    let tool: String
    /// 归组 id（「按应用」模式下的聚合键），与真实 bundle id 命名空间隔离
    let groupID: String
    /// 相对用户主目录的路径（POSIX 分隔，不以 / 开头）
    let relativePath: String
    /// true = 纯缓存/可再生（默认可勾选）；false = 谨慎（会话记录等，删后不可恢复，不参与一键勾选）
    let isSafe: Bool
    /// 说明（注释与测试可读性用）
    let note: String
}

/// AI 产物扫描器：只收「已知、有名有姓」的 AI 工具路径，绝不猜、不做模糊模式匹配。
///
/// 设计红线（由 AIArtifactScannerTests 钉死）：
/// 1. 只收**目录**，不收文件——现有的 discoverCandidates/清理管线都按目录内容清空设计
/// 2. 配置与用户资产一律不入表：`.claude.json`、`.claude/settings*`、`~/.workbuddy`、
///    `~/.ollama/models`、`~/.cursor`（扩展目录整体）、`.ssh`、各工具的 MCP 配置
/// 3. 会话记录类（对话历史）必须 `isSafe == false`：删了就丢，绝不默认勾选
/// 4. 表内路径不得重复
enum AIArtifactScanner {

    /// 规则表。新增工具时追加条目即可；测试会校验禁区与一致性。
    static let rules: [AIArtifactRule] = [
        // MARK: Claude Code（CLI）
        AIArtifactRule(tool: "Claude Code", groupID: "ai:claude-code",
                       relativePath: ".claude/shell-snapshots", isSafe: true,
                       note: "每次会话生成的 shell 快照，持续累积"),
        AIArtifactRule(tool: "Claude Code", groupID: "ai:claude-code",
                       relativePath: ".claude/statsig", isSafe: true,
                       note: "遥测与实验配置缓存"),
        AIArtifactRule(tool: "Claude Code", groupID: "ai:claude-code",
                       relativePath: ".claude/todos", isSafe: true,
                       note: "会话待办缓存"),
        AIArtifactRule(tool: "Claude Code", groupID: "ai:claude-code",
                       relativePath: ".claude/debug", isSafe: true,
                       note: "调试日志"),
        AIArtifactRule(tool: "Claude Code", groupID: "ai:claude-code",
                       relativePath: ".claude/projects", isSafe: false,
                       note: "对话历史记录（jsonl），删除后不可恢复"),

        // MARK: Claude 桌面版
        AIArtifactRule(tool: "Claude 桌面版", groupID: "ai:claude-desktop",
                       relativePath: "Library/Application Support/Claude/Cache", isSafe: true,
                       note: "Electron 网络缓存"),
        AIArtifactRule(tool: "Claude 桌面版", groupID: "ai:claude-desktop",
                       relativePath: "Library/Application Support/Claude/Code Cache", isSafe: true,
                       note: "V8 脚本缓存"),
        AIArtifactRule(tool: "Claude 桌面版", groupID: "ai:claude-desktop",
                       relativePath: "Library/Application Support/Claude/GPUCache", isSafe: true,
                       note: "GPU 着色缓存"),
        AIArtifactRule(tool: "Claude 桌面版", groupID: "ai:claude-desktop",
                       relativePath: "Library/Application Support/Claude/Service Worker/CacheStorage", isSafe: true,
                       note: "Service Worker 缓存"),

        // MARK: Cursor（VS Code 内核，缓存目录结构相同）
        AIArtifactRule(tool: "Cursor", groupID: "ai:cursor",
                       relativePath: "Library/Application Support/Cursor/Cache", isSafe: true,
                       note: "Electron 网络缓存"),
        AIArtifactRule(tool: "Cursor", groupID: "ai:cursor",
                       relativePath: "Library/Application Support/Cursor/CachedData", isSafe: true,
                       note: "V8 数据缓存"),
        AIArtifactRule(tool: "Cursor", groupID: "ai:cursor",
                       relativePath: "Library/Application Support/Cursor/Code Cache", isSafe: true,
                       note: "脚本缓存"),
        AIArtifactRule(tool: "Cursor", groupID: "ai:cursor",
                       relativePath: "Library/Application Support/Cursor/GPUCache", isSafe: true,
                       note: "GPU 着色缓存"),
        AIArtifactRule(tool: "Cursor", groupID: "ai:cursor",
                       relativePath: "Library/Application Support/Cursor/CachedExtensionVSIXs", isSafe: true,
                       note: "扩展安装包缓存（扩展本体在 ~/.cursor，不动）"),
        AIArtifactRule(tool: "Cursor", groupID: "ai:cursor",
                       relativePath: "Library/Application Support/Cursor/logs", isSafe: true,
                       note: "运行日志"),
        AIArtifactRule(tool: "Cursor", groupID: "ai:cursor",
                       relativePath: "Library/Application Support/Cursor/Service Worker/CacheStorage", isSafe: true,
                       note: "Service Worker 缓存"),

        // MARK: Windsurf
        AIArtifactRule(tool: "Windsurf", groupID: "ai:windsurf",
                       relativePath: "Library/Application Support/Windsurf/Cache", isSafe: true,
                       note: "Electron 网络缓存"),
        AIArtifactRule(tool: "Windsurf", groupID: "ai:windsurf",
                       relativePath: "Library/Application Support/Windsurf/CachedData", isSafe: true,
                       note: "V8 数据缓存"),
        AIArtifactRule(tool: "Windsurf", groupID: "ai:windsurf",
                       relativePath: "Library/Application Support/Windsurf/Code Cache", isSafe: true,
                       note: "脚本缓存"),
        AIArtifactRule(tool: "Windsurf", groupID: "ai:windsurf",
                       relativePath: "Library/Application Support/Windsurf/GPUCache", isSafe: true,
                       note: "GPU 着色缓存"),
        AIArtifactRule(tool: "Windsurf", groupID: "ai:windsurf",
                       relativePath: "Library/Application Support/Windsurf/CachedExtensionVSIXs", isSafe: true,
                       note: "扩展安装包缓存（扩展本体在 ~/.windsurf，不动）"),
        AIArtifactRule(tool: "Windsurf", groupID: "ai:windsurf",
                       relativePath: "Library/Application Support/Windsurf/logs", isSafe: true,
                       note: "运行日志"),
        AIArtifactRule(tool: "Windsurf", groupID: "ai:windsurf",
                       relativePath: "Library/Application Support/Windsurf/Service Worker/CacheStorage", isSafe: true,
                       note: "Service Worker 缓存"),

        // MARK: Trae
        AIArtifactRule(tool: "Trae", groupID: "ai:trae",
                       relativePath: "Library/Application Support/Trae/Cache", isSafe: true,
                       note: "Electron 网络缓存"),
        AIArtifactRule(tool: "Trae", groupID: "ai:trae",
                       relativePath: "Library/Application Support/Trae/CachedData", isSafe: true,
                       note: "V8 数据缓存"),
        AIArtifactRule(tool: "Trae", groupID: "ai:trae",
                       relativePath: "Library/Application Support/Trae/Code Cache", isSafe: true,
                       note: "脚本缓存"),
        AIArtifactRule(tool: "Trae", groupID: "ai:trae",
                       relativePath: "Library/Application Support/Trae/GPUCache", isSafe: true,
                       note: "GPU 着色缓存"),
        AIArtifactRule(tool: "Trae", groupID: "ai:trae",
                       relativePath: "Library/Application Support/Trae/CachedExtensionVSIXs", isSafe: true,
                       note: "扩展安装包缓存（扩展本体在 ~/.trae，不动）"),
        AIArtifactRule(tool: "Trae", groupID: "ai:trae",
                       relativePath: "Library/Application Support/Trae/logs", isSafe: true,
                       note: "运行日志"),
        AIArtifactRule(tool: "Trae", groupID: "ai:trae",
                       relativePath: "Library/Application Support/Trae/Service Worker/CacheStorage", isSafe: true,
                       note: "Service Worker 缓存"),

        // MARK: Codex CLI
        AIArtifactRule(tool: "Codex CLI", groupID: "ai:codex",
                       relativePath: ".codex/log", isSafe: true,
                       note: "运行日志"),
        AIArtifactRule(tool: "Codex CLI", groupID: "ai:codex",
                       relativePath: ".codex/sessions", isSafe: false,
                       note: "会话记录，删除后不可恢复"),

        // MARK: Gemini CLI
        AIArtifactRule(tool: "Gemini CLI", groupID: "ai:gemini-cli",
                       relativePath: ".gemini/tmp", isSafe: true,
                       note: "临时文件"),

        // MARK: Aider
        AIArtifactRule(tool: "Aider", groupID: "ai:aider",
                       relativePath: ".aider.tags.cache.v3", isSafe: true,
                       note: "代码标签缓存，重建自动生成"),

        // MARK: Trae（CLI / IDE 会话目录，IDE 缓存见上方 Application Support 条目）
        AIArtifactRule(tool: "Trae", groupID: "ai:trae",
                       relativePath: ".trae/chat", isSafe: false,
                       note: "对话记录，删除后不可恢复"),

        // MARK: WorkBuddy（Electron 桌面版缓存；~/.workbuddy 是配置与记忆，列为禁区永不清理）
        AIArtifactRule(tool: "WorkBuddy", groupID: "ai:workbuddy",
                       relativePath: "Library/Application Support/WorkBuddy/Cache", isSafe: true,
                       note: "Electron 网络缓存"),
        AIArtifactRule(tool: "WorkBuddy", groupID: "ai:workbuddy",
                       relativePath: "Library/Application Support/WorkBuddy/CachedData", isSafe: true,
                       note: "V8 数据缓存"),
        AIArtifactRule(tool: "WorkBuddy", groupID: "ai:workbuddy",
                       relativePath: "Library/Application Support/WorkBuddy/GPUCache", isSafe: true,
                       note: "GPU 着色缓存"),
        AIArtifactRule(tool: "WorkBuddy", groupID: "ai:workbuddy",
                       relativePath: "Library/Application Support/WorkBuddy/DawnGraphiteCache", isSafe: true,
                       note: "Dawn 图形缓存"),
        AIArtifactRule(tool: "WorkBuddy", groupID: "ai:workbuddy",
                       relativePath: "Library/Application Support/WorkBuddy/Service Worker/ScriptCache", isSafe: true,
                       note: "Service Worker 脚本缓存"),
        AIArtifactRule(tool: "WorkBuddy", groupID: "ai:workbuddy",
                       relativePath: "Library/Application Support/WorkBuddy/CrashReport", isSafe: true,
                       note: "崩溃报告（含待上传转储，上传失败也不影响使用）"),

        // MARK: 豆包桌面版（Chromium 内核；~/Library/Caches/Doubao 已被「应用」分类扫描覆盖，不重复收录）
        AIArtifactRule(tool: "豆包", groupID: "ai:doubao",
                       relativePath: "Library/Application Support/Doubao/GrShaderCache", isSafe: true,
                       note: "GPU 着色缓存（Chromium，常积累上千个分片）"),
        AIArtifactRule(tool: "豆包", groupID: "ai:doubao",
                       relativePath: "Library/Application Support/Doubao/ShaderCache", isSafe: true,
                       note: "着色器缓存，重建自动生成"),
        AIArtifactRule(tool: "豆包", groupID: "ai:doubao",
                       relativePath: "Library/Application Support/Doubao/GraphiteDawnCache", isSafe: true,
                       note: "Dawn 图形缓存，重建自动生成"),

        // MARK: CodeBuddy（CLI 日志 + VS Code 系 IDE 缓存约定）
        AIArtifactRule(tool: "CodeBuddy", groupID: "ai:codebuddy",
                       relativePath: ".codebuddy/logs", isSafe: true,
                       note: "CLI 运行日志"),
        AIArtifactRule(tool: "CodeBuddy", groupID: "ai:codebuddy",
                       relativePath: ".codebuddy/diagnostics", isSafe: true,
                       note: "CLI 诊断数据"),
        AIArtifactRule(tool: "CodeBuddy", groupID: "ai:codebuddy",
                       relativePath: "Library/Application Support/CodeBuddy/Cache", isSafe: true,
                       note: "Electron 网络缓存"),
        AIArtifactRule(tool: "CodeBuddy", groupID: "ai:codebuddy",
                       relativePath: "Library/Application Support/CodeBuddy/Code Cache", isSafe: true,
                       note: "脚本缓存"),
        AIArtifactRule(tool: "CodeBuddy", groupID: "ai:codebuddy",
                       relativePath: "Library/Application Support/CodeBuddy/GPUCache", isSafe: true,
                       note: "GPU 着色缓存"),
        AIArtifactRule(tool: "CodeBuddy", groupID: "ai:codebuddy",
                       relativePath: "Library/Application Support/CodeBuddy/logs", isSafe: true,
                       note: "运行日志"),

        // MARK: 千问 Code（CLI，Gemini CLI 系约定：~/.qwen/tmp）
        AIArtifactRule(tool: "千问 Code", groupID: "ai:qwen",
                       relativePath: ".qwen/tmp", isSafe: true,
                       note: "临时文件"),

        // MARK: Hugging Face（模型缓存常占数 GB，重新下载可恢复）
        AIArtifactRule(tool: "Hugging Face", groupID: "ai:huggingface",
                       relativePath: ".cache/huggingface/hub", isSafe: true,
                       note: "已下载模型缓存，需要时重新下载"),
    ]

    /// 展开主目录并校验存在性的目录扫描。只返回真实存在的目录。
    static func discoverAIArtifacts(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [ScanCandidate] {
        let fm = FileManager.default
        var candidates: [ScanCandidate] = []
        for rule in rules {
            let url = home.appendingPathComponent(rule.relativePath)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            candidates.append(ScanCandidate(
                url: url,
                category: .ai,
                bundleID: rule.groupID,
                displayName: rule.tool,
                isCautious: !rule.isSafe
            ))
        }
        return candidates
    }
}
