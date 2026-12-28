# CacheCleaner 代码审查报告

> 审查日期：2026-08-20 · 审查范围：全部 16 个源码文件 + 4 个构建脚本 + 文档
> 审查方式：逐文件通读 + 关键风险项实测验证（符号链接 / 树构建压测 / 白名单用例）

---

## 一、已修复问题（按危险度排序）

### 1. 清理使用「扫描时运行状态快照」（最高危）· commit `1c9a1d6`
- **风险**：扫描时记录 `isRunning`，从扫描到点击清理之间刚启动的 App，其缓存仍会被删除 → 数据损坏
- **修复**：`CacheCleanerService.clean` 内部实时重新查询运行中 bundle id（`runningBundleIDs()`），不再依赖快照

### 2. 清理失败项被误移除 · commit `1c9a1d6`
- **风险**：原逻辑把勾选项**全部**从列表移除（含删除失败的），用户以为清除了、实际没清 → 误导
- **修复**：按 `failedPaths` 过滤，仅移除成功清理的项；失败项保留在列表

### 3. 白名单前缀误匹配 · commit `1c9a1d6`
- **风险**：`hasPrefix` 匹配导致添加 `/Caches/WeChat` 时把 `WeChatData`、`WeChatHelper` 一并跳过
- **修复**：目录边界匹配 `path == entry || hasPrefix(entry + "/")`，5 个用例全过

### 4. 清理阻塞主线程（两处）· commit `1c9a1d6`
- **风险**：`directorySize` + 删除大缓存同步跑在主线程 → UI 冻结
- **修复**：缓存清理页与目录分析页的 `cleanSelected` 均改 `Task.detached` 后台执行

### 5. 树构建新实现递归未截断路径 → 栈溢出崩溃 · commit（本轮）
- **背景**：性能优化时重写 `DirectoryTreeBuilder`（字典分组替代线性查找），第一版递归时未截断相对路径前缀 → 无限递归 SIGSEGV
- **发现**：压测（1000 文件最小复现）抓出；修复后 5 万文件 × 4 层 1.54s 构建完成
- **教训**：优化重构必须回归验证

### 6. 目录分析统计卡 O(3n) filter（性能）· commit（本轮）
- **风险**：大目录每次视图刷新对 10 万文件 filter 3 次
- **修复**：`levelCounts` / `levelSizes` 一次性缓存，扫描/清理后 `recomputeStats()`

### 7. FDA 检测误判加固 · commit（本轮）
- **风险**：已授权但探测目录全空时误报「未授权」（候选目录太少）
- **修复**：候选目录从 4 个扩到 8 个（Safari / sharedfilelist / AddressBook / MobileSync 等几乎必有内容的目录）

### 8. 设置面板快捷键 · commit（本轮）
- **风险**：`keyboardShortcut(.defaultAction)` + `keyboardShortcut(.cancelAction)` 链式叠加，可能只生效后者
- **修复**：改为 `.keyboardShortcut(.defaultAction)` + `.onExitCommand`（Esc），语义明确

### 9. AppNameMapper 缓存数据竞争 · commit（本轮）
- **风险**：后台扫描线程写静态字典
- **修复**：`NSLock` 保护 `nameCache`

### 10. 文案/显示精度 · commit `1c9a1d6`
- 确认弹窗「不可撤销」在废纸篓模式下矛盾 → 按模式动态显示
- 字体大小显示 `%.0f` 与 0.5 步进不符 → `%.1f`

---

## 二、实测验证记录

| 项目 | 方法 | 结果 |
| --- | --- | --- |
| 符号链接循环引用 | 构造 `loop_link → 父目录`，枚举测试 | ✅ 无死循环，`FileManager.enumerator` 默认不跟随符号链接目录 |
| 白名单边界匹配 | 5 用例（本身/子路径/WeChatData/WeChatHelper/无关） | ✅ 5/5 通过 |
| 树构建正确性 | 项目真实目录 3306 文件分层归类 | ✅ 顶层 6 节点，聚合大小正确 |
| 树构建性能 | 5 万文件 × 4 层压测 | ✅ 1.54s |
| dmg 完整性 | `hdiutil verify` + 挂载检查 | ✅ VALID，含 .app + Applications 别名 + icns |
| GUI 启动 | 冒烟测试 | ✅ 正常 |
| 编译 | `swift build` | ✅ 零警告（1 个 Swift 6 异步枚举器 warning，见下） |

