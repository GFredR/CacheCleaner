# CacheCleaner 架构说明

本文档描述 CacheCleaner 的整体架构、模块职责与核心数据流，供后续扩展与维护参考。

## 1. 总体分层

```
┌─────────────────────────────────────────────────────────┐
│  Views（SwiftUI 视图层）                                  │
│  ContentView(Tab) / CacheCleanerView / DirectoryAnalysis │
│  View / CacheRowView / SettingsView                      │
├─────────────────────────────────────────────────────────┤
│  ViewModel（状态与业务编排）                               │
│  CacheCleanerModel       目录分析                        │
│  DirectoryAnalysisModel                                  │
├─────────────────────────────────────────────────────────┤
│  Services（服务层：文件系统 / 权限 / 命名映射）             │
│  CacheScanner  CacheCleanerService  DirectoryAnalyzer    │
│  PermissionService  AppNameMapper                        │
├─────────────────────────────────────────────────────────┤
│  Models（领域模型 + 规则）                                 │
│  CacheItem  ImportanceLevel(分类器)                       │
└─────────────────────────────────────────────────────────┘
```

依赖方向自上而下，视图层只依赖 ViewModel，ViewModel 只依赖 Services / Models，无反向依赖。

## 2. 模块职责

### Models

| 文件 | 职责 |
| --- | --- |
| `CacheItem.swift` | 缓存清理页的单条缓存：URL、名称、分类（`displayName` 本地化标签）、大小、运行中/白名单/谨慎标记 |
| `ImportanceLevel.swift` | 三级重要性（绿/黄/红）+ `ImportanceClassifier` 集中式分类规则 |
| `DirectoryNode.swift` | 目录树节点 + `DirectoryTreeBuilder`（O(n·depth) 分组建树） |
| `CleanHistory.swift` | 清理历史条目（`freedBytes` 永久释放 / `trashedBytes` 移入废纸篓分开统计，旧记录解码兼容）+ UserDefaults 持久化与变更通知 |
| `AppearanceMode.swift` | 外观模式（跟随系统/浅色/深色）与本地化标签 |
| `AppUninstall.swift` | 应用卸载的模型：`InstalledAppInfo`（App + 关联数据）、`AppRelatedItem`、`RelatedKind`（本地化显示名） |
| `StartupItem.swift` | 启动项的模型：`StartupDomain`（三类 launchd 域 + 谨慎标记 + 帮助文案）、`StartupItem`（Label/程序/状态标记/失效判定） |

### Services

| 文件 | 职责 | 关键点 |
| --- | --- | --- |
| `CacheScanner.swift` | 发现缓存根目录 + AI 产物 + 开发者缓存；递归统计大小；`isCandidateInUse` 判定运行中 | `enumerator` 遍历，跳过符号链接；`Task.detached` 后台并行；Xcode 自己的缓存才跟随 Xcode 运行状态 |
| `AIArtifactScanner.swift` | AI 工具遗留产物规则表与发现（v1.2） | 只收已知存在的目录；会话记录标 cautious；禁区见 `AIArtifactScannerTests` |
| `DevCacheScanner.swift` | 开发者缓存规则表与发现（Xcode 文档/预览/真机符号、Gradle/Maven/uv/CocoaPods/npm 仓库缓存） | 只收已知存在的目录；重建耗时的 DeviceSupport 类与含本地产物的 Maven 仓库标 cautious；禁区（Archives / CoreSimulator / .android）见 `DevCacheScannerTests`；`xcodeGroupID` 标记 Xcode 自身缓存组；条目显示名按子目录细分（本地化），`toolName(forGroupID:)` 供「按应用」组名回落 |
| `AppUninstallScanner.swift` | 应用卸载扫描：/Applications 两层发现、关联数据规则表匹配、残留（孤儿目录）判定、体积并发统计 | bundle id 精确/名称精确/组容器包含三种匹配；`com.apple.*` 红线；残留只收 bundle id 样式目录名；红线与判定见 `AppUninstallScannerTests` |
| `AppUninstallService.swift` | 应用卸载执行：App 本体 + 关联数据逐条移入废纸篓 | **强制废纸篓**（不受「永久删除」开关影响）；白名单跳过；单条失败不中断 |
| `StartupItemScanner.swift` | 启动项扫描（v1.3.0 后续增强）：三类 launchd 域的 `.plist` 解析、失效判定、`com.apple.*` 红线 | Program 优先、ProgramArguments 首个非选项参数回落；两者都无则**不猜**（不算失效）；plist 损坏 → 失效；程序不存在 → 失效；`.app` 内程序反推 App 名；`domainPaths` 可注入（测试不碰真实系统目录） |
| `SimilarImageScanner.swift` | 相似图片扫描（v1.3.0 后续增强）：17×16 灰度 dHash 指纹 + 平均亮度护栏 + 贪心分组；`SimilarImageKeepAdvisor` 保留建议（像素最多 > 文件最大 > 路径字典序）；`ImageThumbnailStore` 行缩略图缓存 | 相似判定：汉明距离 ≤ 20 **且**亮度差 ≤ 24（纯色图 dHash 全 0 位，护栏拦纯黑/纯白误判）；缩略图走 `CGImageSourceCreateThumbnailAtIndex` 不解码全图；损坏/伪装扩展名解不出图即跳过；`LargeFileScanner.forEachRegularFile`（internal）复用同一枚举口径 |
| `TreemapLayout.swift` | squarified treemap 布局纯函数（v1.3.0 后续增强） | Bruls 论文方向：行铺在剩余矩形**短边**一侧、行内贪心并项（最差长宽比不再变优即截行）；铺满/不重叠/面积守恒/确定性见 `SquarifiedTreemapTests` |
| `CacheCleanerService.swift` | 执行缓存清理 | 只删目录**内容**保留目录；支持废纸篓；跳过运行中/白名单；前缀匹配 |
| `DirectoryAnalyzer.swift` | 递归扫描任意目录，逐文件分类 | `enumerator` + resourceValues；进度回调；取消支持 |
| `PermissionService.swift` | 检测完全磁盘访问权限 | TCC 目录伪装为空的特性：能枚举出受保护目录内容即已授权 |
| `AppNameMapper.swift` | bundle id → App 显示名 | 枚举 `/Applications` 等读 Info.plist，结果缓存 |

