import SwiftUI

/// 外观模式：跟随系统 / 浅色 / 深色
public enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统".localized
        case .light: return "浅色".localized
        case .dark: return "深色".localized
        }
    }

    /// SwiftUI 窗口级颜色方案（macOS 14+ 生效）
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// AppKit 全局外观（macOS 13 保底生效）
    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}
