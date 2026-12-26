import Foundation

/// 清理来源
enum CleanHistorySource: String, Codable {
    case cacheCleaner
    case directoryAnalysis
    case trash
    case appUninstall
    case startupItems

    var displayName: String {
        switch self {
        case .cacheCleaner: return "缓存清理".localized
        case .directoryAnalysis: return "目录分析".localized
        case .trash: return "废纸篓".localized
        case .appUninstall: return "应用卸载".localized
        case .startupItems: return "启动项".localized
        }
    }
}

/// 一条清理历史记录，用于「清理历史」页展示本次清理效果
struct CleanHistoryEntry: Identifiable, Codable, Hashable {
    let id: UUID
    let timestamp: Date
    let source: CleanHistorySource
    let useTrash: Bool
    /// 永久删除、真正释放的字节数
    let freedBytes: Int64
    /// 移入废纸篓的字节数（旧记录无此字段，解码时按 0 处理）
    let trashedBytes: Int64
    let deletedCount: Int
    let failedCount: Int
    let skippedCount: Int

    init(
        source: CleanHistorySource,
        useTrash: Bool,
        freedBytes: Int64,
        trashedBytes: Int64 = 0,
        deletedCount: Int,
        failedCount: Int,
        skippedCount: Int
    ) {
        self.id = UUID()
        self.timestamp = Date()
        self.source = source
        self.useTrash = useTrash
        self.freedBytes = freedBytes
        self.trashedBytes = trashedBytes
        self.deletedCount = deletedCount
        self.failedCount = failedCount
        self.skippedCount = skippedCount
    }

    /// 兼容 v1.2 及更早写入的记录（没有 trashedBytes 字段）
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        source = try c.decode(CleanHistorySource.self, forKey: .source)
        useTrash = try c.decode(Bool.self, forKey: .useTrash)
        freedBytes = try c.decode(Int64.self, forKey: .freedBytes)
        trashedBytes = try c.decodeIfPresent(Int64.self, forKey: .trashedBytes) ?? 0
        deletedCount = try c.decode(Int.self, forKey: .deletedCount)
        failedCount = try c.decode(Int.self, forKey: .failedCount)
        skippedCount = try c.decode(Int.self, forKey: .skippedCount)
    }

    var freedString: String {
        SizeFormatter.string(from: freedBytes)
    }

    var trashedString: String {
        SizeFormatter.string(from: trashedBytes)
    }
}

/// 清理历史持久化（UserDefaults，JSON 数组）。
/// 两个清理入口（缓存清理 / 目录分析）共用同一份，便于用户回看整体效果。
enum CleanHistoryStore {
    static let key = "cleanHistory"
    /// 最多保留最近 N 条，避免无限累积
    static let maxEntries = 50
    /// 历史记录变化通知：清理历史页（可能常驻在 TabView 中）据此刷新，不依赖 onAppear
    static let didChangeNotification = Notification.Name("CacheCleaner.CleanHistoryDidChange")

    static func entries() -> [CleanHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([CleanHistoryEntry].self, from: data)) ?? []
    }

    static func add(_ entry: CleanHistoryEntry) {
        var list = entries()
        list.insert(entry, at: 0)
        if list.count > maxEntries {
            list = Array(list.prefix(maxEntries))
        }
        save(list)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
        notifyChange()
    }

    static func save(_ list: [CleanHistoryEntry]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
            notifyChange()
        }
    }

    private static func notifyChange() {
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }
}