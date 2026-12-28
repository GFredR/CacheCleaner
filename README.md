# CacheCleaner

> **macOS 磁盘缓存清理与目录分析工具** · 用 SwiftUI 写的小桌面 App

> **🆕 最近更新 · v1.3.0 后续增强**：**空间可视化** —— 目录分析新增矩形树图（squarified treemap），按面积看空间分布、点击下钻；**相似图片检测** —— 空间洞察第三模式，dHash 指纹 + 平均亮度护栏分组，保留清晰度最高的一张、其余进废纸篓；**启动项管理** 与 **应用卸载与残留清理**（165 个用例全绿）。完整记录见文末「版本历史」。
> v1.2.1：修复审查 12 项 + 迁移标准 Xcode 工程；v1.2：**AI 产物清理**（Claude Code / Cursor / Trae / WorkBuddy / 豆包等规则表）；v1.1.1：**「移入废纸篓」默认开启**；v1.1：**空间洞察**、清理历史、按应用聚合。

几件事做得专业：

- **缓存清理**：扫 `~/Library/Caches`、`Containers/*/Data/Library/Caches`、`Xcode DerivedData`，按大小排序、分类色条、运行中保护、白名单、废纸篓可恢复；**按应用归并展示**，可一键勾选整个 App 的全部缓存
- **AI 产物清理**（v1.2）：扫描 Claude Code、Claude 桌面版、Cursor、Windsurf、Trae、Codex CLI、Gemini CLI、Aider、Hugging Face，以及国产工具
  **WorkBuddy、豆包、CodeBuddy、千问 Code、Trae** 等遗留的缓存与会话记录。规则表驱动、只收已知路径；
  **对话记录等不可恢复内容自动标「谨慎」**，不参与一键勾选；`~/.workbuddy`（配置与记忆）、`~/.ollama`、
  豆包主 Profile、各工具配置目录一律列为禁区，绝不触碰
- **开发者缓存清理**（v1.3）：扫描 Xcode 离线文档 / SwiftUI 预览缓存 / 真机符号缓存，以及 **Gradle、Maven、uv、
  CocoaPods、npm** 的仓库缓存。规则表驱动、只收已知路径；**重建耗时的 DeviceSupport 类与可能含 `mvn install`
  本地产物的 Maven 仓库自动标「谨慎」**，不参与一键勾选；Archives（上架存档）、模拟器设备数据、AVD 定义一律列为禁区，绝不触碰
- **应用卸载**：扫描 `/Applications` 与 `~/Applications`，**完整卸载**（App 本体 + Application Support / Caches /
  Preferences / Containers / WebKit 等关联数据）+ **残留清理**（已卸载应用的孤儿目录）。规则表驱动、**强制移入废纸篓**；
  沙盒容器等用户数据标「谨慎」默认不勾选；`com.apple.*` 系统应用绝不提供卸载，vendor 共享目录（如
  `Application Support/Google`）绝不上报残留
- **启动项管理**：扫描**用户启动代理 / 全局启动代理 / 系统守护进程**三类 launchd 配置（`*.plist`），
  展示 Label、程序路径、开机自启 / 常驻 / 已禁用等状态；**失效项**（程序已不存在或配置损坏）自动识别并默认勾选，
  正常项须手动勾选；移除 = `.plist` 移入废纸篓（可恢复，重启或注销后彻底生效）；`com.apple.*` 系统项只计数绝不列出；
  全局代理与守护进程标「谨慎」，可能需要管理员权限（失败会在报告中如实说明）
- **目录分析**：拖入任意文件夹，递归扫描 + **红黄绿三色分级**（重要 / 谨慎 / 可清理）+ 树形展开折叠 + 真实进度条
  （默认跳过 `.app` / `.bundle` 等包内部内容，只统计包外壳）；**空间可视化**（treemap）：列表/可视化一键切换，
  按面积铺满当前层级、点击文件夹下钻、悬停显示名称/大小/分级，勾选与清理仍在列表完成
- **空间洞察**：选任意目录，分析其中的**最大文件 Top 榜**、**重复文件组**与**相似图片组**；重复文件用**三级漏斗**（体积 → 采样哈希 → 全量哈希）加速、默认只判 ≥1MB 文件（阈值可调，小文件只报数量）、每组自动**推荐保留项**；相似图片用 **dHash 感知指纹**（17×16 灰度 + 平均亮度护栏，纯色图绝不误判）分组，缩略图对比、按**像素最多**推荐保留、一键清理多余副本；可勾选大文件删除到废纸篓、在 Finder 定位
- **清理历史**：每次清理自动记录释放量与成败，累计统计让效果看得见
- **清理反馈**：实时进度条（可中途停止）、失败原因分类（权限不足 / 文件被占用）、失败项保留勾选一键重试