---

## 三、剩余风险与已知限制

### Swift 6 兼容性（低）
- `DirectoryAnalyzer.swift:33` 有 1 个 warning：`enumerator` 的 `makeIterator` 在 async 上下文不可用（Swift 6 语言模式下会变 error）
- 当前 Swift 5.9 模式编译运行正常；若未来切 Swift 6 严格并发，需把枚举循环移入 `Task.detached` 或改同步包装

### 已知限制（设计取舍，非 bug）
- **系统级缓存可清理**：`~/Library/Caches/com.apple.*` 归为「系统」类可勾选删除，删除后对应系统组件会自动重建（已有文案提示）
- **取消扫描保留部分结果**：点「取消」后已统计的缓存项会保留在列表（语义为「停止」而非「放弃」）
- **目录分析跳过 .app 包内部**：`skipsPackageDescendants`，README 已说明
- **FDA 检测为启发式**：基于 TCC「伪装空目录」特性，理论上存在极端误判场景（概率极低，已通过扩充候选目录缓解）
- **目录分析树一次性构建**：5 万文件 1.5s 可接受；`List` + `OutlineGroup` 懒加载渲染，默认折叠下无渲染压力

### 待用户确认
- **README Release 链接**：已使用真实 GitHub 用户名 `GFredR`（`https://github.com/GFredR/CacheCleaner/releases`）

---

## 四、设计决策记录

| 决策 | 理由 |
| --- | --- |
| 不签名 + 右键打开分发 | 目标用户「能来 GitHub 找工具就不怕麻烦」；签名 $99/年等正经分发再投入 |
| 图标用 SF Symbols 矢量绘制 | AI 生成两次均带水印/圆角白边不可控；矢量几何精确、符合 HIG、可无限微调 |
| 图标自带圆角矩形（22.37% squircle） | 用户明确要求；与系统 mask 形状一致，跨场景（预览/网页/Dock）表现统一 |
| 收款码全图斜纹 + 底部条幅双水印 | 防裁剪；斜纹覆盖率 ~3% < QR L 级纠错 7% 下限，扫码无忧 |
| 清理实时复核运行状态 | 牺牲一次 NSWorkspace 查询（毫秒级），换取数据安全 |
| 白名单目录边界匹配 | 精确匹配目录本身及子路径，不误伤同级前缀目录 |

---

## 五、单元测试

> AGENTS.md 第九章要求覆盖 ViewModel 业务逻辑、Model 编解码、工具类核心方法。第四轮复查补齐。

**25 个测试用例，全绿**（`swift test`）：

| 测试文件 | 用例数 | 覆盖 |
| --- | --- | --- |
| `DirectoryTreeBuilderTests` | 5 | 嵌套聚合大小/文件数、文件夹排序、文件大小降序、空数组、**100 层深嵌套防栈溢出（回归上次崩溃）** |
| `ImportanceClassifierTests` | 10 | 7 条分类规则全覆盖 + 大小写 + Caches 覆盖优先级 |
| `CacheCleanerServiceTests` | 6 | 白名单目录边界（精确匹配/子路径/前缀误匹配防护/多入口/空集） |
| `DirectoryAnalyzerTests` | 4 | countFiles/analyze 一致性、空目录、**符号链接不跟随（实测防死循环）**、进度回调 |

CI 集成：`.github/workflows/build.yml` 已加 `swift test` 步骤（push/PR 自动跑）。

---

## 六、可访问性（Accessibility）

> AGENTS.md 第十一章要求所有可交互控件 `accessibilityLabel`。

已加标签：
- 缓存列表勾选按钮（动态：「勾选/取消勾选 + App 名」）
- 缓存分类图标（动态：分类名「系统/应用/沙盒/开发」）
- 缓存清理页/目录分析页齿轮按钮（「设置」+ Hint）
- 文件夹行右键菜单沿用 SwiftUI 自动生成的标签

