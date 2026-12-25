import Foundation

/// 应用卸载与残留清理的扫描器（只读发现 + 体积统计）。
///
/// 设计红线（AppUninstallScannerTests 钉死）：
/// 1. 只发现「已知路径模式」的关联数据，不做模糊猜测；体积逐条目统计
/// 2. Apple 自带应用（bundle id 以 com.apple. 开头）绝不提供卸载，其目录绝不上报残留
///    ——系统关键组件不可动（含 Xcode：清理其缓存请用缓存清理 / 开发者缓存）
/// 3. 沙盒容器（Containers/Data 里是用户文档数据）、按 App 名精确匹配的目录
///    （vendor 可能给多个产品共用）、Group Containers 一律标「谨慎」，不参与默认勾选
/// 4. 残留（孤儿目录）只上报形如 bundle id 的名字（含点号）；vendor 目录（如
///    Application Support/Google，无点号）即使 App 已卸载也不上报，避免误删共享数据
/// 5. 白名单在执行层生效（AppUninstallService）；本扫描器全程只读
enum AppUninstallScanner {

    struct AppScanResult {
        let apps: [InstalledAppInfo]
        let orphans: [AppRelatedItem]
    }

    /// 内部发现的 App（未统计体积）
    struct DiscoveredApp {
        let name: String
        let bundleID: String?
        let url: URL
    }

    // MARK: - 关联数据规则表

    struct RelatedRule {
        let kind: RelatedKind
        /// 相对主目录的模板：%bundleid% / %name% 占位（可带后缀如 .plist / .savedState）
        let template: String
        enum Match { case bundleIDExact, nameExact, bundleIDContains }
        let match: Match
        let isCautious: Bool
    }

    static let relatedRules: [RelatedRule] = [
        // bundle id 精确目录名：唯一性强，safe
        .init(kind: .applicationSupport, template: "Library/Application Support/%bundleid%", match: .bundleIDExact, isCautious: false),
        .init(kind: .caches, template: "Library/Caches/%bundleid%", match: .bundleIDExact, isCautious: false),
        .init(kind: .preferences, template: "Library/Preferences/%bundleid%.plist", match: .bundleIDExact, isCautious: false),
        .init(kind: .savedState, template: "Library/Saved Application State/%bundleid%.savedState", match: .bundleIDExact, isCautious: false),
        .init(kind: .httpStorages, template: "Library/HTTPStorages/%bundleid%", match: .bundleIDExact, isCautious: false),
        .init(kind: .webKit, template: "Library/WebKit/%bundleid%", match: .bundleIDExact, isCautious: false),
        .init(kind: .applicationScripts, template: "Library/Application Scripts/%bundleid%", match: .bundleIDExact, isCautious: false),
        // 按 App 显示名精确匹配：vendor 可能给多个产品共用目录，标谨慎
        .init(kind: .applicationSupport, template: "Library/Application Support/%name%", match: .nameExact, isCautious: true),
        .init(kind: .caches, template: "Library/Caches/%name%", match: .nameExact, isCautious: true),
        .init(kind: .logs, template: "Library/Logs/%name%", match: .nameExact, isCautious: true),
        // 沙盒容器：Container/Data 里是用户文档数据，标谨慎
        .init(kind: .containers, template: "Library/Containers/%bundleid%", match: .bundleIDExact, isCautious: true),
        // Group Containers：目录名形如 group.<team>.<bundle 前缀>，按「包含 bundle id」谨慎匹配
        .init(kind: .groupContainers, template: "Library/Group Containers", match: .bundleIDContains, isCautious: true),
    ]

    // MARK: - 残留上报来源

    /// 残留（孤儿）扫描来源：父目录 + 名字剥后缀 + 谨慎级别。
    /// 只有形如 bundle id 的名字（含点号）才会被上报（isOrphanCandidate 把关）
    static let orphanSources: [(kind: RelatedKind, path: String, stripSuffixes: [String], dirsOnly: Bool, cautious: Bool)] = [
        (.applicationSupport, "Library/Application Support", [], true, true),
        (.caches, "Library/Caches", [], true, false),
        (.preferences, "Library/Preferences", [".plist"], false, false),
        (.containers, "Library/Containers", [], true, true),
        (.savedState, "Library/Saved Application State", [".savedState"], true, false),
        (.httpStorages, "Library/HTTPStorages", [".network"], true, false),
        (.webKit, "Library/WebKit", [], true, false),
        (.applicationScripts, "Library/Application Scripts", [], true, false),
        (.logs, "Library/Logs", [], true, true),
    ]