整个项目用 SwiftUI + AppKit 写，约 5,400 行 Swift 代码，单窗口、原生界面、本地化（中文 + 英文）。

---

## 截图速览

### 🗑️ 缓存清理

| 初始空状态 | 扫描进度 | 扫描结果（128 项 / 38 GB） |
| :---: | :---: | :---: |
| ![](screenshots/01-cache-empty-zerokb-before.png) | ![](screenshots/02-cache-scanning-progress.png) | ![](screenshots/03-cache-results-list.png) |

| 选中行 + 右键菜单 |
| :---: |
| ![](screenshots/04-cache-row-selected-contextmenu.png) |

| 扫描结果（深色主题 · 137 项 / 37.5 GB）+ 底部废纸篓管理 |
| :---: |
| ![](screenshots/12-cache-results-dark.png) |

### 📂 目录分析

| 拖拽引导 | 准备中进度 | 扫描中进度 | 树形结果（深色主题 · 3.9 GB） |
| :---: | :---: | :---: | :---: |
| ![](screenshots/05-analysis-dropzone.png) | ![](screenshots/07-analysis-prepare-progress.png) | ![](screenshots/08-analysis-scanning-progress.png) | ![](screenshots/09-analysis-tree-results.png) |

### ⚙️ 设置

| 通用设置（字体/主题/权限） |
| :---: |
| ![](screenshots/06-settings-general.png) |

### 🎨 细节：字节大小格式

| 修复前（系统 ByteCountFormatter） | 修复后（自定义 SizeFormatter） |
| :---: | :---: |
| "已发现 0 项缓存 · 共 **Zero KB**" | "已发现 0 项缓存 · 共 **0 KB**" |
| ![](screenshots/01-cache-empty-zerokb-before.png) | ![](screenshots/10-cache-0kb-after-selectmenu.png) |

### 🗂️ 空间洞察

| 最大文件 Top 榜（可勾选 / 删除到废纸篓 / Finder 定位） |
| :---: |
| ![](screenshots/11-insight-largest-files.png) |

### 🕐 清理历史

| 清理记录（累计释放 + 清空历史） |
| :---: |
| ![](screenshots/13-history-list.png) |

---

## 核心特性

| 类别 | 说明 |
| --- | --- |
| 🔍 **扫描** | 后台异步、并行（8 目录/批），**不卡 UI**；扫描时实时显示当前路径与进度 |
| 📦 **按应用聚合** | 同一 App 的多处缓存（Caches + 沙盒容器 + DerivedData）归并成组，组头三态勾选一键全选/半选 |
| 📊 **空间洞察** | 任意目录分析：最大文件 Top 榜 + 重复文件组（标出可释放量）；勾选大文件删到废纸篓、Finder 定位、一键清理重复副本（二次确认 + 结果反馈） |
| 🕐 **清理历史** | 每次清理记一条（来源/释放量/成败），累计统计 + 一键清空记录 |
| 🏃 **运行中保护** | 实时复核（不用扫描时快照）—— 沙盒 App（Mac App Store 装的）也能正确跳过 |
| 📋 **白名单** | NSOpenPanel 多选 + 文本输入 + **列表右键直达**；目录边界匹配（`WeChat` 不会误匹配 `WeChatData`） |
| 🧯 **清理可停止** | 进度横幅实时显示第几项/共几项 + 当前名称，中途可「停止」，已删部分照常计入 |
| 🧐 **失败原因分类** | 报告区分「权限不足 / 文件被占用 / 其他」，失败项保留勾选，弹窗内一键重试 |
| 🗑️ **废纸篓管理** | 底部常驻显示废纸篓占用，一键清空（红色确认） |
| 🗂️ **目录分析** | 字典分组递归 O(n·depth)，10 万文件级目录 1.5s 构建树；NSTableView 虚拟化渲染，万级行不卡 |
| 🎨 **颜色分级** | 7 条分类规则 + 路径段优先（`Caches/` 下的 `.swift` 也算缓存） |
| 💾 **可恢复** | **默认移入废纸篓**，删了可恢复（可关闭以提速）；系统缓存强制进废纸篓 |
| 🛡️ **二次确认** | 清理前弹窗列出要删的项 + 预计释放 + 跳过项说明 |
| 🌍 **i18n** | 中英文双语，系统切语言自动切换（SwiftUI LocalizedStringKey 查表） |
| ♿ **无障碍** | 主要交互控件 `accessibilityLabel` 标注 |
| 🌗 **主题切换** | 浅色 / 深色 / 跟随系统 3 档，macOS 13+ 即时生效（NSApp.appearance） |
| 🧪 **测试** | 165 个单元测试覆盖白名单边界、树构建、重要性分类、按应用聚合（含谨慎项排除与体积去重）、大文件/重复文件扫描、空间洞察模式切换与删除统计、AI 产物规则表、开发者缓存规则表与禁区、开发者缓存「运行中」判定、清理历史兼容、i18n 词表一致性、UserDefaults 持久化，以及安全开关的共享默认值 |