---

## 七、代码健康度

- 源码 16 文件，分层清晰（Models / Services / ViewModel / Views）
- ViewModel 无超大文件（CacheCleanerModel 250 行、DirectoryAnalysisModel 190 行）
- 无强制解包风险点（`children!` 已于重写中移除）
- 清理/扫描均在后台执行，主线程仅 UI 状态更新
- 所有用户可见字符串为中文硬编码（i18n 计划见 README Roadmap）

---

## 八、第五轮审查（2026-12-16 · v1.2 之后）

> 审查范围：全部源码 / 测试 / 打包脚本 / 中英文词表 / README / ARCHITECTURE / SECURITY
> 基线：`swift build` 零警告，`swift test` 85 → **99 用例全绿**（新增 14 条回归）

### 已修复问题（按危险度）

| # | 问题 | 根因 | 修复 |
| --- | --- | --- | --- |
| 1 | 目录分析默认不丢废纸篓 | `DirectoryAnalysisView` 的 `@AppStorage("useTrash")` 默认写死 `false`；模型默认 `true` 但初始化不写 UserDefaults，新用户该键不存在 → 目录分析走永久删除 | 新增 `SafetyPreferences`（键名 + 默认值 true + `storedUseTrash()`），缓存清理模型与目录分析视图共用；`SafeDefaultsTests` 加回归 |
| 2 | 空间洞察切「重复文件」永远空列表 | Picker 先写 `model.mode`，`onChange` 再调 `switchMode(newMode)`，首行 `guard mode != newMode` 恒真提前返回 → 从不补扫 | `mode` 改为 `private(set)`，Picker 用自定义 Binding 调 `selectMode(_:)`；记录 `completedModes`，已扫描模式（含空结果）直接展示缓存不重复扫 |
| 3 | 空间洞察删除失败项计入释放量 | `trashFiles` 在 `trashItem` 之前累加 `freed` | 仅成功后累计 `trashedBytes`；`DeleteReport` 改名为移入废纸篓量，失败项只进 `failedPaths` |
| 4 | 按应用组头勾选带走谨慎项 + 体积重复累加 | `toggleGroup` 遍历 `group.items` 未过滤 `isCautious`；部分选中后 else 分支对所有项 `+= size` | 仅对 `!isCautious` 的项批量勾选/统计三态；补齐时只累加未选项；组头注明「谨慎项需手动勾选」；加两条回归测试 |
| 5 | 旧扫描任务回写覆盖新状态 | 三段异步扫描均无代次校验；取消分支还显式写 `isScanning = false` | 三个 ViewModel 引入 `scanGeneration`，所有 MainActor 写回/进度回调先校验代次；取消/重扫安全 |
| 6 | 释放量口径失真 | 部分删除按整目录 `before` 计；移入废纸篓不算释放却写「已释放」；取消时未处理项被当成功移除 | `removeContents` 按顶层条目实际删除字节累计；`CleanResult` 拆分 `freedBytes` / `trashedBytes`；新增 `cancelledPaths`；清理历史与报告分列；旧历史记录解码兼容 |
| 7 | 主线程 I/O 与 O(n²) 枚举 | `startScan` 的 `Task` 继承 `@MainActor`，候选发现与 `AppNameMapper`（逐 bundle id 全量遍历 App 且未命中不缓存）都在主线程；`DirectoryAnalyzer` 每文件 `realpath` | 候选发现 + 显示名解析移入 `Task.detached`；`AppNameMapper` 一次建全表并加锁；根路径分量预计算，仅首次不匹配才回退 realpath |
| 8 | 国际化缺口 | 29 条界面字面量无词条；动态拼接文案以 `String` 传 `Text` 不走查表；中英表各有 1 条对方没有的键 | 补齐 77 条键（两表 145 → 221 键，键集合一致）；动态文案统一 `.localized` / `String(format:)` 查表；`LocalizationTests` 增加键集合一致、未翻译检测、代表 key 校验 |
| 9 | 版本/文档不同步 | `make-dmg.sh` 写死 1.1.1；README 测试数 75、行数 5,900、dmg 链接 1.1；ARCHITECTURE 仍称目录分析为平面列表；SECURITY 扫描范围未含 AI 产物 | `make-dmg.sh` 从 `build-app.sh` 读取 VERSION；版本升至 1.2.1；同步 README / CONTRIBUTING / ARCHITECTURE / SECURITY / 本文件，新增 `docs/release-notes-v1.2.1.md` |
| 10 | 零碎缺陷 | 标题错字「删除到大文件废纸篓？」；扫描错误弹「清理失败」；`SpaceInsightModel.errorMessage` 死代码；分组 `expanded` 恒 true；白名单跳过算可重试；`selectedSkippedCount` 漏白名单；设置页加白名单不刷新徽标；清理历史仅 `onAppear` 刷新；目录分析「更换目录」直接改字段 | 逐项修复并补回归测试（详见 `docs/问题修复记录.md` 修复 29–40） |

