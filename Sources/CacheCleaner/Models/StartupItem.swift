import Foundation

/// 启动项域：macOS 上第三方自启动的三类已知位置（launchd 约定路径，只发现不做模糊猜测）。
/// - 用户启动代理 `~/Library/LaunchAgents`：当前用户登录后启动
/// - 全局启动代理 `/Library/LaunchAgents`：所有用户登录后启动，改动静默影响他人 → 谨慎
/// - 系统守护进程 `/Library/LaunchDaemons`：开机即启动（无需登录），多为 root 权限服务 → 谨慎
enum StartupDomain: String, CaseIterable {
    case userAgents
    case globalAgents
    case daemons

    var displayName: String {
        switch self {
        case .userAgents: return "用户启动代理".localized
        case .globalAgents: return "全局启动代理".localized
        case .daemons: return "系统守护进程".localized
        }
    }

    /// 相对用户主目录的路径模板（global/daemon 域不走此模板，见 url(for:home:)）
    var isCautious: Bool {
        switch self {
        case .userAgents: return false
        case .globalAgents, .daemons: return true
        }
    }

    var helpText: String {
        switch self {
        case .userAgents: return "当前用户登录后启动，仅影响本人".localized
        case .globalAgents: return "所有用户登录后启动，移除影响整机，可能需要管理员权限".localized
        case .daemons: return "开机即启动的后台服务，多为 root 权限，移除可能需要管理员权限".localized
        }
    }

    /// 域目录：global/daemon 是绝对路径，用户代理挂在主目录下
    static func url(for domain: StartupDomain, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        switch domain {
        case .userAgents: return home.appendingPathComponent("Library/LaunchAgents")
        case .globalAgents: return URL(fileURLWithPath: "/Library/LaunchAgents")
        case .daemons: return URL(fileURLWithPath: "/Library/LaunchDaemons")
        }
    }
}

/// 一条启动项配置（一个 .plist = 一个 launchd 作业）
struct StartupItem: Identifiable, Hashable {
    let id: UUID
    /// launchd Label（plist 缺 Label 时回落为文件名去 .plist）
    let label: String
    /// .plist 配置文件位置（移除 = 把这个文件移入废纸篓）
    let plistURL: URL
    let domain: StartupDomain
    /// 可执行文件路径（Program 或 ProgramArguments 首个非选项参数；解析不出为 nil）
    let program: String?
    /// 程序位于 .app bundle 内时反推的 App 名（如 /Applications/Foo.app/... → Foo）
    let appName: String?
    let isRunAtLoad: Bool
    let isKeepAlive: Bool
    /// plist 里声明了 Disabled=true（launchd 不会拉起，但仍占一个配置位）
    let isDisabled: Bool
    /// 失效项：plist 损坏无法解析，或可执行文件已不存在（App 已卸载/残留配置）
    /// ——这类是清理的主要目标，默认勾选
    let isBroken: Bool

    init(
        label: String,
        plistURL: URL,
        domain: StartupDomain,
        program: String?,
        appName: String?,
        isRunAtLoad: Bool,
        isKeepAlive: Bool,
        isDisabled: Bool,
        isBroken: Bool
    ) {
        self.id = UUID()
        self.label = label
        self.plistURL = plistURL
        self.domain = domain
        self.program = program
        self.appName = appName
        self.isRunAtLoad = isRunAtLoad
        self.isKeepAlive = isKeepAlive
        self.isDisabled = isDisabled
        self.isBroken = isBroken
    }

    /// 列表主标题：App 名优先，其次 Label
    var displayTitle: String { appName ?? label }
}