### ViewModel

| 文件 | 职责 |
| --- | --- |
| `CacheCleanerModel.swift` | 扫描状态机、勾选集合、清理报告、白名单 CRUD（UserDefaults） |
| `DirectoryAnalysisModel.swift` | 目录扫描状态、按等级统计、绿色项默认勾选、文件级清理 |
| `SpaceInsightModel.swift` | 空间洞察：大文件 Top 榜 / 重复文件组（三级漏斗 + 阈值 + 保留建议）、勾选与清理 |
| `AppUninstallModel.swift` | 应用卸载：代次守卫扫描、默认勾选安全项、卸载/残留清理（强制废纸篓）+ 报告 + 历史 |
| `StartupItemModel.swift` | 启动项：代次守卫扫描、**默认只勾选失效项**、移除（`.plist` 强制废纸篓，复用 `AppUninstallService.trash`）+ 报告 + 历史(.startupItems) |

设置项（`skipRunningApps` / `useTrash` / 白名单）持久化在 `UserDefaults`：
- `skipRunningApps`、`useTrash`、`forceTrashForSystem` 布尔 —— 键名与默认值（全为 `true`）统一定义在 `AppSupport.swift` 的 `SafetyPreferences`，缓存清理页（`CacheCleanerModel`）与目录分析页（`@AppStorage(SafetyPreferences.useTrashKey)`）必须共用，禁止任一处另写默认值
- `whitelist` 字符串数组（路径前缀，目录边界匹配）
- `cleanHistory` JSON（最多 50 条，`CleanHistoryEntry` 兼容没有 `trashedBytes` 的旧记录）

## 3. 核心流程

### 3.1 缓存清理流程