### 测试与验证

| 项 | 结果 |
| --- | --- |
| `swift build` | ✅ 零警告 |
| `swift test` | ✅ **99/99 通过**（新增 SpaceInsightModelTests 3、Service 2、AppGroup 2、SafeDefaults 1、DirectoryAnalysisModel 1、CleanHistory 2、Localization 3） |
| 中英词表 | ✅ 各 221 键，键集合完全一致，英文无照抄中文 |
| 已知限制 | 移至文末/ARCHITECTURE §5：废纸篓空间清空后才释放；目录分析跳过 .app 包内部等 |


---

## 九、工程结构迁移：SwiftPM → 标准 Xcode 工程（2026-12-16）

### 背景

项目原为 SwiftPM 包（`Package.swift` + `build-app.sh` 用 `swift build` 手工组装 `.app`）。要求在 Xcode 中按标准 App 工程打开、Run、Test。

### 迁移内容

| 项 | 迁移前 | 迁移后 |
| --- | --- | --- |
| 工程文件 | `Package.swift` | `CacheCleaner.xcodeproj`（共享 scheme）+ `project.yml`（XcodeGen 描述，入库） |
| Target 结构 | 1 个可执行 target | `CacheCleanerCore.framework`（全部业务/视图）+ `CacheCleaner` app（仅入口 + 资源）+ `CacheCleanerTests`（非宿主单测） |
| App 元数据 | `build-app.sh` 内嵌 heredoc 生成 Info.plist | `Sources/CacheCleaner/Info.plist`（版本/包名/部署目标由构建设置注入） |
| 图标 | `build-app.sh` 用 sips + iconutil 临时生成 icns | `Sources/CacheCleaner/Resources/Assets.xcassets/AppIcon.appiconset`（10 个尺寸），`ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon` |
| 本地化 | SPM resources（`Bundle.module`） | `.lproj` 留在 App 主 bundle；测试 target 也编入词表，测试用 `Bundle(for:)` |
| 测试 | `swift test`（SPM 自动生成资源访问器） | `xcodebuild test`（`@testable import CacheCleanerCore`，无 `TEST_HOST`） |
| 打包 | `swift build --arch arm64 --arch x86_64` + 手工 cp | `xcodebuild -configuration Release ARCHS="arm64 x86_64"` + `ditto` + 硬校验（`.lproj`/框架/双架构/版本） |
| DMG 版本 | 从 `build-app.sh` 文本 grep | 从已构建 App 的 `Info.plist` 读取 |
| 产物校验 | 只按 UTF-8 文本读 `.strings` | `PropertyListSerialization` 兼容二进制 plist（Xcode 编译产物），文本格式回退兼容 |
| CI | `swift build` / `swift test` | `xcodebuild build` / `xcodebuild test` |

### 关键决策

- **宿主测试（TEST_HOST）改为非宿主 + framework**：实测宿主单元测试会启动完整 App，而 App 启动后的 `PermissionService` 检测及无 GUI/未授权测试会话下，测试运行器在建立连接前挂起（`The test runner hung before establishing connection`；空白最小工程同样复现，确认与业务代码无关）。改为 Core framework 后单测独立运行、无需启动 App，行为与原 SwiftPM 测试一致。
- **资源归属**：`NSLocalizedString` 与 SwiftUI `LocalizedStringKey` 默认查主 bundle，因此 `.lproj` 与 `Assets.xcassets` 必须属于 App target，而非 Core framework。
- **公开 API 最小化**：App 入口只需 `CacheCleanerModel`（`public init`）、`ContentView`、`SettingsView`、`AppearanceMode`（`colorScheme` / `nsAppearance`）；其余类型保持 internal。

