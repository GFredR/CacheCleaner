import Foundation

/// 「应用卸载」里的一条关联数据（App 卸载与残留清理共用）
/// App 本体之外、规则表命中且真实存在的目录/文件（偏好 plist 等）
struct AppRelatedItem: Identifiable, Hashable {
    let id: UUID
    let url: URL
    let kind: RelatedKind
    /// 体积（扫描器统计后写回）
    var size: Int64
    /// 谨慎：按 App 名匹配（可能 vendor 共享）、含用户数据（沙盒容器）或残留里的用户数据目录。
    /// 谨慎项不参与默认勾选，只能手动勾选。
    let isCautious: Bool

    init(url: URL, kind: RelatedKind, size: Int64, isCautious: Bool) {
        self.id = UUID()
        self.url = url
        self.kind = kind
        self.size = size
        self.isCautious = isCautious
    }
}

/// 关联数据类型（displayName 走本地化，rawValue 中文即查表 key）
enum RelatedKind: String, CaseIterable {
    case applicationSupport = "应用支持"
    case caches = "缓存"
    case preferences = "偏好设置"
    case containers = "沙盒容器"
    case groupContainers = "组容器"
    case logs = "日志"
    case savedState = "窗口状态"
    case httpStorages = "HTTP 存储"
    case webKit = "WebKit 数据"
    case applicationScripts = "App 脚本"

    var displayName: String { rawValue.localized }

    var systemImage: String {
        switch self {
        case .applicationSupport: return "folder.fill"
        case .caches: return "archivebox.fill"
        case .preferences: return "gearshape.fill"
        case .containers: return "shippingbox.fill"
        case .groupContainers: return "shippingbox"
        case .logs: return "doc.text.fill"
        case .savedState: return "rectangle.stack"
        case .httpStorages: return "globe"
        case .webKit: return "network"
        case .applicationScripts: return "curlybraces"
        }
    }
}

/// 已安装 App 及其关联数据
struct InstalledAppInfo: Identifiable, Hashable {
    let name: String
    let bundleID: String?
    let appURL: URL
    /// .app bundle 自身大小（扫描器统计后写回）
    var bundleSize: Int64
    /// 关联数据（规则表命中且真实存在）
    var relatedItems: [AppRelatedItem]

    var id: String { bundleID ?? "path:" + appURL.standardizedFileURL.path }
    var totalSize: Int64 { bundleSize + relatedItems.reduce(0) { $0 + $1.size } }
}
