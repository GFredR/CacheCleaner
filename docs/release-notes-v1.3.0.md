# v1.3.0 Release Notes（2026-12-24）

> 新增「开发者缓存清理」；修复开发者缓存功能的 4 个审查问题；测试 99 → 109 全绿；构建零警告。

## 新增

### 开发者缓存清理（`DevCacheScanner`）

规则表驱动，只收已知、真实存在的目录（按目录内容清空，保留目录本身）：

| 工具 | 路径 | 级别 |
| --- | --- | --- |
| Xcode | `~/Library/Developer/Xcode/DocumentationCache` | 可安全清理 |
| Xcode | `~/Library/Developer/Xcode/UserData/Previews` | 可安全清理 |
| Xcode | `~/Library/Developer/Xcode/iOS DeviceSupport` | 谨慎（删后重连真机需重新生成符号） |
| Xcode | `~/Library/Developer/Xcode/watchOS DeviceSupport` | 谨慎（同上） |
| Gradle | `~/.gradle/caches` | 可安全清理 |
| Maven | `~/.m2/repository` | 谨慎（可能含 `mvn install` 本地产物，无远端可重下） |
| uv | `~/.cache/uv` | 可安全清理 |
| CocoaPods | `~/.cocoapods/repos/trunk` | 可安全清理 |
| npm | `~/.npm/_cacache` | 可安全清理 |

禁区（规则表测试钉死）：Xcode `Archives`（上架存档）、`CoreSimulator`（模拟器设备与应用数据）、`.android`（AVD 定义）、`Application Support`、`Containers`、`Mobile Documents`、`.gradle/wrapper`、`.gradle/daemon`、`steamapps`；`DerivedData` 已由内置扫描收录，不重复入表。

## 修复（开发者缓存功能审查）

- ⚠️ **当前工作区无法编译**：新增的 `DevCacheScanner.swift` 未进 `CacheCleaner.xcodeproj`；已重新 `xcodegen generate` 纳入工程。
- ⚠️ **测试失败**：`DevCacheScannerTests.testDiscoverySkipsRegularFiles` 往 `tmp/.npm/_cacache` 写文件前未创建 `.npm` 目录；先建目录再写文件。
- ⚠️ **开发者缓存「运行中」判定错位**：`CacheCleanerModel` 原按 `category == .developer ? xcodeRunning` 一刀切，导致只要 Xcode 开着，Gradle/Maven/uv/CocoaPods/npm 全被标「运行中」（排除出一键勾选、确认框算作跳过），而清理时实时复核又会删。新增 `CacheScanner.isCandidateInUse(_:xcodeRunning:runningBundleIDs:nameTokens:)`：只有 Xcode 自己的缓存（DerivedData 与 `dev:xcode` 组）跟随 Xcode 运行状态，其余开发者缓存不跟随。
- ⚠️ **`.m2/repository` 改为谨慎**：仓库里可能有 `mvn install` 安装的本地产物（无远端可重下），`isSafe: false`，不参与一键勾选。

## 文档与发布

- 版本升至 **1.3.0**（`CURRENT_PROJECT_VERSION` 5），`project.yml` 与 `CacheCleaner.xcodeproj` 同步。
- README：最近更新改为 v1.3.0、开发者缓存功能说明（含 Maven 谨慎）、测试数 99 → 109、行数 5,400、安装包名 1.3.0、新增 v1.3.0 版本历史。
- `SECURITY.md`（中英）：扫描范围补全 `DevCacheScanner` 路径与禁区（Archives / CoreSimulator / `.android`）。
- `docs/ARCHITECTURE.md`：更新 `CacheScanner` / `DevCacheScanner` 职责、版本号与已知限制（开发者缓存不跟随 Xcode 运行状态；新增文件需重新 `xcodegen generate`）。
- `docs/CODE_REVIEW.md`：新增「第十节 开发者缓存功能审查」。
- `CONTRIBUTING.md`：测试数 99 → 109。

## 验证

- `xcodebuild ... test`（Debug）：**109/109 通过**（xcresult：`passedTests=109, failedTests=0, skippedTests=0`），零源码警告。
- `./build-app.sh`：产物 1.3.0（`CFBundleVersion` 5）、`x86_64 arm64`、ad-hoc 签名；`verify-app-bundle.swift` 通过。