### 验证

| 项 | 结果 |
| --- | --- |
| `xcodebuild ... build`（Debug） | ✅ 零源码警告（仅 Xcode 工具链的 appintents 元数据提示） |
| `xcodebuild ... test` | ✅ **99/99 通过**（12 个测试类，xcresult 统计与输出一致） |
| `./build-app.sh` | ✅ 产出版本 1.2.1 / `CFBundleVersion` 4 / 架构 `x86_64 arm64` / ad-hoc 签名 |
| `verify-app-bundle.swift`（Xcode 构建产物与旧文本产物） | ✅ localizations `["en","zh-Hans"]`，中英各 221 条，探针 key 命中 |
| `codesign --verify --deep --strict` | ✅ valid on disk / satisfies its Designated Requirement |
| 启动冒烟（直接执行 Release App 二进制） | ✅ 4 秒内存活，内嵌 `CacheCleanerCore.framework` 正常加载 |

---

## 十、开发者缓存功能审查（2026-12-24 · v1.3.0）

> 审查范围：未提交的开发者缓存改动（`DevCacheScanner.swift` / `DevCacheScannerTests.swift` / `CacheScanner.swift` / 文档）
> 基线：修复后 `xcodebuild build` 零警告，`xcodebuild test` **109/109 通过**

| # | 问题 | 根因 | 修复 |
| --- | --- | --- | --- |
| 1 | 工作区无法编译 | 新增 `DevCacheScanner.swift` 未进 `CacheCleaner.xcodeproj`（未重新 `xcodegen generate`），`CacheScanner.swift` 报 cannot find 'DevCacheScanner' in scope | 重新生成工程，确认 `DevCacheScanner` 进入 Core 与测试 target |
| 2 | 新增测试失败 | `testDiscoverySkipsRegularFiles` 往 `tmp/.npm/_cacache` 写文件前未创建 `.npm` 目录（NSCocoaErrorDomain 4） | 测试先 `createDirectory(.npm)` 再写普通文件 |
| 3 | 开发者缓存「运行中」判定错位 | 模型按 `category == .developer ? xcodeRunning` 一刀切：Xcode 开着时 Gradle/Maven/uv/CocoaPods/npm 全标运行中并被排除出勾选；清理服务实时复核又判不在运行 → 文案与实际行为矛盾 | 新增 `CacheScanner.isCandidateInUse`：仅 Xcode 自身缓存（DerivedData + `DevCacheScanner.xcodeGroupID`）跟随 Xcode 状态；其余开发者缓存固定 false；新增测试覆盖 5 类非 Xcode 工具与 Xcode 未运行场景 |
| 4 | `.m2/repository` 标 safe 有误删风险 | Maven 本地仓库含 `mvn install` 本地产物，无远端可重下 | 规则改 `isSafe: false`（谨慎），注释/文档同步，新增 `testMavenRepositoryIsCautious` |

### 文档与版本同步

- 版本 1.2.1 → **1.3.0**（`CURRENT_PROJECT_VERSION` 4 → 5），`project.yml` / `xcodeproj` 同步；新增 `docs/release-notes-v1.3.0.md`。
- README（最近更新 / 功能说明 / 109 测试 / 约 5,400 行 / 安装包名 / v1.3.0 版本历史 / 项目结构）、CONTRIBUTING（109）、ARCHITECTURE（职责、版本号、已知限制）、SECURITY 中英（开发者缓存扫描范围与禁区）同步。
- v1.2.1 GitHub Release 已发布（DMG + sha256 资产）。

### 验证

| 项 | 结果 |
| --- | --- |
| `xcodebuild ... test` | ✅ 109/109（`DevCacheScannerTests` 8 → 10 条） |
| `./build-app.sh` | ✅ 1.3.0 / build 5 / `x86_64 arm64` / ad-hoc |
| `verify-app-bundle.swift` | ✅ 中英文词表可用 |


