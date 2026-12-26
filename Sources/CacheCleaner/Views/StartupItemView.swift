import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 启动项页：管理三类 launchd 自启动配置（用户启动代理 / 全局启动代理 / 系统守护进程）。
/// 移除 = .plist 移入废纸篓（可恢复，重启或注销后彻底生效）；失效项默认勾选，正常项手动勾选。
struct StartupItemView: View {
    @StateObject private var model = StartupItemModel()
    @AppStorage("fontSize") private var fontSize: Double = 13
    @State private var filter: Filter = .all
    @State private var showRemoveConfirm = false

    enum Filter: String, CaseIterable, Identifiable {
        case all, userAgents, globalAgents, daemons
        var id: String { rawValue }

        var label: String {
            switch self {
            case .all: return "全部".localized
            case .userAgents: return StartupDomain.userAgents.displayName
            case .globalAgents: return StartupDomain.globalAgents.displayName
            case .daemons: return StartupDomain.daemons.displayName
            }
        }

        var domain: StartupDomain? {
            switch self {
            case .all: return nil
            case .userAgents: return .userAgents
            case .globalAgents: return .globalAgents
            case .daemons: return .daemons
            }
        }
    }

    private var visibleItems: [StartupItem] {
        guard let domain = filter.domain else { return model.items }
        return model.items.filter { $0.domain == domain }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            filterPicker.padding(.vertical, 6)
            Divider()
            content
        }
        .onAppear {
            if !model.isScanning, model.items.isEmpty {
                model.startScan()
            }
        }
        .alert("移除启动项？", isPresented: $showRemoveConfirm) {
            Button("移除 %lld 项".localized(Int64(model.selectedItems.count)), role: .destructive) {
                model.removeSelected()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(verbatim: confirmMessage)
        }
        .alert("操作完成", isPresented: reportPresented, presenting: model.report) { _ in
            Button("好", role: .cancel) {}
        } message: { report in
            Text(verbatim: report.summary)
        }
    }

    // MARK: - 头部与筛选

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("启动项")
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
                    Label(model.items.isEmpty ? "开始扫描" : "重新扫描", systemImage: "magnifyingglass")
                        .font(.system(size: fontSize))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
    }

    private var subtitle: String {
        if model.isScanning {
            return "正在扫描启动项…".localized
        }
        let broken = model.items.filter { $0.isBroken }.count
        if model.systemCount > 0 {
            return "发现 %lld 个启动项（%lld 个已失效），另有 %lld 个系统项不参与管理"
                .localized(Int64(model.items.count), Int64(broken), Int64(model.systemCount))
        }
        return "发现 %lld 个启动项（%lld 个已失效）"
            .localized(Int64(model.items.count), Int64(broken))
    }

    private var filterPicker: some View {
        Picker("", selection: $filter) {
            ForEach(StartupItemView.Filter.allCases) { f in
                Text(f.label).tag(f)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 420)
        .disabled(model.isScanning)
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if model.isScanning {
            scanningView
        } else if visibleItems.isEmpty {
            emptyResult
        } else {
            itemList
        }
    }

    private var scanningView: some View {
        VStack(spacing: 10) {
            Spacer()
            ProgressView()
                .controlSize(.regular)
            Text("正在扫描启动项…")
                .font(.system(size: fontSize - 1))
                .foregroundStyle(.secondary)
            Button("取消") { model.cancelScan() }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyResult: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "checkmark.circle")
                .font(.system(size: fontSize + 24))
                .foregroundStyle(.green)
            Text("该分类下没有启动项")
                .font(.system(size: fontSize + 2, weight: .medium))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var itemList: some View {
        List {
            Text("失效项（程序已不存在或配置损坏）默认勾选；正常启动项影响应用行为，请逐条确认后手动勾选。移除会把 .plist 移入废纸篓（可恢复），重启或注销后彻底生效。")
                .font(.system(size: fontSize - 2))
                .foregroundStyle(.tertiary)
            ForEach(visibleItems) { item in
                StartupRowView(
                    item: item,
                    fontSize: fontSize,
                    isSelected: model.selectedIDs.contains(item.id),
                    isWorking: model.isWorking,
                    onToggle: { model.toggle(item.id) }
                )
            }
            HStack {
                Spacer()
                Button {
                    showRemoveConfirm = true
                } label: {
                    Label("移除所选", systemImage: "trash")
                        .font(.system(size: fontSize - 1))
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isWorking || model.selectedItems.isEmpty)
            }
            .padding(.vertical, 4)
        }
        .listStyle(.inset)
    }

    private var confirmMessage: String {
        let selected = model.selectedItems
        var text = "将把 %lld 个启动项配置移入废纸篓（可恢复），重启或注销后彻底生效。"
            .localized(Int64(selected.count))
        let cautious = selected.filter { $0.domain.isCautious }.count
        if cautious > 0 {
            text += "\n" + "包含 %lld 个谨慎项（全局代理/系统守护进程，影响整机、可能需要管理员权限），请确认后再执行。"
                .localized(Int64(cautious))
        }
        return text
    }

    private var reportPresented: Binding<Bool> {
        Binding(
            get: { model.report != nil },
            set: { if !$0 { model.report = nil } }
        )
    }
}

// MARK: - 行视图

/// 启动项行：勾选框 + 图标 + 名称/Label + 域与状态标记 + 路径；移除通过勾选 + 底部按钮统一执行
private struct StartupRowView: View {
    let item: StartupItem
    let fontSize: Double
    let isSelected: Bool
    let isWorking: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggle) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: fontSize + 1))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("启动项 \(item.displayTitle)")

            Image(nsImage: icon)
                .resizable()
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.displayTitle)
                        .font(.system(size: fontSize, weight: .medium))
                        .lineLimit(1)
                    Text(item.domain.displayName)
                        .font(.system(size: fontSize - 3))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        .help(item.domain.helpText)
                }
                HStack(spacing: 6) {
                    if item.isBroken {
                        flag("失效".localized, color: .red)
                    }
                    if item.isDisabled {
                        flag("已禁用".localized, color: .gray)
                    }
                    if item.isRunAtLoad {
                        flag("开机自启".localized, color: .blue)
                    }
                    if item.isKeepAlive {
                        flag("常驻".localized, color: .purple)
                    }
                    if item.domain.isCautious {
                        flag("谨慎".localized, color: .orange)
                    }
                    Text(item.label)
                        .font(.system(size: fontSize - 3))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text(item.plistURL.path)
                    .font(.system(size: fontSize - 3))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer()
            if item.isBroken, let program = item.program {
                Text("程序不存在：%@".localized(program))
                    .font(.system(size: fontSize - 3))
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(program)
            }
        }
        .padding(.vertical, 3)
    }

    private var icon: NSImage {
        if let program = item.program,
           FileManager.default.fileExists(atPath: program) {
            return NSWorkspace.shared.icon(forFile: program)
        }
        return NSWorkspace.shared.icon(for: .unixExecutable)
    }

    private func flag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: fontSize - 3, weight: .medium))
            .foregroundStyle(color)
    }
}
