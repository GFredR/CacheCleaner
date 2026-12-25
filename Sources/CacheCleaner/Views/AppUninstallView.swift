import SwiftUI
import AppKit

/// 应用卸载页：已安装 App（本体 + 关联数据）完整卸载 & 已卸载 App 的残留清理。
/// 所有删除一律移入废纸篓（可恢复）；谨慎项（沙盒容器、按名匹配的共享目录）默认不勾选。
struct AppUninstallView: View {
    @StateObject private var model = AppUninstallModel()
    @AppStorage("fontSize") private var fontSize: Double = 13
    @State private var appToUninstall: InstalledAppInfo?
    @State private var showOrphanConfirm = false
    @State private var expandedAppIDs: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            modePicker.padding(.vertical, 6)
            Divider()
            content
        }
        .onAppear {
            if !model.isScanning, model.apps.isEmpty, model.orphans.isEmpty {
                model.startScan()
            }
        }
        .alert("卸载确认", isPresented: uninstallPresented, presenting: appToUninstall) { app in
            Button("卸载", role: .destructive) {
                model.uninstall(app: app)
                appToUninstall = nil
            }
            Button("取消", role: .cancel) { appToUninstall = nil }
        } message: { app in
            uninstallMessage(app)
        }
        .alert("清理残留？", isPresented: $showOrphanConfirm) {
            Button("清理 %lld 项".localized(Int64(model.selectedOrphans.count)), role: .destructive) {
                model.cleanSelectedOrphans()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(verbatim: "将把选中的 %lld 个残留条目移入废纸篓（可恢复），共 %@。"
                .localized(Int64(model.selectedOrphans.count), SizeFormatter.string(from: model.selectedOrphanBytes)))
        }
        .alert("操作完成", isPresented: reportPresented, presenting: model.report) { _ in
            Button("好", role: .cancel) {}
        } message: { report in
            Text(verbatim: report.summary)
        }
    }

    // MARK: - 头部与模式

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("应用卸载")
                    .font(.system(size: fontSize + 5, weight: .bold))
                Text(subtitle)
                    .font(.system(size: fontSize - 1))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if model.isScanning {
                Button("取消") { model.cancelScan() }
                    .font(.system(size: fontSize - 1))
            } else {
                Button {
                    model.startScan()
                } label: {
                    Label(model.apps.isEmpty && model.orphans.isEmpty ? "开始扫描" : "重新扫描",
                          systemImage: "magnifyingglass")
                        .font(.system(size: fontSize))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
    }

    private var subtitle: String {
        if model.isScanning {
            return model.scanTotal > 0
                ? "已处理 %lld / %lld 个文件".localized(Int64(model.scannedCount), Int64(model.scanTotal))
                : "正在统计应用与关联数据体积…".localized
        }
        switch model.mode {
        case .installed:
            let total = model.apps.reduce(0) { $0 + $1.totalSize }
            return "发现 %lld 个应用，共占用 %@".localized(Int64(model.apps.count), SizeFormatter.string(from: total))
        case .orphans:
            let total = model.orphans.reduce(0) { $0 + $1.size }
            return "发现 %lld 个残留条目，共 %@".localized(Int64(model.orphans.count), SizeFormatter.string(from: total))
        }
    }

    private var modePicker: some View {
        Picker("", selection: $model.mode) {
            ForEach(AppUninstallModel.Mode.allCases) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 240)
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if model.isScanning {
            scanningView
        } else if model.mode == .installed {
            appsList
        } else {
            orphansList
        }
    }

    private var scanningView: some View {
        VStack(spacing: 10) {
            Spacer()
            ProgressView(value: model.scanTotal > 0 ? Double(model.scannedCount) / Double(model.scanTotal) : 0)
                .frame(maxWidth: 320)
            Text("正在统计应用与关联数据体积…")
                .font(.system(size: fontSize - 1))
                .foregroundStyle(.secondary)
            Button("取消") { model.cancelScan() }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var appsList: some View {
        Group {
            if model.apps.isEmpty {
                emptyResult("未发现可卸载的第三方应用")
            } else {
                List {
                    Text("谨慎项（沙盒容器、可能被多个应用共享的目录）默认不勾选；所有删除一律移入废纸篓")
                        .font(.system(size: fontSize - 2))
                        .foregroundStyle(.tertiary)
                    ForEach(model.apps) { app in
                        AppRowView(
                            app: app,
                            fontSize: fontSize,
                            isExpanded: expandedAppIDs.contains(app.id),
                            selectedRelated: model.selectedRelatedIDs,
                            isWorking: model.isWorking,
                            onToggleExpand: { toggleExpand(app.id) },
                            onToggleItem: { model.toggleRelated($0) },
                            onUninstall: { appToUninstall = app }
                        )
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var orphansList: some View {
        Group {
            if model.orphans.isEmpty {
                emptyResult("暂无残留；卸载应用后其遗留目录会出现在这里")
            } else {
                List {
                    Text("发现 %lld 个残留条目，共 %@"
                        .localized(Int64(model.orphans.count),
                                   SizeFormatter.string(from: model.orphans.reduce(0) { $0 + $1.size })))
                        .font(.system(size: fontSize - 1))
                        .foregroundStyle(.secondary)
                    ForEach(model.orphans) { item in
                        OrphanRowView(
                            item: item,
                            fontSize: fontSize,
                            isSelected: model.selectedOrphanIDs.contains(item.id),
                            onToggle: { model.toggleOrphan(item.id) }
                        )
                    }
                    HStack {
                        Spacer()
                        Button {
                            showOrphanConfirm = true
                        } label: {
                            Label("清理所选残留", systemImage: "trash")
                                .font(.system(size: fontSize - 1))
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isWorking || model.selectedOrphans.isEmpty)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
    }

    private func emptyResult(_ text: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "checkmark.circle")
                .font(.system(size: fontSize + 24))
                .foregroundStyle(.green)
            Text(text)
                .font(.system(size: fontSize + 2, weight: .medium))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func toggleExpand(_ id: String) {
        if expandedAppIDs.contains(id) { expandedAppIDs.remove(id) }
        else { expandedAppIDs.insert(id) }
    }

    // MARK: - 确认弹窗

    private func uninstallMessage(_ app: InstalledAppInfo) -> Text {
        let selected = app.relatedItems.filter { model.selectedRelatedIDs.contains($0.id) }
        let bytes = app.bundleSize + selected.reduce(0) { $0 + $1.size }
        let cautious = selected.filter { $0.isCautious }.count
        var text = "将卸载「%@」：App 本体 + %lld 个关联目录，共 %@，全部移入废纸篓（可恢复）。"
            .localized(app.name, Int64(selected.count), SizeFormatter.string(from: bytes))
        if cautious > 0 {
            text += "\n" + "包含 %lld 个谨慎项（沙盒容器/共享目录），请确认后再执行。".localized(Int64(cautious))
        }
        return Text(verbatim: text)
    }

    private var uninstallPresented: Binding<Bool> {
        Binding(
            get: { appToUninstall != nil },
            set: { if !$0 { appToUninstall = nil } }
        )
    }

    private var reportPresented: Binding<Bool> {
        Binding(
            get: { model.report != nil },
            set: { if !$0 { model.report = nil } }
        )
    }
}

// MARK: - 行视图

/// 已安装 App 行：图标 + 名称/bundle id + 总占用 + 卸载按钮；展开显示关联数据勾选
private struct AppRowView: View {
    let app: InstalledAppInfo
    let fontSize: Double
    let isExpanded: Bool
    let selectedRelated: Set<UUID>
    let isWorking: Bool
    let onToggleExpand: () -> Void
    let onToggleItem: (UUID) -> Void
    let onUninstall: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button(action: onToggleExpand) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: fontSize - 2, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "折叠关联数据" : "展开关联数据")
                .accessibilityLabel(isExpanded ? "折叠关联数据 \(app.name)" : "展开关联数据 \(app.name)")

                Image(nsImage: NSWorkspace.shared.icon(forFile: app.appURL.path))
                    .resizable()
                    .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name)
                        .font(.system(size: fontSize, weight: .medium))
                        .lineLimit(1)
                    if let bid = app.bundleID {
                        Text(bid)
                            .font(.system(size: fontSize - 3))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer()
                Text(SizeFormatter.string(from: app.totalSize))
                    .font(.system(size: fontSize).monospacedDigit())
                    .foregroundStyle(.secondary)
                Button(action: onUninstall) {
                    Label("卸载", systemImage: "trash")
                        .font(.system(size: fontSize - 1))
                }
                .buttonStyle(.bordered)
                .disabled(isWorking)
                .help("App 本体与勾选的关联数据一并移入废纸篓（可恢复）")
                .accessibilityLabel("卸载 \(app.name)")
            }

            if isExpanded {
                if app.relatedItems.isEmpty {
                    Text("未发现关联数据")
                        .font(.system(size: fontSize - 2))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 34)
                }
                ForEach(app.relatedItems) { item in
                    HStack(spacing: 8) {
                        Button {
                            onToggleItem(item.id)
                        } label: {
                            Image(systemName: selectedRelated.contains(item.id) ? "checkmark.square.fill" : "square")
                                .font(.system(size: fontSize + 1))
                                .foregroundStyle(selectedRelated.contains(item.id) ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.kind.displayName)（\(item.url.lastPathComponent)）")

                        Image(systemName: item.kind.systemImage)
                            .font(.system(size: fontSize - 2))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text(item.kind.displayName)
                            .font(.system(size: fontSize - 2, weight: .medium))
                            .frame(width: 76, alignment: .leading)
                        if item.isCautious {
                            Text("谨慎".localized)
                                .font(.system(size: fontSize - 3, weight: .medium))
                                .foregroundStyle(.orange)
                        }
                        Text(item.url.path)
                            .font(.system(size: fontSize - 3))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        Text(SizeFormatter.string(from: item.size))
                            .font(.system(size: fontSize - 1).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 34)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// 残留条目行
private struct OrphanRowView: View {
    let item: AppRelatedItem
    let fontSize: Double
    let isSelected: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggle) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: fontSize + 1))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.kind.displayName)（\(item.url.lastPathComponent)）")

            Image(systemName: item.kind.systemImage)
                .font(.system(size: fontSize - 2))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(item.kind.displayName)
                .font(.system(size: fontSize - 2, weight: .medium))
                .frame(width: 76, alignment: .leading)
            if item.isCautious {
                Text("谨慎".localized)
                    .font(.system(size: fontSize - 3, weight: .medium))
                    .foregroundStyle(.orange)
            }
            Text(item.url.path)
                .font(.system(size: fontSize - 3))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer()
            Text(SizeFormatter.string(from: item.size))
                .font(.system(size: fontSize - 1).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}