```
用户点击「重新扫描」
  └─ CacheCleanerModel.startScan()
       ├─ 快照 whitelist / 运行中 bundle id 集合（避免扫描过程中变化）
       ├─ CacheScanner.discoverCandidates()
       │    ├─ ~/Library/Caches/*                → .application / .system
       │    ├─ ~/Library/Containers/*/Data/Library/Caches → .sandbox
       │    ├─ ~/Library/Developer/Xcode/DerivedData/*     → .developer
       │    ├─ AIArtifactScanner.discoverAIArtifacts()     → .ai（规则表命中且真实存在的目录）
       │    └─ DevCacheScanner.discoverDevCaches()         → .developer（规则表命中且真实存在的目录）
       ├─ 后台 detached：discoverCandidates + AppNameMapper 显示名全表解析（不阻塞主线程）
       ├─ 按 8 个一批 withTaskGroup 并行统计大小（可取消）
       ├─ 过滤空缓存，标记运行中/白名单/谨慎
       └─ 按大小降序发布到 UI（全部写回均校验扫描代次 scanGeneration）

用户勾选 → 点击「清理所选」
  └─ CacheCleanerService.clean(items:toTrash:skipRunning:whitelist:)
       ├─ 跳过运行中 / 白名单项（白名单跳过不计入可重试）
       ├─ 删除目录内容（或移入废纸篓）；按顶层条目统计成功删除的字节
       ├─ 中途停止：未处理项记入 cancelledPaths，保留在列表与勾选中
       └─ 返回 freedBytes（永久释放）/ trashedBytes（移入废纸篓）/
          失败与部分删除清单 → 生成清理报告（区分两种口径）
```

#### AI 产物（v1.2）

规则表驱动（`AIArtifactScanner.rules`）：只收「有名有姓」的已知路径，命中且真实存在才入列表。
覆盖国际工具（Claude Code/桌面版、Cursor、Windsurf、Trae、Codex CLI、Gemini CLI、Aider、Hugging Face）
与国产工具（WorkBuddy、豆包、CodeBuddy、千问 Code；`.trae/chat` 会话目录）。
- **safe（绿）**：shell 快照、statsig、日志、Electron Cache/GPUCache、Hugging Face 模型缓存等可再生内容
- **cautious（橙，`isCautious` 标记）**：对话/会话记录（`.claude/projects`、`.codex/sessions`、`.trae/chat`）——
  删后不可恢复，行内带「谨慎」徽标，**`selectAllSafe()` 不勾选**，仅用户手动勾选才清理
- **禁区（测试钉死，永不入表）**：`~/.workbuddy`（配置与记忆）、`~/.ollama`、`~/.ssh`、`.claude.json`、
  `.claude/settings|agents|commands|skills|mcp`、豆包主 Profile（`Application Support/Doubao/Default`）、
  WorkBuddy 登录态（Session Storage / WebStorage / User）、各工具的扩展/配置目录（`~/.cursor` 等整体）
- 列表条目名用工具名（如「Claude Code」），「按应用」聚合按规则表的 `groupID`（`ai:*` 命名空间）归并

### 3.2 目录分析流程

```
用户拖入目录 / NSOpenPanel 选择
  └─ DirectoryAnalysisModel.analyze(url)
       └─ DirectoryAnalyzer.analyze(url:onProgress:)
            ├─ enumerator 递归（skipsPackageDescendants，跳过符号链接）
            ├─ 逐文件：resourceValues 取大小 + ImportanceClassifier.classify(url:)
            └─ 进度回调（每 50 个文件）

扫描完成
  ├─ 按等级倒序（红→黄→绿）、同级按大小降序
  ├─ 默认勾选全部绿色（可清理）项
  ├─ 统计卡：红/黄/绿数量与大小
  └─ 旧扫描任务的进度/结果回调按 scanGeneration 丢弃；「更换目录」调用 reset() 清空全部派生状态

用户点击「清理可清理项」
  └─ DirectoryAnalysisModel.cleanSelected(useTrash:)
       ├─ 白名单命中项跳过并告知
       ├─ removeItem 或 trashItem（useTrash 默认来自共享 SafetyPreferences，为 true）
       ├─ 永久删除计入 freedBytes；移入废纸篓计入 trashedBytes
       └─ 移除已删条目，生成报告（废纸篓模式提示「清空废纸篓后释放」）
```

### 3.3 权限检测流程

```
PermissionService.hasFullDiskAccess()
  ├─ 依次检查 ~/Library/Messages、~/Library/Mail、
  │   ~/Library/Containers/com.apple.Safari、~/Library/Application Support/com.apple.TCC
  ├─ 任一受保护目录「存在且能枚举出内容」→ 已授权
  └─ 全部不存在或为空 → 未授权（UI 显示引导横幅）
```

原理：TCC 对未授权进程把受保护目录**伪装成空目录**（`fileExists` 为 true、枚举为空），
因此能枚举出真实内容即可判定已授权。该检测存在极少数误判可能（如目录确实为空），
UI 提供「重新检测」手动兜底。

## 4. 关键设计决策

