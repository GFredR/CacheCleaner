# v1.4.0 Release Notes（2026-12-28）

> 四个新功能：应用卸载与残留清理、启动项管理、目录分析空间可视化（treemap）、空间洞察相似图片检测；测试 109 → 165 全绿；构建零警告。

## 新增

### 应用卸载与残留清理（新 Tab）

- 扫描 `/Applications` 与 `~/Applications`（两层深），读 Info.plist 识别 bundle id；同 bundle id 去重
- **完整卸载**：App 本体 + 按规则表匹配的关联数据（Application Support / Caches / Preferences / Saved State / HTTPStorages / WebKit / Application Scripts 按 bundle id 精确 → 安全；按显示名精确 / 沙盒容器 / Group Containers → 谨慎，默认不勾选）
- **残留清理**：已卸载应用遗留的孤儿目录（只上报 bundle id 样式名字；vendor 共享目录即使 App 已卸载也不上报）
- **强制移入废纸篓**（不受「永久删除」开关影响）；白名单生效；确认弹窗列谨慎项数量
- `com.apple.*` 系统应用（含 Xcode）绝不提供卸载、其目录绝不上报

### 启动项管理（新 Tab）

- 扫描三类 launchd 配置：`~/Library/LaunchAgents`（用户代理）、`/Library/LaunchAgents`（全局代理，谨慎）、`/Library/LaunchDaemons`（守护进程，谨慎）
- 解析 Label / 程序路径 / 开机自启 / 常驻 / 已禁用状态；程序在 `.app` 内时反推 App 名
- **失效项自动识别**（配置损坏或程序已不存在）并默认勾选；正常项改变应用行为，必须手动勾选
- 移除 = `.plist` 移入废纸篓（可恢复，重启或注销后彻底生效）；root 文件失败时如实进报告，不提权
- `com.apple.*` 按 Label 与文件名双判，只计数绝不列出
- 边界说明：新版 macOS「登录项」走 BTM 存储（未公开二进制格式），不解析不猜测；第三方登录项绝大多数同时以启动代理形式存在

### 目录分析 · 空间可视化（treemap）

- 列表 / 可视化一键切换：squarified treemap 按面积铺满当前层级
- 点击文件夹下钻（面包屑 + 上一级），点击文件在 Finder 定位，悬停显示名称/大小/分级
- tile 上限 100，超出合并「其余」块；treemap 只读，勾选与清理仍在列表完成

### 空间洞察 · 相似图片检测（第三模式）

- dHash 感知指纹（17×16 灰度，256 位汉明距离）+ **平均亮度护栏**（防纯色图 dHash 全 0 位误判）
- 每组显示缩略图 / 像素尺寸 / 体积；**保留建议 = 像素最多 > 文件最大 > 路径字典序**；一键清理多余副本（强制废纸篓，失败项留组）
- 参与下限默认 100KB 可调（≥100KB / 1MB / 10MB / 不限）
- 损坏 / 伪装扩展名的「图片」在指纹阶段解不出图即跳过；UI 明确「相似 ≠ 字节级重复」

### 重复文件检测三项增强（v1.3.0 后续）

- 三级漏斗（size → 首/尾 4KB 采样哈希 → 全量 SHA-256）
- 判重阈值（默认 ≥1MB 可调；小文件只报数量不列条目）
- 智能保留建议（`DuplicateKeepAdvisor`：规范位置 > 最新修改 > 无副本标记）

### 其他

- 开发者缓存条目显示名细分（中英双语）、「按应用」组名回落工具名
- 清理历史新增「应用卸载」「启动项」来源
- CI 加 `timeout-minutes: 30`；`build-app.sh` 产物版本与 `project.yml` 一致性校验

## 文档

- README：最近更新、新功能说明、测试数 109 → 165、版本历史
- `docs/ARCHITECTURE.md`：新增 §3.5–3.8（重复文件 / 应用卸载 / 启动项 / 可视化与相似图片）、模块表补齐
- `docs/CODE_REVIEW.md`：新增第十一至十五节（含 treemap 行方向 bug 复盘）
- `SECURITY.md`（中英）：扫描范围补全启动项与相似图片（均为只读发现、删除只走废纸篓）
- `CONTRIBUTING.md`：测试数 165

## 验证

- `xcodebuild ... test`：**165/165 通过**，零源码警告
- Debug 启动冒烟通过（新 Tab / 新模式渲染正常）
- `./build-app.sh`：产物 1.4.0（`CFBundleVersion` 6）、`x86_64 arm64`、ad-hoc 签名；`verify-app-bundle.swift` 通过
