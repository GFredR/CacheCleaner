import XCTest
import SwiftUI
@testable import CacheCleanerCore

final class LocalizationTests: XCTestCase {

    /// 验证测试 bundle 同时包含中文与英文资源（资源同步编入测试 target，不启动 App 即可校验）
    func testBundleContainsBothLocalizations() {
        let bundle = Bundle(for: LocalizationTests.self)
        let localizations = bundle.localizations
        // Xcode 可能按规范化名称打包（zh-Hans / zh-hans），运行时按 zh-Hans 匹配
        XCTAssertTrue(localizations.contains { $0.lowercased().contains("zh") },
                      "bundle 应包含中文资源，实际: \(localizations)")
        XCTAssertTrue(localizations.contains("en"),
                      "bundle 应包含英文资源，实际: \(localizations)")
    }

    /// 验证翻译表查找：NSLocalizedString 直接查表
    func testChineseLookup() {
        let bundle = Bundle(for: LocalizationTests.self)
        // 在中文 base 下查"缓存清理" → 应该返回中文
        let value = NSLocalizedString("缓存清理", bundle: bundle, value: "", comment: "")
        // Bundle(for: LocalizationTests.self) 默认用环境语言；环境是中文则返回"缓存清理"
        XCTAssertFalse(value.isEmpty, "中文翻译应能查到，实际为空")
    }

    /// 验证英文翻译存在（通过 .strings 文件内容检查）
    func testEnglishTranslationExists() {
        // 用 Bundle(path: .lproj) 显式查英文翻译表
        guard let enBundlePath = Bundle(for: LocalizationTests.self).path(forResource: "en", ofType: "lproj"),
              let enBundle = Bundle(path: enBundlePath) else {
            XCTFail("找不到 en.lproj")
            return
        }
        let value = NSLocalizedString("缓存清理", bundle: enBundle, value: "", comment: "")
        XCTAssertEqual(value, "Cache Cleanup", "英文翻译表应返回 'Cache Cleanup'")
    }

    /// 验证 LocalizedStringKey 字面量能查到翻译（任意系统语言下都稳定：
    /// 中文环境返回"缓存清理"，英文环境返回"Cache Cleanup"，
    /// 只要不是 fallback 即证明查表生效，不因 CI runner 语言环境而失败）
    func testLocalizedStringKeyFromLiteral() {
        let value = NSLocalizedString("缓存清理", bundle: Bundle(for: LocalizationTests.self), value: "MISS", comment: "")
        XCTAssertNotEqual(value, "MISS",
                          "key '缓存清理' 必须在当前 locale 的 bundle 中可查（不应返回 fallback）")
    }

    // MARK: - v1.2.1 审计：两表必须一一对应

    private var resourceBundle: Bundle { Bundle(for: LocalizationTests.self) }

    private var stringsDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CacheCleanerTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // 仓库根
            .appendingPathComponent("Sources/CacheCleaner/Resources")
    }

    private func parseTable(_ loc: String) throws -> [String: String] {
        let url = stringsDir.appendingPathComponent("\(loc).lproj/Localizable.strings")
        let text = try String(contentsOf: url, encoding: .utf8)
        var table: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\""),
                  let equalRange = trimmed.range(of: "\" = \""),
                  let endQuote = trimmed.range(of: "\";", options: .backwards) else { continue }
            let key = String(trimmed[trimmed.index(after: trimmed.startIndex)..<equalRange.lowerBound])
            let value = String(trimmed[equalRange.upperBound..<endQuote.lowerBound])
            table[key] = value
        }
        return table
    }

    /// 中英词条表的键集合必须完全一致：任一侧多出/少于另一侧都说明某条文案会回落原文
    func testZhAndEnKeySetsMatch() throws {
        let zh = try parseTable("zh-Hans")
        let en = try parseTable("en")
        XCTAssertGreaterThan(zh.count, 200, "词表规模异常，解析可能失败")
        let onlyZh = Set(zh.keys).subtracting(en.keys).sorted()
        let onlyEn = Set(en.keys).subtracting(zh.keys).sorted()
        XCTAssertEqual(onlyZh, [], "仅中文表存在的 key：\(onlyZh)")
        XCTAssertEqual(onlyEn, [], "仅英文表存在的 key：\(onlyEn)")
    }

    /// 英文表不得直接照抄中文原文（漏翻会混进中文）
    func testEnHasNoUntranslatedChineseValues() throws {
        let en = try parseTable("en")
        let untranslated = en.filter { key, value in
            value == key && key.range(of: "\\p{Han}", options: .regularExpression) != nil
        }
        XCTAssertTrue(untranslated.isEmpty, "英文表未翻译的条目：\(untranslated.keys.sorted())")
    }

    /// v1.2.1 补齐过的代表性命中检查（空格/标点差异都会导致查表失败）
    func testV121AddedKeysResolveInEnglish() throws {
        let en = try parseTable("en")
        for key in [
            "清理多余副本", "删除到废纸篓", "正在生成目录…", "可清理", "重要",
            "成功释放 %@", "已移入废纸篓 %@（清空废纸篓后释放）",
            "已选 %lld 个文件 · 可释放 %@", "选择要分析的空间"
        ] {
            XCTAssertNotNil(en[key], "英文表缺少 key：\(key)")
        }
    }
}