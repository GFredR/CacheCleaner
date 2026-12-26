import Foundation

/// 启动项扫描器：只发现「launchd 约定位置」里的 .plist 配置，不做模糊猜测。
///
/// 设计红线（StartupItemScannerTests 钉死）：
/// 1. 只扫三类已知域（用户启动代理 / 全局启动代理 / 系统守护进程），全程只读
/// 2. `com.apple.*`（按 Label 与文件名双判）绝不列出——系统关键组件不可动，只计数
/// 3. 失效判定从严：plist 损坏解析不出 → 失效；可执行文件不存在 → 失效；
///    Program / ProgramArguments 都解析不出时**不猜**，不算失效（正常项，谨慎处理）
/// 4. 一个 .plist 一个条目；移除 = 把 .plist 移入废纸篓（可恢复），launchd 重启/注销后不再拉起
/// 5. 新版 macOS 的「登录项」（BTM 存储）是未公开二进制格式，本项目不解析、不猜测；
///    第三方应用的登录项绝大多数同时以启动代理形式存在，本页已覆盖
enum StartupItemScanner {

    struct ScanResult {
        /// 非系统启动项（已按域与 Label 排序，失效项靠前）
        let items: [StartupItem]
        /// 被红线排除的系统项数量（仅计数，不列出）
        let systemCount: Int
    }

    // MARK: - 总扫描入口

    /// 逐域扫描（配置文件极小，顺序读即可；域间检查取消标志）
    /// - Parameter domainPaths: 域 → 目录映射，nil 用系统默认（测试注入临时目录用）
    static func scanAll(
        domainPaths: [StartupDomain: URL]? = nil,
        isCancelled: @escaping () -> Bool = { false }
    ) -> ScanResult {
        var items: [StartupItem] = []
        var systemCount = 0
        for domain in StartupDomain.allCases {
            if isCancelled() { break }
            let dir = domainPaths?[domain] ?? StartupDomain.url(for: domain)
            let (found, system) = scanDomain(domain, directory: dir)
            items.append(contentsOf: found)
            systemCount += system
        }
        return ScanResult(items: sorted(items), systemCount: systemCount)
    }

    /// 失效项靠前，其余按域顺序 + Label 字典序
    static func sorted(_ items: [StartupItem]) -> [StartupItem] {
        let order = { (d: StartupDomain) in StartupDomain.allCases.firstIndex(of: d) ?? 0 }
        return items.sorted {
            if $0.isBroken != $1.isBroken { return $0.isBroken }
            if order($0.domain) != order($1.domain) { return order($0.domain) < order($1.domain) }
            return $0.label.localizedStandardCompare($1.label) == .orderedAscending
        }
    }

    // MARK: - 单域扫描

    /// 扫一个域目录；返回（条目, 系统项计数）
    static func scanDomain(_ domain: StartupDomain, directory: URL) -> ([StartupItem], Int) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return ([], 0) }

        var items: [StartupItem] = []
        var systemCount = 0
        for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            // 只收 .plist 文件（子目录不是 launchd 作业配置）
            guard entry.pathExtension.lowercased() == "plist" else { continue }
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory != true else { continue }

            let filename = entry.deletingPathExtension().lastPathComponent
            // 红线：com.apple.* 按 Label 与文件名双判，绝不列出
            if isSystemName(filename) || isSystemName(parsePlist(entry)?.label ?? "") {
                systemCount += 1
                continue
            }
            items.append(makeItem(filename: filename, plistURL: entry, domain: domain))
        }
        return (items, systemCount)
    }

    // MARK: - 解析

    struct ParsedInfo {
        var label: String? = nil
        var program: String? = nil
        var isRunAtLoad = false
        var isKeepAlive = false
        var isDisabled = false
        /// plist 文件本身损坏（读不了 / 解析失败 / 不是字典）
        var isMalformed = false
    }

    /// 解析 plist 文件；文件读不了/解析失败时 isMalformed = true
    static func parsePlist(_ url: URL) -> ParsedInfo? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data, options: [.mutableContainers], format: nil
        ), let dict = plist as? [String: Any] else {
            return ParsedInfo(isMalformed: true)
        }
        var info = ParsedInfo()
        info.label = dict["Label"] as? String
        info.program = programPath(in: dict)
        info.isRunAtLoad = dict["RunAtLoad"] as? Bool ?? false
        info.isKeepAlive = dict["KeepAlive"] as? Bool ?? false
        info.isDisabled = dict["Disabled"] as? Bool ?? false
        return info
    }

    /// 可执行路径：Program 优先，其次 ProgramArguments 首个非「-」开头的参数。
    /// 解析不出返回 nil（调用方不猜、不算失效）。
    static func programPath(in dict: [String: Any]) -> String? {
        if let program = dict["Program"] as? String, !program.isEmpty {
            return program
        }
        if let args = dict["ProgramArguments"] as? [String] {
            return args.first { !$0.hasPrefix("-") && !$0.isEmpty }
        }
        return nil
    }

    static func isSystemName(_ name: String) -> Bool {
        name.lowercased().hasPrefix("com.apple.")
    }

    /// 程序在 .app bundle 内时反推 App 名：取路径中第一个以 .app 结尾的组件去后缀
    static func appName(fromProgram program: String?) -> String? {
        guard let program else { return nil }
        let components = program.split(separator: "/")
        guard let appComponent = components.first(where: { $0.hasSuffix(".app") }) else { return nil }
        return String(appComponent.dropLast(".app".count))
    }

    // MARK: - 条目构造

    private static func makeItem(filename: String, plistURL: URL, domain: StartupDomain) -> StartupItem {
        let info = parsePlist(plistURL) ?? ParsedInfo(isMalformed: true)
        // Label 缺失回落文件名；损坏文件同样如此（launchd 也加载不了它）
        let label = info.label.flatMap { $0.isEmpty ? nil : $0 } ?? filename
        var program = info.program
        if let path = program, path.hasPrefix("~") {
            program = (path as NSString).expandingTildeInPath
        }
        let programExists: Bool = {
            guard let program else { return true } // 无程序信息不猜，按存在处理
            return FileManager.default.fileExists(atPath: program)
        }()
        let broken = info.isMalformed || !programExists
        return StartupItem(
            label: label,
            plistURL: plistURL,
            domain: domain,
            program: program,
            appName: appName(fromProgram: program),
            isRunAtLoad: info.isRunAtLoad,
            isKeepAlive: info.isKeepAlive,
            isDisabled: info.isDisabled,
            isBroken: broken
        )
    }
}