---

## 十一、v1.3.0 后续微调（2026-12-25 · 已随 v1.4.0 发布）

| # | 变更 | 说明 |
| --- | --- | --- |
| 1 | 开发者缓存条目显示名细分 | Xcode 的 4 条缓存此前在「按目录」视图都叫「Xcode」，只能靠路径区分。现每条规则带本地化显示名（如「Xcode · 文档缓存」「Xcode · iOS 真机符号」）；「按应用」组名通过 `DevCacheScanner.toolName(forGroupID:)` 回落到工具名，AI 产物等其他来源不变 |
| 2 | CI 增加 `timeout-minutes: 30` | hosted macOS runner 偶发排队无分配（runner_id=0）被 15 分钟取消；显式上限避免悬挂 |
| 3 | `build-app.sh` 版本一致性校验 | 产物版本必须与 `project.yml` 的 `MARKETING_VERSION` 一致，防止升版漏改导致发布错位 |
| 4 | 测试 109 → 111 | `DevCacheScannerTests.testDisplayNamesDistinctAndToolNameMappingConsistent`（显示名唯一 + 组名映射）；`AppGroupTests.testDevCacheGroupUsesToolName`（组名回落回归） |

### 验证

- `xcodebuild ... test`：**111/111 通过**，零源码警告
- `bash -n build-app.sh` 语法通过；workflow YAML 解析通过


---

## 十二、重复文件检测三项增强（2026-12-25 · 已随 v1.4.0 发布）

| # | 增强 | 实现要点 |
| --- | --- | --- |
| 1 | 三级漏斗加速 | size 粗分组 → 首/尾 4KB 采样哈希（长度入哈希防「头尾同、中段异」误判）→ 仅采样相同的做全量 SHA-256；≤8KB 小文件采样即全量免二次读。同尺寸不同内容的文件绝大多数在采样阶段被排除，全量 IO 大幅减少 |
| 2 | 判重最小体积阈值 | 默认 ≥1MB（可选 10MB / 100MB / 不限）；小于阈值的同尺寸文件不参与哈希，仅报告「另有 N 个小于阈值的小文件疑似重复」；改阈值 → 完成标记失效 → 立即重扫 |
| 3 | 智能保留建议 | `DuplicateKeepAdvisor` 纯函数：不在缓存/临时/废纸篓目录（+2）> 修改时间新（+1，可并列）> 无副本标记（+1），平分按路径字典序稳定；「清理多余副本」改为保留建议项，组内绿色标记「建议保留」，确认弹窗显示保留文件名 |
| 4 | 测试 111 → 118 | 采样漏斗（真重复可检出 / 采样陷阱不误判）、阈值过滤与跳过计数、Advisor 三用例、阈值重扫与清理保留回归 |

### 验证

- `xcodebuild ... test`：**118/118 通过**，零源码警告


---

## 十三、应用卸载与残留清理（2026-12-25 · 已随 v1.4.0 发布）

### 设计红线（测试钉死）

1. **强制废纸篓**：卸载执行器不走「永久删除」开关，App 本体与关联数据一律 `trashItem`（用户数据可恢复是最后保险）
2. **`com.apple.*` 红线**：系统自带应用（含 Xcode）绝不提供卸载；其目录绝不上报残留
3. **谨慎项分级**：沙盒容器（`Containers/*/Data` 是用户文档数据）、按显示名精确匹配的目录（vendor 可能共享）、Group Containers 标谨慎，默认不勾选
4. **残留保守判定**：只上报形如 bundle id 的孤儿目录（名字含点号）；无点号 vendor 目录（如 `Application Support/Google`）即使 App 已卸载也不上报；命中已安装 App bundle id/名称的一律不算残留
5. **白名单全局生效**：执行层逐条目检查（`CacheCleanerService.isWhitelisted`）

### 实现

