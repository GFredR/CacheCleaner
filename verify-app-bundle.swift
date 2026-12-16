// 验证打包后的 .app 里，lproj 资源真的能被 Bundle 查到并正确返回翻译
// （而不是只是文件躺在那儿 —— 这个坑真实发生过：build-app.sh 按错路径找资源，
//   `if [ -d ]` 判假后静默跳过，发布产物里一个 .lproj 都没有）
//
// 注意：Xcode 构建会把 Localizable.strings 编译成二进制 plist（bplist00），
// 不能再按 UTF-8 文本直接读；这里同时兼容二进制 plist、XML plist 与纯文本 .strings。
// 用法: swift verify-app-bundle.swift <path/to/App.app> ["中文key"]
import Foundation

guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write("用法: swift verify-app-bundle.swift <App.app路径> [中文key]\n".data(using: .utf8)!)
    exit(2)
}
let path = CommandLine.arguments[1]
let probeKey = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "缓存清理"

guard let bundle = Bundle(path: path) else {
    FileHandle.standardError.write("✗ 打不开 bundle: \(path)\n".data(using: .utf8)!)
    exit(2)
}
print("bundle        : \(bundle.bundlePath)")
print("localizations : \(bundle.localizations.sorted())")

/// 读取 .strings 表：优先按 property list 解析（Xcode 产物为二进制 plist），失败回退纯文本解析
func loadStrings(at path: String) -> [String: String]? {
    guard let data = FileManager.default.contents(atPath: path) else { return nil }
    if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
       let dict = plist as? [String: String] {
        return dict
    }
    guard let text = String(data: data, encoding: .utf8) else { return nil }
    var table: [String: String] = [:]
    for line in text.split(separator: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("\""),
              let eq = trimmed.range(of: "\" = \""),
              let end = trimmed.range(of: "\";", options: .backwards) else { continue }
        let key = String(trimmed[trimmed.index(after: trimmed.startIndex)..<eq.lowerBound])
        let value = String(trimmed[eq.upperBound..<end.lowerBound])
        table[key] = value
    }
    return table.isEmpty ? nil : table
}

var failed = false

// 1. 至少要有中英两份，且 bundle 必须「声明」en —— 否则切英文系统语言会静默回落
for loc in ["zh-Hans", "en"] where !bundle.localizations.contains(loc) {
    print("✗ bundle 未声明 \(loc) 本地化")
    failed = true
}
if !bundle.localizations.contains("en") { failed = true }

// 2. 两份表必须存在且内容不同（相同 = 复制错文件，或者根本是同一个表）
let enPath = bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: "en.lproj")
let zhPath = bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: "zh-Hans.lproj")
let en = enPath.flatMap(loadStrings(at:))
let zh = zhPath.flatMap(loadStrings(at:))

if let en, let zh {
    print("en  strings  : \(en.count) 条")
    print("zh-Hans      : \(zh.count) 条")
    if en == zh { print("⚠️ 两份表内容相同（可疑）"); failed = true }
} else {
    print("✗ 找不到或无法解析 zh-Hans/en 的 Localizable.strings")
    failed = true
}

// 3. 用真实 key 强制分别读两张表，确认查得到且译文不同
if let en, let zh {
    let zhVal = zh[probeKey]
    let enVal = en[probeKey]
    print("key \"\(probeKey)\" → zh: \(zhVal ?? "<<未找到>>")  |  en: \(enVal ?? "<<未找到>>")")
    if zhVal == nil || enVal == nil {
        print("✗ 探针 key 在表里查不到（探针本身写错了，换个真实 key 再验）")
        failed = true
    } else if zhVal == enVal {
        print("⚠️ 两种语言返回同一句，翻译没生效")
        failed = true
    }
}

if failed {
    FileHandle.standardError.write("✗ 验证未通过\n".data(using: .utf8)!)
    exit(1)
}
print("✓ 打包产物的 i18n 资源可用")