| 决策 | 理由 |
| --- | --- |
| 标准 Xcode 工程（`CacheCleaner.xcodeproj` + XcodeGen `project.yml`） | 直接 `open CacheCleaner.xcodeproj` 即可在 Xcode Run / Test / Archive；`project.yml` 集中 target、版本号、Bundle ID 与资源归属，避免手改 `project.pbxproj`；生成的工程文件入库，克隆即可用 |
| 业务代码放 `CacheCleanerCore.framework` | 单测可不设宿主直接链接 Core 运行（不启动 App、不触发完全磁盘访问权限弹窗，CI 与无 GUI 会话稳定）；App target 只剩 `@main` 入口与资源。资源必须留在 App 主 bundle：`NSLocalizedString` / SwiftUI `Text` 默认查主 bundle |
| 非沙盒 + 手动授权 | 沙盒 App 无法访问其他 App 的缓存目录，必须非沙盒 + FDA |
| 删内容不删目录 | 缓存目录本身多为 App 预建，保留目录避免运行中 App 因句柄/重建异常 |
| 只删「内容」+ 白名单 + 跳过运行中 | 三重防线，把误删风险压到最低 |
| 分类规则集中单文件 | 规则是产品核心参数，集中便于调整与测试 |
| 扫描批次并行（8 个） | 兼顾吞吐与文件系统 I/O 压力 |
| App 启动显式激活 + 单窗口 | `AppDelegate` 保留 `setActivationPolicy(.regular)` / `activate`（兼容命令行直接执行二进制）；`Window` 场景禁止 Cmd+N 多开，所有窗口共享同一 model |

### 3.4 空间洞察流程（v1.1 / v1.2.1）

```
SpaceInsightView Picker（自定义 Binding，不直接写 model.mode）
  └─ SpaceInsightModel.selectMode(_:)
       ├─ mode 变化；若该模式尚未完成过扫描 → cancelScan + startScan
       ├─ 已扫描过的模式（即使结果为空）直接展示缓存，不重复扫描
       └─ 扫描结果按 scanGeneration 校验后才写回（取消/切换不会串台）
删除大文件 / 清理多余副本
  └─ trashFiles（detached）：仅 trashItem 成功后才累计 trashedBytes
       └─ DeleteReport 显示移入废纸篓数量与字节数（不算作已释放）
```

### 3.5 重复文件判重与保留建议（v1.3.0 后续增强）