| 组件 | 职责 |
| --- | --- |
| `Models/AppUninstall.swift` | `InstalledAppInfo` / `AppRelatedItem` / `RelatedKind`（10 类关联数据，displayName 本地化） |
| `Services/AppUninstallScanner.swift` | 两层发现 App、关联数据规则表（12 条）匹配、残留判定（`orphanSources` 9 类来源 + `isOrphanCandidate`）、体积每批 8 个并发统计 |
| `Services/AppUninstallService.swift` | 执行器：逐条目 `trashItem`、白名单跳过、单条失败不中断、回报 `trashedURLs` |
| `ViewModel/AppUninstallModel.swift` | 扫描代次守卫、默认勾选安全项、卸载/清理流程、报告、清理历史（新增 `.appUninstall` 来源） |
| `Views/AppUninstallView.swift` | 新 Tab：已安装 / 残留两模式，App 行展开关联数据勾选，确认弹窗显示保留/谨慎项数量 |

### 测试与验证

| 项 | 结果 |
| --- | --- |
| `xcodebuild ... test` | ✅ **130/130 通过**（新增 AppUninstallScannerTests 7 + Service/Model 5），零源码警告 |
| 覆盖点 | 发现两层 .app、bundle id 去重、破损 stub 跳过、com.apple 红线、关联匹配与谨慎标记、残留判定（vendor 目录豁免）、执行器字节统计/白名单/失败、模型谨慎项保护与列表更新 |
| 冒烟 | Debug App 启动存活（新 Tab 渲染正常） |

## 十四、启动项管理（2026-12-26 · 已随 v1.4.0 发布）

### 设计红线（测试钉死）

1. **只收 launchd 约定位置**：`~/Library/LaunchAgents`（用户代理）、`/Library/LaunchAgents`（全局代理）、
   `/Library/LaunchDaemons`（守护进程）三类 `.plist`，不做模糊猜测；子目录与非 `.plist` 文件不收
2. **`com.apple.*` 红线**：按 Label 与文件名双判，只计数（systemCount）绝不列出——系统组件不可动
3. **失效判定从严**：plist 损坏解析不出 → 失效；程序路径不存在 → 失效；
   Program 与 ProgramArguments 都解析不出 → **不猜、不算失效**（正常项，需手动勾选）
4. **默认只勾选失效项**：正常启动项移除会改变应用行为，必须用户逐条手动勾选
5. **移除 = `.plist` 移入废纸篓**（强制，复用 `AppUninstallService.trash`，白名单生效）：
   可恢复；launchd 在重启/注销后才不再拉起——UI 文案明说，不谎称立即生效
6. **不提权**：root 所有的全局/守护进程 plist 移除失败时，失败路径如实进报告
7. **不解析 BTM**：新版 macOS「登录项」存储为未公开二进制格式，不解析、不猜测（ARCHITECTURE 已知限制有说明）

### 实现

| 组件 | 职责 |
| --- | --- |
| `Models/StartupItem.swift` | `StartupDomain`（三类域 + `isCautious` + 帮助文案 + `url(for:home:)`）、`StartupItem`（Label/程序/RunAtLoad/KeepAlive/Disabled/失效） |
| `Services/StartupItemScanner.swift` | `scanAll(domainPaths:)`（测试可注入，不碰真实系统目录）、单域扫描、plist 解析（`parsePlist`）、程序路径解析（`programPath`）、`.app` 内程序反推 App 名、失效项靠前排序 |
| `ViewModel/StartupItemModel.swift` | 扫描代次守卫、默认勾选失效项、`removeSelected`（复用 `AppUninstallService.trash`）+ 报告 + 清理历史（新增 `.startupItems` 来源） |
| `Views/StartupItemView.swift` | 新 Tab：全部/三类域筛选、状态徽标（失效/已禁用/开机自启/常驻/谨慎）、确认弹窗列谨慎项、失效项显示缺失程序路径 |

### 测试与验证

| 项 | 结果 |
| --- | --- |
| `xcodebuild ... test` | ✅ **145/145 通过**（新增 StartupItemScannerTests 15 条），零源码警告 |
| 覆盖点 | plist 全字段解析、ProgramArguments 回落与 Program 优先、损坏 plist → 失效 + Label 回落文件名、程序缺失/存在、无程序信息不猜、`.app` 路径反推 App 名（含嵌套 vendor）、纯路径不反推、com.apple Label/文件名红线、域谨慎标记、域 URL、跨域发现与排序、非作业文件不收、域间取消、状态标记与路径 |
| 冒烟 | Debug App 启动存活 5 秒、无 stderr 输出 |

