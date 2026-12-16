import Foundation

/// 缓存分类
enum CacheCategory: String, CaseIterable, Identifiable {
    case system = "系统"
    case application = "应用"
    case sandbox = "沙盒"
    case developer = "开发"
    case ai = "AI 产物"

    var id: String { rawValue }
    /// 展示用本地化名称（rawValue 中文即查表 key）
    var displayName: String { rawValue.localized }

    var systemImage: String {
        switch self {
        case .system: return "gearshape.2"
        // 用 folder 而非 app：app 是圆角空心方框，与未勾选的复选框 square 无法区分
        case .application: return "folder"
        case .sandbox: return "shippingbox"
        case .developer: return "hammer"
        case .ai: return "sparkles"
        }
    }
}

/// 一条可清理的缓存项
struct CacheItem: Identifiable, Hashable {
    let id: UUID
    let url: URL
    var name: String
    var category: CacheCategory
    /// bundle id / 容器 id（用于清理时实时判断运行状态；nil 时退化为用目录名判断）
    var bundleID: String?
    var size: Int64
    var isRunning: Bool
    var isWhitelisted: Bool
    /// 谨慎条目（如 AI 对话记录）：删除后不可恢复，不参与「一键勾选安全项」，
    /// 只能用户手动勾选后清理。列表中带橙色「谨慎」徽标。
    var isCautious: Bool

    init(
        url: URL,
        name: String,
        category: CacheCategory,
        bundleID: String? = nil,
        size: Int64 = 0,
        isRunning: Bool = false,
        isWhitelisted: Bool = false,
        isCautious: Bool = false
    ) {
        self.id = UUID()
        self.url = url
        self.name = name
        self.category = category
        self.bundleID = bundleID
        self.size = size
        self.isRunning = isRunning
        self.isWhitelisted = isWhitelisted
        self.isCautious = isCautious
    }

    var sizeString: String {
        SizeFormatter.string(from: size)
    }
}