    // MARK: - 总扫描入口

    /// 发现已安装 App 与残留条目，并逐条统计体积（每批 8 个并发，可取消）
    static func scanAll(
        appDirectories: [URL]? = nil,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        isCancelled: @escaping () -> Bool = { false },
        onProgress: @escaping (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async -> AppScanResult {
        let fm = FileManager.default
        let dirs = appDirectories ?? defaultAppDirectories(home: home)
        let discovered = discoverApps(in: dirs)
        var apps = discovered.map { app in
            InstalledAppInfo(name: app.name, bundleID: app.bundleID, appURL: app.url,
                             bundleSize: 0, relatedItems: relatedItems(for: app, home: home, fm: fm))
        }
        var orphans = findOrphans(installed: discovered, home: home, fm: fm)

        enum Target { case bundle(Int); case related(Int, Int); case orphan(Int) }
        var jobs: [(target: Target, url: URL)] = []
        for (ai, app) in apps.enumerated() {
            jobs.append((.bundle(ai), app.appURL))
            for (ri, item) in app.relatedItems.enumerated() {
                jobs.append((.related(ai, ri), item.url))
            }
        }
        for (oi, item) in orphans.enumerated() {
            jobs.append((.orphan(oi), item.url))
        }

        let total = jobs.count
        var done = 0
        for start in stride(from: 0, to: jobs.count, by: 8) {
            if isCancelled() { break }
            let slice = Array(jobs[start..<min(start + 8, jobs.count)])
            let sizes = await withTaskGroup(of: (Int, Int64).self) { group in
                for (i, job) in slice.enumerated() {
                    group.addTask { (i, itemSize(at: job.url, isCancelled: isCancelled)) }
                }
                var out = Array(repeating: Int64(0), count: slice.count)
                for await (i, size) in group { out[i] = size }
                return out
            }
            for (i, job) in slice.enumerated() {
                switch job.target {
                case .bundle(let ai): apps[ai].bundleSize = sizes[i]
                case .related(let ai, let ri): apps[ai].relatedItems[ri].size = sizes[i]
                case .orphan(let oi): orphans[oi].size = sizes[i]
                }
            }
            done += slice.count
            onProgress(done, total)
        }
        return AppScanResult(apps: apps, orphans: orphans)
    }

    /// 默认扫描的应用目录（存在才收）
    static func defaultAppDirectories(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: - App 发现

    /// 发现 App：appDirectories 第一层与第二层子目录里的 .app（两层覆盖 /Applications/<vendor>/<app>.app）
    static func discoverApps(in appDirectories: [URL]) -> [DiscoveredApp] {
        let fm = FileManager.default
        var found: [DiscoveredApp] = []
        var seenPaths = Set<String>()
        var seenBundleIDs = Set<String>()
        for dir in appDirectories {
            guard let entries = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            ) else { continue }
            var candidates: [URL] = []
            for entry in entries {
                if entry.pathExtension == "app" {
                    candidates.append(entry)
                    continue
                }
                // 第二层：vendor 子目录里的 .app
                if (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                   let sub = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    candidates.append(contentsOf: sub.filter { $0.pathExtension == "app" })
                }
            }
            for appURL in candidates {
                guard seenPaths.insert(appURL.standardizedFileURL.path).inserted else { continue }
                if let app = readAppInfo(appURL) {
                    // 同一 App 在 /Applications 与 ~/Applications 各有一份时按 bundle id 去重
                    if let bid = app.bundleID, !seenBundleIDs.insert(bid.lowercased()).inserted { continue }
                    found.append(app)
                }
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func readAppInfo(_ url: URL) -> DiscoveredApp? {
        guard let bundle = Bundle(url: url), let info = bundle.infoDictionary else { return nil }
        // 无 bundle id 的 .app（破损 stub / 人工目录）无法安全匹配关联数据与去重，跳过
        guard let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }
        // 红线：Apple 自带应用绝不提供卸载（含 Xcode；其缓存由缓存清理/开发者缓存负责）
        guard !bundleID.lowercased().hasPrefix("com.apple.") else { return nil }
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return DiscoveredApp(name: name, bundleID: bundleID, url: url)
    }

    // MARK: - 关联数据匹配

    /// 按 bundle id 精确 / App 名精确 / Group Containers 包含匹配；同名路径去重（精确规则优先非谨慎）
    private static func relatedItems(for app: DiscoveredApp, home: URL, fm: FileManager) -> [AppRelatedItem] {
        var byPath: [String: AppRelatedItem] = [:]
        for rule in relatedRules {
            switch rule.match {
            case .bundleIDExact:
                guard let bid = app.bundleID else { continue }
                let url = home.appendingPathComponent(rule.template.replacingOccurrences(of: "%bundleid%", with: bid))
                addExact(url, rule, to: &byPath)
            case .nameExact:
                let url = home.appendingPathComponent(rule.template.replacingOccurrences(of: "%name%", with: app.name))
                addExact(url, rule, to: &byPath)
            case .bundleIDContains:
                guard let bid = app.bundleID else { continue }
                let parent = home.appendingPathComponent(rule.template)
                guard let entries = try? fm.contentsOfDirectory(
                    at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
                ) else { continue }
                for entry in entries
                where entry.lastPathComponent.lowercased().contains(bid.lowercased()) {
                    addExact(entry, rule, to: &byPath)
                }
            }
        }
        let order = { (kind: RelatedKind) in RelatedKind.allCases.firstIndex(of: kind) ?? RelatedKind.allCases.count }
        return byPath.values.sorted {
            order($0.kind) != order($1.kind) ? order($0.kind) < order($1.kind) : $0.url.path < $1.url.path
        }
    }

    private static func addExact(_ url: URL, _ rule: RelatedRule, to byPath: inout [String: AppRelatedItem]) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
        let path = url.standardizedFileURL.path
        if let existing = byPath[path] {
            // 同一路径被更精确的规则先命中（bundle id 精确 > 名称匹配）：保留非谨慎版本
            if existing.isCautious && !rule.isCautious {
                byPath[path] = AppRelatedItem(url: url, kind: rule.kind, size: 0, isCautious: false)
            }
            return
        }
        byPath[path] = AppRelatedItem(url: url, kind: rule.kind, size: 0, isCautious: rule.isCautious)
    }

    // MARK: - 残留（孤儿）发现

    /// 找已卸载 App 遗留的关联目录。判定见 isOrphanCandidate
    private static func findOrphans(installed: [DiscoveredApp], home: URL, fm: FileManager) -> [AppRelatedItem] {
        let bundleIDs = Set(installed.compactMap { $0.bundleID?.lowercased() })
        let names = Set(installed.map { $0.name.lowercased() })
        var items: [AppRelatedItem] = []
        var seen = Set<String>()
        for source in orphanSources {
            let parent = home.appendingPathComponent(source.path)
            guard let entries = try? fm.contentsOfDirectory(
                at: parent,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for entry in entries {
                if source.dirsOnly {
                    let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard values?.isSymbolicLink != true, values?.isDirectory == true else { continue }
                }
                let raw = entry.lastPathComponent
                var candidate = raw
                if let suffix = source.stripSuffixes.first(where: { raw.lowercased().hasSuffix($0) }) {
                    candidate = String(raw.dropLast(suffix.count))
                }
                guard isOrphanCandidate(candidate, bundleIDs: bundleIDs, names: names) else { continue }
                let path = entry.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                items.append(AppRelatedItem(url: entry, kind: source.kind, size: 0, isCautious: source.cautious))
            }
        }
        return items
    }

    /// 残留判定（内部 + 测试）：
    /// - 名字必须形如 bundle id（含点号）——vendor 目录（如 Application Support/Google，无点号）
    ///   即使 App 已卸载也不上报，避免误删共享数据
    /// - com.apple.* 永不上报（系统组件红线）
    /// - 命中已安装 App 的 bundle id 或显示名的一律不算残留
    static func isOrphanCandidate(_ candidate: String, bundleIDs: Set<String>, names: Set<String>) -> Bool {
        let lower = candidate.lowercased()
        guard lower.contains(".") else { return false }
        guard !lower.hasPrefix("com.apple.") else { return false }
        if bundleIDs.contains(lower) { return false }
        if names.contains(lower) { return false }
        return true
    }

    // MARK: - 体积

    /// 条目大小：目录递归统计（可取消）、普通文件读 fileSize、符号链接按 0 计
    static func itemSize(at url: URL, isCancelled: @escaping () -> Bool = { false }) -> Int64 {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]) else { return 0 }
        if values.isSymbolicLink == true { return 0 }
        if values.isDirectory == true { return CacheScanner.directorySize(at: url, isCancelled: isCancelled) }
        return Int64(values.fileSize ?? 0)
    }
}