## 十五、空间可视化与相似图片（2026-12-28 · 已随 v1.4.0 发布）

### 设计红线（测试钉死）

1. **相似 ≠ 相同**：相似图片判定是感知级（dHash + 亮度护栏），UI 明确提示「字节级完全相同请用重复文件模式」；
   清理每组保留一张（建议项），其余强制走废纸篓
2. **纯色图护栏**：dHash 对纯色图全为 0 位（纯黑 vs 纯白距离 0），平均亮度差 > 24 一律不判相似——
   `testSolidBlackAndWhiteNotGrouped` 钉死
3. **坏文件绝不误报**：损坏 / 伪装扩展名的「图片」在指纹阶段解不出图即跳过
4. **treemap 只读**：可视化不提供勾选与清理（避免点错 tile 直接删文件）；tile 上限 100、超出合并「其余」块
5. **treemap 布局纯函数**：铺满 / 不重叠 / 面积守恒 / 确定性（乱序输入同结果）全部测试钉死

### 实现

| 组件 | 职责 |
| --- | --- |
| `Services/SimilarImageScanner.swift` | 指纹（CGImageSource 缩略图 → 17×16 灰度 → dHash 256 位 + 平均亮度）、相似判定（汉明 ≤ 20 且亮度差 ≤ 24）、贪心分组、`SimilarImageKeepAdvisor`（像素最多 > 文件最大 > 路径字典序）、`ImageThumbnailStore` 缩略图缓存 |
| `Services/TreemapLayout.swift` | `SquarifiedTreemap.layout` 纯函数：Bruls 论文方向（行铺在剩余矩形**短边**一侧）、行内贪心并项 |
| `ViewModel/SpaceInsightModel.swift` | 第三模式 `.similar`：阈值独立（`similarMinBytes` 默认 100KB 可调）、代次守卫复用、`cleanupSimilarGroup`（保留建议项、失败者留在组里） |
| `Views/SpaceInsightView.swift` | 相似图片列表：缩略图 + 像素尺寸 + 体积 + 建议保留标记 + 清理确认弹窗 |
| `Views/DirectoryTreemapView.swift` | treemap 视图：面包屑 + 上级按钮 + 点击下钻 + 悬停信息栏 + 文件 tile 点击 revealInFinder |
| `ViewModel/DirectoryAnalysisModel.swift` | 新增 `revealInFinder`（只读动作） |

### 实测踩坑（已修）

- **treemap 行方向写反**：初版把行铺在剩余矩形**长边**一侧，扁平剩余矩形被切成几像素高的横条
  （长宽比 49–74）——标准算法应铺在**短边**一侧（宽 ≥ 高时行为纵向条带）；改为论文方向后
  长宽比回到常规范围，铺满/不重叠/面积守恒不变
- 枚举不能 `init`：`SimilarImageScanner` 扫描入口改 static
- 测试夹具 URL 与枚举根差一个 `/private` 前缀（`/var` → `/private/var` 符号链接）：
  断言两侧 `resolvingSymlinksInPath()` 后比较
- 逐像素测试夹具：CoreGraphics 灰度上下文现场生成 PNG（ImageIO 写出），不依赖资源文件

### 测试与验证

| 项 | 结果 |
| --- | --- |
| `xcodebuild ... test` | ✅ **165/165 通过**（新增 SimilarImageScannerTests 12 + SquarifiedTreemapTests 8），零源码警告 |
| 覆盖点 | 相同副本分组、不同分辨率同图分组、纯黑/纯白护栏、棋盘 vs 渐变不误判、嵌套目录、坏文件/伪装扩展名跳过、阈值排除与计数、保留建议三级排序、汉明距离；treemap 铺满、不重叠、边界、确定性、面积守恒（±1%）、长宽比上界、零/负尺寸过滤 |
| 冒烟 | Debug App 启动存活 5 秒、无 stderr 输出 |