```
LargeFileScanner.scanDuplicates（三级漏斗，全部后台 detached）
  ├─ 第一级：size 粗分组（同 size ≥2 才进入下一级）
  ├─ 第二级：首/尾 4KB 采样哈希（长度入哈希）粗筛；≤8KB 小文件采样即全量，免二次读
  ├─ 第三级：仅采样相同的文件做全量 SHA-256 精确判重
  └─ 体积阈值（SpaceInsightModel.duplicateMinBytes，默认 1MB）：
       小于阈值的同尺寸文件不参与哈希，只报告「疑似重复被跳过 N 个」（DuplicateScanResult.ignoredSmallFiles）；
       改阈值 → completedModes 移除 .duplicates → 立即重扫
保留建议（DuplicateKeepAdvisor，纯函数）
  └─ 打分：不在缓存/临时/废纸篓目录（+2）> 修改时间新（+1）> 文件名无副本标记（+1）；
     平分按路径字典序稳定；「清理多余副本」保留建议项并绿色标记，确认弹窗显示保留文件名

## 4.1 并发与状态一致性（v1.2.1）

- 三个视图模型（`CacheCleanerModel` / `DirectoryAnalysisModel` / `SpaceInsightModel`）各自维护 `scanGeneration`：每次开始/取消扫描递增，所有 `MainActor` 写回与进度回调先校验代次，旧任务迟到结果一律丢弃。
- `Task.detached` 不继承父任务取消，后台工作仍通过 `CancellationFlag` 协作取消；取消是「停止」语义时可保留部分结果（缓存清理扫描），重启扫描时必须由代次阻止旧结果覆盖新结果。
- `AppNameMapper` 首次查询一次性建表并加锁，所有后台扫描共享；`DirectoryAnalyzer` 根路径 realpath 只计算一次。

## 4.2 工程结构与构建（v1.2.1 迁移）

| 产物 / 步骤 | 说明 |
| --- | --- |
| `CacheCleaner.xcodeproj` | 标准 Xcode 工程（含共享 scheme `CacheCleaner`；由仓库根 `project.yml` 经 `xcodegen generate` 生成） |
| `CacheCleanerCore.framework` | 除 `CacheCleanerApp.swift` 外的全部源码；`CacheCleanerApp` 依赖并内嵌 |
| `CacheCleaner.app` | `CacheCleanerApp.swift` + `Info.plist` + `Resources`（`.lproj`、`Assets.xcassets`）；版本 `MARKETING_VERSION 1.3.0` / `CURRENT_PROJECT_VERSION 5`；ad-hoc 签名、非沙盒、不启用 Hardened Runtime |
| `CacheCleanerTests.xctest` | 非宿主（无 `TEST_HOST` / `BUNDLE_LOADER`）；链接并内嵌 Core；测试 target 同样编入 `.lproj`，`LocalizationTests` 用 `Bundle(for:)` 校验编译后的词表 |
| `./build-app.sh` | `xcodebuild -configuration Release ARCHS="arm64 x86_64"` 出 Universal 2 App，复制到仓库外 `../CacheCleaner-dist/`；硬校验 `.lproj`、内嵌框架、双架构、版本号，缺一失败 |
| `./make-dmg.sh` | 从已构建 App 的 `Info.plist` 读版本号命名 DMG（单一来源） |
| `verify-app-bundle.swift` | 用 `PropertyListSerialization` 读二进制 `.strings`（Xcode 产物），回退文本解析兼容旧产物 |

为什么单测不宿主 App：宿主测试会启动完整 App 并触发 `PermissionService` 权限检测；无 GUI / 未授权环境里测试宿主会卡住（实测 `The test runner hung before establishing connection`）。非宿主测试覆盖全部模型 / 服务 / 视图模型逻辑；App 主 bundle 的资源可用性由 `verify-app-bundle.swift` 在构建产物上独立验证。

### 3.6 应用卸载与残留清理（v1.3.0 后续增强）

```
AppUninstallModel.startScan（detached）
  └─ AppUninstallScanner.scanAll（只读）
       ├─ 发现：/Applications + ~/Applications 两层 .app；读 Info.plist 取 bundle id / 名称；
       │   com.apple.* 红线跳过；无 bundle id 的破损 stub 跳过；同 bundle id 去重
       ├─ 关联数据规则表（AppUninstallScanner.relatedRules）：
       │   bundle id 精确（Application Support/Caches/Preferences.plist/Saved State/HTTPStorages/
       │   WebKit/Application Scripts）→ 安全项；
       │   显示名精确（Application Support/Caches/Logs）→ 谨慎（vendor 共享风险）；
       │   Containers/%bundleid%（含用户文档数据）→ 谨慎；Group Containers 包含 bundle id → 谨慎
       ├─ 残留（孤儿）：orphanSources 逐父目录枚举，isOrphanCandidate 把关——
       │   名字必须含点号（bundle id 样式；vendor 目录永不上报）、com.apple.* 红线、
       │   命中已安装 App 的 bundle id/名称一律不算残留
       └─ 体积统计：每批 8 个 withTaskGroup 并行（itemSize：目录递归/文件 fileSize/符号链接 0）
卸载 / 清理残留
  └─ AppUninstallService.trash：逐条目 trashItem，**强制废纸篓**；白名单跳过；失败不中断
       └─ AppUninstallModel：报告（trashedBytes/Count、skipped、failed）+ CleanHistoryStore(.appUninstall)
```

### 3.7 启动项管理（v1.3.0 后续增强）

```
StartupItemModel.startScan（detached）
  └─ StartupItemScanner.scanAll（只读，domainPaths 可注入）
       ├─ 三类域：~/Library/LaunchAgents（用户代理，安全）/
       │   /Library/LaunchAgents（全局代理，谨慎）/ /Library/LaunchDaemons（守护进程，谨慎）
       ├─ 逐个 .plist 解析（PropertyListSerialization）：Label（缺则回落文件名）、
       │   Program / ProgramArguments、RunAtLoad / KeepAlive / Disabled
       ├─ 红线：com.apple.* 按 Label 与文件名双判 → 只计数（systemCount）绝不列出
       ├─ 失效判定：plist 损坏 → 失效；程序路径不存在 → 失效；
       │   Program 与 ProgramArguments 都解析不出 → 不猜、不算失效
       └─ 排序：失效项靠前，域按 用户 → 全局 → 守护，域内 Label 字典序
移除（StartupItemModel.removeSelected）
  └─ AppUninstallService.trash（复用）：.plist 逐条移入废纸篓（强制）；白名单跳过；失败不中断
       └─ 报告 + CleanHistoryStore(.startupItems)；成功项从列表移除
