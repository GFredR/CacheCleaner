# v1.2.1 Release Notes（2026-12-16）

> 基于 v1.2.0 之后的全量审查，修复 12 类问题；测试 85 → 99 用例全绿；构建零警告。

## 修复

### 安全与正确性

- ⚠️ **目录分析默认移入废纸篓修复**：`DirectoryAnalysisView` 的 `@AppStorage("useTrash")` 默认值为 `false`，新用户未配置该键时目录分析会永久删除。现与缓存清理页共用 `SafetyPreferences`（键名、默认值 `true`、读取函数），两处行为一致。
- ⚠️ **空间洞察切换「重复文件」不再空列表**：Picker 改为自定义 Binding 调用 `selectMode(_:)`，未扫描过的模式自动开扫；已扫描模式直接展示缓存结果。
- ⚠️ **空间洞察删除统计修正**：只有 `trashItem` 成功后才累计移入废纸篓字节数，失败项不再计入。
- **按应用组头勾选排除谨慎项**：AI 会话记录等 `isCautious` 条目不参与组头一键勾选；修复部分选中后组头补齐时 `selectedSize` 重复累加。
- **扫描代次守卫**：缓存清理 / 目录分析 / 空间洞察在取消、重扫、切模式时，旧任务的迟到进度与结果一律丢弃；清理中途停止时未处理项保留在列表与勾选中。
- **释放量口径**：部分删除按实际成功删除的顶层条目计；永久删除（`freedBytes`）与移入废纸篓（`trashedBytes`）分列；清理历史旧记录解码兼容；报告不再把「移入废纸篓」写成「已释放」。

### 性能

- 缓存候选发现与 App 显示名解析移出主线程；`AppNameMapper` 首次调用一次性建立 bundle id → 显示名全表并加锁。
- 目录分析根路径 `realpath` 只计算一次，仅首次前缀不匹配时回退。

### 国际化

- 中英词表补齐 77 条缺失键（145 → 221），两表键集合完全一致；确认、报告、标签等动态文案统一走本地化查表。
- 新增词表一致性、未翻译检测、新增 key 存在性测试。

### 体验与零碎修复

- 空间洞察弹窗标题错字修正为「删除大文件到废纸篓？」；目录分析错误弹窗标题改为「无法分析目录」；移除空间洞察未使用的 `errorMessage` 与空弹窗。
- 「按应用」分组支持折叠/展开（此前 `expanded` 恒为 true）。
- 报告「重试」仅在存在失败项或运行中跳过项时出现（白名单跳过不再算可重试）；确认弹窗跳过数正确计入白名单项。
- 设置页增删白名单后即时刷新缓存列表徽标。
- 清理历史页改为通知驱动刷新，不再只依赖 `onAppear`；「更换目录」统一走 `DirectoryAnalysisModel.reset()`。

## 工程结构

- 迁移为标准 Xcode 工程：新增 `CacheCleaner.xcodeproj`（共享 scheme `CacheCleaner`）与 `project.yml`（XcodeGen 描述，版本号/Bundle ID/资源归属的唯一来源）；移除 `Package.swift`。
- Target 划分：`CacheCleanerCore.framework`（全部业务与视图代码）+ `CacheCleaner` App（仅 `CacheCleanerApp.swift` 入口、`Info.plist`、`Resources`）+ `CacheCleanerTests`（非宿主逻辑测试，链接并内嵌 Core）。
- 资源迁移：新增 `Sources/CacheCleaner/Resources/Assets.xcassets/AppIcon.appiconset`（10 个尺寸，由 `Resources/AppIcon.png` 生成）与 `Sources/CacheCleaner/Info.plist`；`.lproj` 留在 App 主 bundle。
- 开放必要 API 供 App 入口使用：`CacheCleanerModel`（`public init`）、`ContentView`、`SettingsView`、`AppearanceMode`（`colorScheme` / `nsAppearance`）。
- 测试适配：`@testable import CacheCleanerCore`；`LocalizationTests` 改用 `Bundle(for:)` 读取测试 bundle 内的词表。
- `build-app.sh` 改为 `xcodebuild`（Release、`ARCHS="arm64 x86_64"`、临时 DerivedData），硬校验 `.lproj`/内嵌框架/双架构/版本号。
- `make-dmg.sh` 改为从已构建 App 的 `Info.plist` 读取版本号。
- `verify-app-bundle.swift` 支持解析 Xcode 产出的二进制 `Localizable.strings`（`PropertyListSerialization`），文本格式回退兼容。
- CI（`.github/workflows/build.yml`）从 `swift build`/`swift test` 改为 `xcodebuild build` / `xcodebuild test`。
- 文档同步：README、CONTRIBUTING、docs/ARCHITECTURE.md、docs/CODE_REVIEW.md、docs/release-notes-v1.2.1.md。

## 构建与发布

- `CacheCleaner.app` 版本 `1.2.1`（`CFBundleVersion` 4）。
- 文档同步：README、CONTRIBUTING、docs/ARCHITECTURE.md、SECURITY.md、docs/CODE_REVIEW.md。

## 验证

- `xcodebuild -project CacheCleaner.xcodeproj -scheme CacheCleaner -configuration Debug -destination 'platform=macOS' build`：零源码警告
- `xcodebuild ... test`：99/99 通过（xcresult：`passedTests=99, failedTests=0, skippedTests=0`）
- `./build-app.sh` 产出 1.2.1 / `CFBundleVersion` 4 / `x86_64 arm64` / ad-hoc 签名；`verify-app-bundle.swift` 验证中英 221 条词表可用