---

## 📦 安装

从 [Releases](https://github.com/GFredR/CacheCleaner/releases) 下载最新 `CacheCleaner-1.3.0.dmg`，双击打开后将 `CacheCleaner.app` 拖到右侧的「Applications」文件夹即可。

> ⚠️ 由于未做 Apple Developer 签名与公证（$99/年），首次打开请在「系统设置 → 隐私与安全性」点击「仍要打开」。

或者本地构建：

```bash
git clone https://github.com/GFredR/CacheCleaner.git
cd CacheCleaner

# 方式一：Xcode 打开后直接 Run（⌘R）/ Test（⌘U）
open CacheCleaner.xcodeproj

# 方式二：命令行构建 / 测试 / 打包（.app 输出到仓库外 ../CacheCleaner-dist/）
xcodebuild -project CacheCleaner.xcodeproj -scheme CacheCleaner -configuration Debug \
  -destination 'platform=macOS' build
./build-app.sh
open ../CacheCleaner-dist/CacheCleaner.app
```

需要 macOS 13+、Xcode 16+。无第三方依赖，纯系统 API。

---

## 🚀 使用

### 缓存清理

1. 启动 App → 默认在「缓存清理」Tab
2. 点击右上角「开始扫描」（⌘R）
3. 等待几秒到几分钟（取决于缓存量）— UI 实时显示进度
4. 浏览结果（按大小倒序），勾选想清理的项；顶部「展示方式」可切 **按目录 / 按应用**（按应用时整个 App 的缓存归并成组，点组头一键全选）
5. 默认安全操作：跳过运行中 App + 白名单
6. 「选择」菜单可一键全选安全项 / 全选所有
7. 点击「清理所选」→ 二次确认弹窗 → 执行；进度横幅实时显示进度，可中途「停止」
8. 完成报告区分失败原因（权限不足 / 文件被占用），失败项保留勾选，弹窗内一键重试

行右键支持「在访达中查看」「复制路径」「加入白名单（永不清理）」。

### 空间洞察

1. 切换到「空间洞察」Tab，点击「选择目录」
2. 工具分析该目录（纯扫描，不改动任何文件）
3. 切换「最大文件 / 重复文件」两种视图：
   - **最大文件**：Top 榜按大小倒序，每行可勾选，顶部「全选 / 删除到废纸篓」批量处理，右侧放大镜在 Finder 定位
   - **重复文件**：列出同内容的多份副本路径与可释放量，每组「清理多余副本」一键保留一份、其余移入废纸篓
4. 删除/清理均有二次确认弹窗；完成后弹报告展示释放量与失败项，失败项保留在列表供重试

### 清理历史

每次清理（含清空废纸篓）自动记录：来源、时间、释放量、成败。切到「清理历史」Tab 查看累计效果。

### 目录分析

1. 切换到「目录分析」Tab
2. 拖入任意文件夹（或点中间「或点击选择目录…」）
3. 看到两阶段进度：
   - 阶段 1「准备中…」（统计文件总数）
   - 阶段 2「正在扫描…」（读大小 + 分类 + 真实进度）
4. 完成后顶部出现三个统计卡：🔴 重要（勿删） / 🟡 谨慎 / 🟢 可清理
5. 树形展开折叠查看结构；点击行末尾勾选绿色文件
6. 「全选可清理项」一键勾选 + 「清理可清理项」

### 设置

齿轮按钮（⌘,）打开设置：

- **通用**：跳过运行中 App、移入废纸篓、列表字体大小（11-18 pt）、主题（浅色/深色/跟随）
- **白名单**：点「浏览…」选目录（支持多选 + 自动添加），或输入路径按 Enter

---

## 🛡️ 安全声明

> **⚠️ 本工具会删除文件，使用前请仔细阅读**

本工具会**删除文件**，请先了解它的行为边界：

- **清理范围**：只删除缓存目录的**内容**（保留目录本身），App 运行时可正常重建
- **运行保护**：默认跳过正在运行的 App 的缓存（Xcode 开着时其 DerivedData 也会标记）
- **双重确认**：清理前弹窗列出将要删除的项目，需手动确认
- **可恢复**：**默认移入废纸篓**，删除后可恢复；嫌慢可在设置里关闭（关闭即直接删除、不可恢复）
- **可审计**：整个项目开源，删除逻辑在 `CacheCleanerService.swift` / `DirectoryAnalysisModel.swift`，可自行核对；目录分析的绿色标记只是**建议**，勾选后仍会弹窗二次确认
- **免责**：虽经多种保护，仍建议对重要数据保持备份习惯

**使用本工具造成的数据丢失，作者不承担任何责任**（详见 [LICENSE](LICENSE) 中的 AS IS 免责声明）。

---

## 🛠️ 开发

标准 Xcode 工程：`CacheCleaner.xcodeproj` 已入库、共享 scheme `CacheCleaner`，克隆后可直接 `open CacheCleaner.xcodeproj` 在 Xcode 里 Run / Test。`project.yml` 是 XcodeGen 描述（版本号、Bundle ID、target 与资源归属的唯一来源），改完重新 `xcodegen generate` 即可。

| Target | 类型 | 职责 |
| --- | --- | --- |
| `CacheCleanerCore` | framework | 全部 Models / Services / ViewModel / Views 业务代码；内嵌进 App |
| `CacheCleaner` | app | 仅 `CacheCleanerApp.swift` 入口 + `Info.plist` + 资源（`.lproj` / `Assets.xcassets`） |
| `CacheCleanerTests` | 单元测试 | **非宿主**逻辑测试（链接 Core，不启动 App、不需要完全磁盘访问权限）；测试 bundle 自带词表资源 |

```bash
# 在 Xcode 打开（Run ⌘R / Test ⌘U）
open CacheCleaner.xcodeproj

# 命令行编译
xcodebuild -project CacheCleaner.xcodeproj -scheme CacheCleaner -configuration Debug \
  -destination 'platform=macOS' build

# 命令行测试（165 个用例）
xcodebuild -project CacheCleaner.xcodeproj -scheme CacheCleaner -configuration Debug \
  -destination 'platform=macOS' test

# 打 .app（Release · Universal 2 · ad-hoc 签名，输出到仓库外 ../CacheCleaner-dist/）
./build-app.sh

# 打 .dmg（带背景图 + Finder 布局）
./make-dmg.sh

# 修改 project.yml 后重新生成工程（需 XcodeGen：brew install xcodegen）
xcodegen generate

# 验证打包产物本地化资源真的可用（支持二进制 .strings）
swift verify-app-bundle.swift ../CacheCleaner-dist/CacheCleaner.app
```

**项目结构**：

```
CacheCleaner/
├── CacheCleaner.xcodeproj/                # 标准 Xcode 工程（含共享 scheme）
├── project.yml                            # XcodeGen 描述（3 个 target、版本号、资源归属）
├── Sources/CacheCleaner/
│   ├── CacheCleanerApp.swift              # @main 入口 + 主题（App target 唯一源码）
│   ├── Info.plist                         # App Info.plist（版本/图标/最低系统由构建设置注入）
│   ├── Models/                            # CacheItem / ImportanceLevel / DirectoryNode / CleanHistory / AppearanceMode
│   ├── Services/                          # Scanner / AIArtifactScanner / DevCacheScanner / AppUninstallScanner+Service / StartupItemScanner / SimilarImageScanner+Treemap / Cleaner / DirectoryAnalyzer / SizeFormatter / AppNameMapper / Permission
│   ├── ViewModel/                         # 五个 @MainActor 视图模型
│   ├── Views/                             # SwiftUI 视图
│   └── Resources/
│       ├── Assets.xcassets/               # AppIcon.appiconset（10 个尺寸）
│       ├── zh-Hans.lproj/Localizable.strings
│       └── en.lproj/Localizable.strings
├── Tests/CacheCleanerTests/               # 165 个单元测试（非宿主）
├── Resources/                             # 源图标 / 收款码 / DMG 背景图
├── screenshots/                           # README 配图
├── docs/CODE_REVIEW.md                    # 全项目代码审查报告
├── build-app.sh / make-dmg.sh             # 打包脚本（xcodebuild + hdiutil）
├── verify-app-bundle.swift                # 产物 i18n 验证脚本
└── .github/workflows/                     # CI：xcodebuild build + test
```

代码风格遵循 [iOS 完整项目开发全局规范](https://github.com/GFredR/workspace)（如不可访问可参考本地 `AGENTS.md`）。

更多审查细节：见 [`docs/CODE_REVIEW.md`](docs/CODE_REVIEW.md)（多轮审查记录 + 已修复问题清单 + 实测验证记录 + 设计决策）。

---

## ☕ 支持作者

如果 CacheCleaner 帮你腾出了空间，欢迎打赏（一杯咖啡即可）：

<div align="center">
<img src="Resources/donate-wechat.png" width="260" alt="微信打赏二维码"/>
</div>

> 收款码仅用于本项目的自愿打赏，请勿他用。

---

## 📝 版本历史

### v1.3.0（2026-12-24）

**新增：开发者缓存清理**

- 新增 `DevCacheScanner` 规则表（只收已知、真实存在的目录，按目录内容清空）：
  - **Xcode**：`~/Library/Developer/Xcode/DocumentationCache`、`UserData/Previews`（可安全清理）；`iOS DeviceSupport`、`watchOS DeviceSupport`（重建耗时，标「谨慎」）
  - **Gradle** `~/.gradle/caches`、**uv** `~/.cache/uv`、**CocoaPods** `~/.cocoapods/repos/trunk`、**npm** `~/.npm/_cacache`
  - **Maven** `~/.m2/repository`：可能含 `mvn install` 安装的本地产物（无远端可重下），按「谨慎」处理，不参与一键勾选
- **禁区**：Archives（上架存档）、CoreSimulator（模拟器设备与应用数据）、`.android`（AVD 定义）、`Application Support`、`Containers`、`Mobile Documents`、Gradle wrapper/daemon 等，规则表测试钉死、绝不入表
- **「运行中」判定按来源分流**：只有 Xcode 自己的缓存（DerivedData 与 `dev:xcode` 组）跟随 Xcode 是否运行；Gradle/Maven/uv/CocoaPods/npm 不会因为 Xcode 开着就被标成「运行中」并从可勾选项里消失
- **工程与测试**：`DevCacheScanner.swift` / `DevCacheScannerTests.swift` 纳入 Xcode 工程；新增规则表禁区、DeviceSupport/Maven 谨慎级、运行中判定与 discover 边界用例；测试 99 → 109

### v1.3.0 后续增强（2026-12-25，随下个版本发布）

- **应用卸载与残留清理**（新 Tab）：扫描 `/Applications` + `~/Applications`（两层深），按规则表匹配关联数据
  （bundle id 精确 / 显示名精确 / Group Containers 包含），残留只上报 bundle id 样式的孤儿目录；
  **强制移入废纸篓**（不受「永久删除」开关影响）；沙盒容器 / 名称匹配目录 / 组容器标「谨慎」默认不勾选；
  `com.apple.*` 绝不卸载、绝不上报残留；白名单生效；清理历史新增「应用卸载」来源
- **重复文件检测三项增强**：三级漏斗（size → 采样哈希 → 全量哈希）、判重阈值（默认 ≥1MB 可调、小文件只报数量）、
  智能保留建议（`DuplicateKeepAdvisor`：规范位置 > 最新 > 无副本标记）
- **开发者缓存条目显示名细分**：Xcode 4 条缓存按子目录区分（中英双语），「按应用」组名回落工具名
- 工程微调：CI 加 `timeout-minutes: 30`；`build-app.sh` 产物版本与 `project.yml` 一致性校验

- **空间可视化**（目录分析）：`SquarifiedTreemap` 纯函数（Bruls 论文方向：行铺在剩余矩形短边一侧，
  铺满/不重叠/面积守恒/确定性全部测试钉死）+ SwiftUI 视图；列表/可视化切换；tile 上限 100、
  超出合并「其余」块；treemap 只读，不提供勾选清理
- **相似图片检测**（空间洞察第三模式）：`SimilarImageScanner` —— 图片缩到 17×16 灰度做 dHash
  （256 位汉明距离 ≤ 20）+ **平均亮度护栏**（差 > 24 不判相似，防纯色图 dHash 全 0 位误判）；
  贪心分组；保留建议 = 像素最多 > 文件最大 > 路径字典序；清理强制走废纸篓；损坏/伪装扩展名的
  「图片」在指纹阶段解不出图即跳过，绝不误报；UI 明确「相似 ≠ 字节级重复」
- **启动项管理**（新 Tab）：扫描 `~/Library/LaunchAgents`、`/Library/LaunchAgents`、`/Library/LaunchDaemons`
  三类 launchd `.plist`；失效判定从严（plist 损坏 / 程序不存在，Program 与 ProgramArguments 都没有则**不猜**）；
  失效项默认勾选、正常项手动勾选；移除强制走废纸篓；`com.apple.*` 按 Label 与文件名双判只计数绝不列出；
  清理历史新增「启动项」来源。新版 macOS 的「登录项」（BTM 存储）为未公开二进制格式，本项目不解析、不猜测——
  第三方应用的登录项绝大多数同时以启动代理形式存在，本页已覆盖

### v1.2.1（2026-12-16）

**修复**（v1.2 后全量审查 + 14 条回归测试补强，85 → 99）

- ⚠️ **目录分析默认移入废纸篓失效**：`DirectoryAnalysisView` 的 `@AppStorage("useTrash")` 默认值写死 `false`，而新用户 UserDefaults 还没有该键 → 目录分析走永久删除，绕过 v1.1.1 的「默认安全」。现在三处入口共用 `SafetyPreferences` 的键与默认值（true），并加回归测试
- ⚠️ **空间洞察切换到「重复文件」永远空列表**：Picker 先改 `model.mode`，`onChange` 里再调 `switchMode` 时 `guard mode != newMode` 永远提前返回。改为自定义 Binding 直接调用 `selectMode`，并记录已完成扫描的模式（切回缓存结果不重复扫）
- ⚠️ **空间洞察删除失败的文件也被计入释放量**：统计移到 `trashItem` 成功之后；并区分「移入废纸篓」与「永久释放」
- **按应用组头一键勾选不再带走谨慎项**：`toggleGroup` 跳过 `isCautious`（AI 对话记录）；顺带修复部分选中再点组头重复累加 `selectedSize` 的问题；分组支持折叠展开
- **旧扫描任务回写覆盖新状态**：缓存清理、目录分析、空间洞察统一加扫描代次守卫（generation），取消/重扫后旧任务的迟到回调不再改状态；清理中途停止时未处理的项保留在列表与勾选中
- **释放量统计口径**：部分删除按实际成功删除的顶层条目字节计；清空废纸篓/移入废纸篓分开记账；`CleanHistoryEntry` 新增可选 `trashedBytes`（旧记录解码兼容），清理历史页分列显示
- **性能**：候选发现 + App 显示名解析移出主线程；`AppNameMapper` 一次性建 bundle id → 名称全表（不再每个未命中缓存项重扫 `/Applications`）；目录分析相对路径预计算根路径分量，不再逐文件 realpath
- **国际化**：中英词表补齐 77 条缺失键并对齐两表（145 → 221 键）；确认/报告/标签等动态字符串改走本地化查表；新增词表一致性与未翻译检查测试
- **零碎修复**：空间洞察提示标题错字、目录分析错误弹窗标题、移除空间洞察未使用的 errorMessage、白名单跳过不再算可重试、`selectedSkippedCount` 正确计入白名单、设置页改白名单即时刷新列表徽标、清理历史页改用通知刷新
- **文档/发布**：`make-dmg.sh` 版本号改从已构建 App 的 Info.plist 读取（不再各自写死）；README/CONTRIBUTING/ARCHITECTURE/SECURITY/CODE_REVIEW 同步，新增 `docs/release-notes-v1.2.1.md`
- **工程结构**：从 SwiftPM 包迁移为标准 Xcode 工程 —— 新增 `CacheCleaner.xcodeproj` + `project.yml`（XcodeGen 生成）；业务代码入 `CacheCleanerCore.framework`，App target 只留入口与资源，新增 `Info.plist` 与 `Assets.xcassets/AppIcon.appiconset`；99 个单测改为非宿主逻辑测试（不启动 App）；`build-app.sh` 改用 `xcodebuild` 产出 Universal 2；`verify-app-bundle.swift` 兼容二进制 `.strings`；移除 `Package.swift`

### v1.2.0（2026-11-16）

**新增：AI 产物清理**

- 缓存清理页新增第四个分类「AI 产物」，扫描 Claude Code、Claude 桌面版、Cursor、Windsurf、Trae、
  Codex CLI、Gemini CLI、Aider、Hugging Face，以及国产工具 **WorkBuddy、豆包、CodeBuddy、千问 Code**
  等遗留的缓存与会话记录（规则表驱动，只收已知真实存在的目录，不做模糊猜测；国产路径均在实机核验后收录）
- **安全设计**：对话/会话记录（`.claude/projects`、`.codex/sessions`、`.trae/chat`）自动标「谨慎」，
  **「一键勾选安全项」不会带上它们**，只能手动勾选；`~/.workbuddy`（配置与记忆）、`~/.ollama`、
  `~/.ssh`、豆包主 Profile、各工具配置与扩展目录列为禁区，规则表测试钉死、永不触碰
- 典型收益：Hugging Face 模型缓存（`.cache/huggingface/hub`）常占数 GB，清理后需要时重新下载；
  豆包的 Chromium 着色缓存三目录在本机实测约 24 MB

**其他**：新增 `AIArtifactScannerTests` 10 条（75 → 85），覆盖禁区断言、路径格式、
会话记录必须 cautious、一键勾选排除 cautious 等。

### v1.1.1（2026-10-13）

**修复**（安全默认值）

- ⚠️ **「移入废纸篓」从默认关闭改为默认开启**。v1.1 及更早默认**直接删除、不可恢复**，
  只有二次确认弹窗挡着 —— 点错一次就永久丢失，而同文件里「跳过运行中 App」
  和「系统缓存强制进废纸篓」两个保护开关的默认值都是 `true`，**唯独最需要保护的那一档是关的**。
  现在改成 `object(forKey:) ?? true`：默认安全 > 默认快。清理量通常几 GB，
  移入废纸篓慢一点完全可接受，而「删错了找不回来」是不可逆的损失。
  **只影响没手动设过这个开关的用户** —— 手动设过的保持自己的选择。

**其他**：新增 3 条回归测试（72 → 75），钉住三个安全开关的默认值；已反向验证——改回 `false` 会报红。

### v1.1（2026-08）

**新增**

- **空间洞察**：选任意目录分析，最大文件 Top 榜 + 重复文件组（标出可释放量）；支持勾选大文件删除到废纸篓、Finder 定位、一键清理多余副本（二次确认 + 结果反馈）
- **清理历史**：每次清理自动记录来源/释放量/成败，累计统计让效果看得见
- **按应用聚合**：同一 App 多处缓存归并成组（Caches + 沙盒容器 + DerivedData），组头三态勾选一键全选
- **清理进度**：实时进度条（第几项/共几项 + 当前名称），中途可停止，已删部分照常计入
- **失败原因分类**：报告区分「权限不足 / 文件被占用 / 其他」，失败项保留勾选，弹窗内一键重试
- **废纸篓管理**：底部常驻显示废纸篓占用，一键清空（红色确认）
- **右键加入白名单**：列表右键直达加/移白名单，即时刷新标记

**修复**

- 勾选后行内对钩/高亮不刷新（List 行视图订阅失效）
- 目录分析万级行展开卡顿（改 NSTableView 虚拟化渲染）
- 空间洞察：扫描进行中切换「最大文件 / 重复文件」不再永远停在空列表
- ⚠️ **打包丢失 i18n（影响 v1.0）**：`build-app.sh` 按错误的 SPM bundle 结构查找语言资源，
  路径判假后 `if [ -d ]` **静默跳过**，于是**已发布的 v1.0 安装包里一个 `.lproj` 都没有**，
  「中英双语、系统切语言自动切换」在发布产物里实际上从未生效。
  根因是 SPM 有两种产物结构（Universal 2 的 `...bundle/Contents/Resources/zh-Hans.lproj`
  与单架构的平铺 `...bundle/zh-hans.lproj`），连目录名大小写都不一致，而原实现只试了其中一种。
  现已改为两种结构都尝试，并且**找不到就直接 fail 构建**（i18n 是对外宣称的功能，丢了必须在构建期炸掉）。
  另附 `verify-app-bundle.swift`：用真实 `Bundle` API 验证打包产物，而不只是看文件在不在目录里。

**其他**：约 60 条新词条中英双语补齐；测试 32 → 72 个用例

<details>
<summary><strong>v1.0（初始版本）</strong></summary>

缓存清理（三处扫描位置、分类色条、运行中保护、白名单、废纸篓可恢复）、目录分析（红黄绿三色分级、树形展开）、中英双语、32 个测试用例。

完整发布记录见 [Releases](https://github.com/GFredR/CacheCleaner/releases)。
</details>

---

## 📄 License

本项目采用 [MIT](LICENSE) 协议。

<details>
<summary><strong>📝 MIT 协议中文摘要（辅助说明，非法律文本）</strong></summary>

> ⚠️ 以下为中文解读，**不具有法律效力**，法律文本以英文 LICENSE 为准。

| 你可以… | 你必须… | 你不能… |
| --- | --- | --- |
| ✅ 自由使用、复制、修改本项目 | 📋 在所有副本中保留版权声明 | ❌ 让作者为使用本项目产生的任何损失负责 |
| ✅ 用于商业目的（包括打包出售） | 📋 保留 MIT 协议原文 | ❌ 用作者名义为衍生作品背书 |
| ✅ 修改后再分发（保留版权声明即可） | | ❌ 移除或修改原作者的版权信息 |
| ✅ 申请专利使用（作者明确授予） | | |

**简单说**：随便用、随便改、随便卖，只要保留原作者署名 + 协议原文，作者不背锅。国际上没有"中文版 LICENSE"，法律文本以英文 LICENSE 为准。

</details>

[MIT](LICENSE) © 2026 GFredR

---

## ❓ FAQ

**为什么扫描结果比 CleanMyMac 少？**
未授权「完全磁盘访问权限」时，受 TCC 保护的目录不可见（设置里点"重新检测"→ 跳到系统设置授予权限）；另外本工具暂不处理系统级缓存 `/Library/Caches`（需 root）。授权 + 重新扫描后结果会比较完整。

**目录分析里 .app 包为什么不算大小？**
为性能与安全，目录分析默认跳过 `.app` / `.bundle` 等包内部（`skipsPackageDescendants`），拖入 `/Applications` 时每个 App 只统计外壳文件。想统计包内可改 `DirectoryAnalyzer.swift` 的 `options`。

**清理能撤销吗？**
**默认就是移入废纸篓**，勾选框是默认勾上的。嫌移入废纸篓速度慢可以取消勾选，关闭时直接删除、不可恢复。

> v1.1.1 起改了默认值。v1.1 及更早默认关闭，你如果从没碰过这个开关，升级后会自动变成开启；**手动设过的保持你自己的选择不变**。

**能清理 Windows / Linux 路径吗？**
当前仅 macOS 平台，所有清理逻辑都用系统 API 实现（`FileManager` / `NSWorkspace`）。

**SwiftUI 国际化是怎么做的？**
用 `Localizable.strings`（中英文双语，放在 `Sources/CacheCleaner/Resources/{zh-Hans,en}.lproj/`）+ 工程本地化区域（`project.yml` 的 `developmentLanguage: zh-Hans`）。所有 UI 字面量都是 `Text("中文")` 形式，SwiftUI 在 macOS 13+ / Swift 5.9 自动推断为 `LocalizedStringKey` 查表，系统切首选语言即时切换，无需改任何代码；动态拼接字符串走 `NSLocalizedString` / `String(format:)` 查主 bundle。

---

## 社区

- [行为准则](CODE_OF_CONDUCT.md)
- [参与贡献](CONTRIBUTING.md)
- [无障碍支持](ACCESSIBILITY.md)
- [安全策略](SECURITY.md)

## 🙏 致谢

- 苹果 SF Symbols 提供的免费图标（垃圾桶/盾牌/扫描/星星等）
- 项目启动时参考了 [CleanMyMac](https://macpaw.com/cleanmymac) 的 UX 思路
- AI 协作：开发过程大量由 AI 辅助（架构设计、代码生成、bug 排查、安全审查）
- 4 轮代码审查（commit 链 `1c9a1d6` → `1e13d20` → `8ac7905` → `8fe7e0e` → `6b39274` → `8c46dc9` → `a2afe50` → `b085e46`）捕到 19+ 处真实 bug