```

- 全局代理与守护进程为 root 所有时 `trashItem` 会失败：失败路径如实进报告，**不做提权**；
- 移除后 launchd 侧在下一次重启/注销才彻底生效（已加载的作业到那时才卸载）——UI 文案明说；
- 新版 macOS「登录项」走 BTM 存储（未公开二进制格式），本项目不解析；见已知限制。

### 3.8 空间可视化与相似图片（v1.3.0 后续增强）

```
目录分析 · treemap（只读视图）
  └─ DirectoryTreemapView：当前层级 children（size 降序）→ SquarifiedTreemap.layout
       ├─ tile 上限 100，超出合并为「其余 N 项」不可点尾块
       ├─ 点击文件夹 tile 下钻（focusChain）；文件 tile → revealInFinder
       └─ 勾选/清理仍在列表模式（treemap 不提供）

空间洞察 · 相似图片（第三模式）
  └─ SimilarImageScanner.scanSimilarImages（detached，可取消）
       ├─ 枚举（复用 forEachRegularFile）→ 按扩展名过滤 + size ≥ 阈值（默认 100KB，可调）
       ├─ 指纹：CGImageSource 缩略图 → 17×16 灰度 → dHash 256 位 + 平均亮度
       ├─ 相似判定：汉明 ≤ 20 且 |亮度差| ≤ 24（纯色图红线）
       ├─ 贪心分组（与每组代表元比对，O(n·组数)）
       └─ 清理：保留 SimilarImageKeepAdvisor 建议项，其余 trashItem 进废纸篓（强制）
```

## 5. 已知限制

- `/Library/Caches` 系统级缓存未覆盖（需要 root 权限 helper 进程）
- 缓存「正在使用」判断基于 bundle id 匹配，部分非标准目录名匹配不到会视为非运行中
- 分类器按扩展名/路径规则，无法理解文件真实内容（如伪装扩展名）
- 空间洞察的「移入废纸篓」不真正释放磁盘空间，清空废纸篓后才释放（UI 与历史已分列显示）
- 中文原文即本地化 key；动态拼接文案统一通过 `NSLocalizedString`/`String(format:)` 查表，需保证新增文案同时写入 `zh-Hans` 与 `en` 两张词表（`LocalizationTests` 强制键集合一致）
- 单测为非宿主测试，不启动 App；本地化查找测试用测试 bundle（`Bundle(for:)`），App 主 bundle 的 `.lproj` 由 `verify-app-bundle.swift` 在打包产物上验证
- 工程文件由 XcodeGen 生成：手改 `project.pbxproj` 会在下次 `xcodegen generate` 时被覆盖，应改 `project.yml`
- 开发者工具缓存（Gradle/Maven/uv/CocoaPods/npm）不与 Xcode 运行状态绑定：Xcode 开着也不会标「运行中」；清理前请先停掉正在跑的 Gradle 构建等任务
- 启动项页不覆盖新版 macOS 的「登录项」（BTM 存储 `BackgroundItems-v*.btm`，未公开二进制格式）：
  不解析、不猜测；第三方应用的登录项绝大多数同时以启动代理形式存在，由启动项页覆盖
- `/Library/LaunchAgents`、`/Library/LaunchDaemons` 里的 root 文件移除需要管理员权限：
  本项目不提权，失败条目如实进报告（列出路径），用户可手工处理
- 相似图片是**感知级**判定：旋转/裁剪/大调色的同一画面可能漏报，而「白底截图换一行字」可能误报——
  dHash + 亮度护栏是准确率与计算成本的折中；删除前每组都会显示缩略图与保留建议，由用户确认
- 目录分析 treemap 为只读视图：tile 数上限 100（超出合并显示），小条目在图上可能小到无法交互；
  勾选与清理请切回列表模式
- 应用卸载不提供 Apple 自带应用（`com.apple.*` 红线，含 Xcode）；卸载关联匹配不含 Library/Application Scripts 之外的
  launchd 配置（LaunchAgents/Daemons 为文件且需解析内容，v1 不涉及）；无点号的 vendor 目录（如 `Application Support/Google`）
  即使 App 已卸载也不上报残留，属刻意保守
- 新增源文件 / 测试文件后必须重新 `xcodegen generate`，否则不会进入 `CacheCleaner.xcodeproj`（编译报找不到符号）
