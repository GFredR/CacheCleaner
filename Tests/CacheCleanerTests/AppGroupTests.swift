import XCTest
@testable import CacheCleanerCore

@MainActor
final class AppGroupTests: XCTestCase {

    func testGroupByBundleID() {
        let model = CacheCleanerModel()
        model.items = [
            CacheItem(url: URL(fileURLWithPath: "/a/c1"), name: "Xcode", category: .application, bundleID: "com.apple.dt.Xcode", size: 100),
            CacheItem(url: URL(fileURLWithPath: "/a/c2"), name: "Xcode", category: .developer, bundleID: "com.apple.dt.Xcode", size: 200),
            CacheItem(url: URL(fileURLWithPath: "/b/c3"), name: "Safari", category: .application, bundleID: "com.apple.Safari", size: 50),
        ]
        XCTAssertEqual(model.appGroups.count, 2, "同 bundle id 应归并成一组")
        let xcode = model.appGroups.first { $0.name == "Xcode" }
        XCTAssertEqual(xcode?.items.count, 2)
        XCTAssertEqual(xcode?.totalSize, 300, "组大小应为两个子项之和")
        XCTAssertNotNil(model.appGroups.first { $0.name == "Safari" })
    }

    // 无 bundleID 时按展示名归并
    func testGroupWithoutBundleIDByDisplayName() {
        let model = CacheCleanerModel()
        model.items = [
            CacheItem(url: URL(fileURLWithPath: "/a/foo"), name: "Foo", category: .system, size: 10),
            CacheItem(url: URL(fileURLWithPath: "/b/foo"), name: "Foo", category: .system, size: 20),
        ]
        XCTAssertEqual(model.appGroups.count, 1)
        XCTAssertEqual(model.appGroups.first?.totalSize, 30)
    }

    func testToggleGroupSelectsAllThenDeselects() {
        let model = CacheCleanerModel()
        let a = CacheItem(url: URL(fileURLWithPath: "/a/c1"), name: "Xcode", category: .application, bundleID: "dt.xcode", size: 100)
        let b = CacheItem(url: URL(fileURLWithPath: "/a/c2"), name: "Xcode", category: .developer, bundleID: "dt.xcode", size: 200)
        model.items = [a, b]
        let group = model.appGroups[0]

        XCTAssertEqual(model.selectionState(group), .none)
        model.toggleGroup(group)
        XCTAssertEqual(model.selectionState(group), .all)
        XCTAssertEqual(model.selectedCount, 2)
        XCTAssertEqual(model.selectedSize, 300)

        model.toggleGroup(group)
        XCTAssertEqual(model.selectionState(group), .none)
        XCTAssertEqual(model.selectedCount, 0)
    }

    // 组内部分勾选 → partial
    func testPartialSelection() {
        let model = CacheCleanerModel()
        let a = CacheItem(url: URL(fileURLWithPath: "/a/c1"), name: "Xcode", category: .application, bundleID: "dt.xcode", size: 100)
        let b = CacheItem(url: URL(fileURLWithPath: "/a/c2"), name: "Xcode", category: .developer, bundleID: "dt.xcode", size: 200)
        model.items = [a, b]
        let group = model.appGroups[0]
        model.toggleSelection(a)
        XCTAssertEqual(model.selectionState(group), .partial)
    }

    func testDisplayModePersists() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "cacheDisplayMode")
        let m1 = CacheCleanerModel()
        XCTAssertEqual(m1.displayMode, .directory, "默认按目录")
        m1.displayMode = .app
        let m2 = CacheCleanerModel()
        XCTAssertEqual(m2.displayMode, .app, "应持久化选择")
        defaults.removeObject(forKey: "cacheDisplayMode")
    }

    // 回归：组头一键勾选曾把谨慎项（AI 对话记录）一并勾上，违反「谨慎项只能手动勾选」
    func testToggleGroupSkipsCautiousItems() {
        let model = CacheCleanerModel()
        let safe = CacheItem(url: URL(fileURLWithPath: "/a/safe"), name: "Claude Code",
                             category: .ai, bundleID: "ai:claude-code", size: 100)
        let cautious = CacheItem(url: URL(fileURLWithPath: "/a/projects"), name: "Claude Code",
                                 category: .ai, bundleID: "ai:claude-code", size: 500, isCautious: true)
        model.items = [safe, cautious]
        let group = model.appGroups[0]

        model.toggleGroup(group)
        XCTAssertTrue(model.selectedIDs.contains(safe.id), "安全项应被整组勾选")
        XCTAssertFalse(model.selectedIDs.contains(cautious.id), "谨慎项绝不能被组头一键勾选")
        XCTAssertEqual(model.selectedSize, 100, "选中体积只应计入安全项")
        XCTAssertEqual(model.selectionState(group), .all, "可批量勾选项全选即 all")

        model.toggleGroup(group)
        XCTAssertEqual(model.selectedCount, 0)
        XCTAssertEqual(model.selectionState(group), .none)
    }

    // 回归：部分选中时再点组头，旧实现会重复累加已选项的 size（100 → 400）
    func testToggleGroupFromPartialDoesNotDoubleCountSize() {
        let model = CacheCleanerModel()
        let a = CacheItem(url: URL(fileURLWithPath: "/a/c1"), name: "Xcode", category: .application,
                          bundleID: "dt.xcode", size: 100)
        let b = CacheItem(url: URL(fileURLWithPath: "/a/c2"), name: "Xcode", category: .developer,
                          bundleID: "dt.xcode", size: 200)
        model.items = [a, b]
        let group = model.appGroups[0]

        model.toggleSelection(a)
        XCTAssertEqual(model.selectionState(group), .partial)
        XCTAssertEqual(model.selectedSize, 100)

        model.toggleGroup(group)
        XCTAssertEqual(model.selectedCount, 2)
        XCTAssertEqual(model.selectedSize, 300, "补齐选中时只能累加未选项，不能重复计入已选项")
        XCTAssertEqual(model.selectionState(group), .all)
    }

    // 回归：开发者缓存同组多条目显示名不同，「按应用」组名应回落到工具名（v1.3.0 后续微调）
    func testDevCacheGroupUsesToolName() {
        let model = CacheCleanerModel()
        let docs = CacheItem(url: URL(fileURLWithPath: "/a/DocumentationCache"), name: "Xcode · 文档缓存",
                             category: .developer, bundleID: "dev:xcode", size: 100)
        let previews = CacheItem(url: URL(fileURLWithPath: "/a/Previews"), name: "Xcode · 预览缓存",
                                 category: .developer, bundleID: "dev:xcode", size: 200)
        model.items = [docs, previews]
        XCTAssertEqual(model.appGroups.count, 1)
        XCTAssertEqual(model.appGroups[0].name, "Xcode", "同组显示名不同时组名应回落到工具名")
        XCTAssertEqual(model.appGroups[0].items.count, 2)

        // AI 产物等其他来源不命中 dev 映射，维持原显示名
        let ai = CacheItem(url: URL(fileURLWithPath: "/a/projects"), name: "Claude Code",
                           category: .ai, bundleID: "ai:claude-code", size: 50)
        model.items = [ai]
        XCTAssertEqual(model.appGroups.count, 1)
        XCTAssertEqual(model.appGroups[0].name, "Claude Code")
    }
}
