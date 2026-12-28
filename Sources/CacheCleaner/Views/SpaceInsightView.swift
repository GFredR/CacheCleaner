import SwiftUI

/// 空间洞察：分析指定目录里的大文件 & 重复文件，支持 Finder 定位、删到废纸篓、清理多余副本
struct SpaceInsightView: View {
    // @StateObject：SwiftUI 订阅其 objectWillChange，@Published 变化才会驱动重绘。
    // 用 @State 会导致选目录/扫描后界面毫无反应（曾因此"完全不好使"）。
    @StateObject private var model = SpaceInsightModel()
    @AppStorage("fontSize") private var fontSize: Double = 13
    @State private var confirmDeleteLargest = false
    @State private var groupToClean: DuplicateGroup?
    @State private var groupToCleanSimilar: SimilarImageGroup?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .alert("删除大文件到废纸篓？", isPresented: $confirmDeleteLargest) {
            Button("删除 \(model.selectedLargeFiles.count) 个文件", role: .destructive) {
                model.trashSelectedLargeFiles()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将选中的 \(model.selectedLargeFiles.count) 个大文件移入废纸篓，可恢复。共 \(SizeFormatter.string(from: model.selectedLargeBytes))。")
        }
        .alert("清理多余副本？", isPresented: cleanupPresented, presenting: groupToClean) { group in
            Button("清理 \(group.files.count - 1) 份", role: .destructive) {
                model.cleanupDuplicateGroup(group.id)
                groupToClean = nil
            }
            Button("取消", role: .cancel) { groupToClean = nil }
        } message: { group in
            let keep = DuplicateKeepAdvisor.recommendedKeep(in: group.files) ?? group.files[0]
            return Text("每组保留 \(keep.url.lastPathComponent)，其余 \(group.files.count - 1) 份副本移入废纸篓（可恢复），释放约 \(group.wastedString)。")
        }
        .alert("清理相似图片？", isPresented: cleanupSimilarPresented, presenting: groupToCleanSimilar) { group in
            Button("清理 %lld 张".localized(Int64(group.images.count - 1)), role: .destructive) {
                model.cleanupSimilarGroup(group.id)
                groupToCleanSimilar = nil
            }
            Button("取消", role: .cancel) { groupToCleanSimilar = nil }
        } message: { group in
            let keep = group.images.first(where: { $0.id == group.suggestedKeepID }) ?? group.images[0]
            return Text("将保留「%@」（%lld×%lld，清晰度最高），其余 %lld 张移入废纸篓（可恢复），释放约 %@。"
                .localized(keep.url.lastPathComponent,
                           Int64(keep.pixelWidth), Int64(keep.pixelHeight),
                           Int64(group.images.count - 1), group.wastedString))
        }
        .alert("删除完成", isPresented: deleteReportPresented, presenting: model.deleteReport) { _ in
            Button("好", role: .cancel) {}
        } message: { report in
            Text(report.summary)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("空间洞察")
                    .font(.system(size: fontSize + 5, weight: .bold))
                Text(model.rootName.isEmpty ? "选择一个目录，查看其中的大文件和重复文件"
                     : "正在检查：\(model.rootName) · 已扫描 \(model.scannedCount) 个文件")
                    .font(.system(size: fontSize - 1))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if model.isScanning {
                Button("取消") { model.cancelScan() }
                    .font(.system(size: fontSize - 1))
            } else {
                Button {
                    model.chooseDirectory()
                } label: {
                    Label(model.rootURL == nil ? "选择目录" : "更换目录",
                          systemImage: "folder.badge.plus")
                    .font(.system(size: fontSize))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
    }

    /// Picker 通过自定义 Binding 调 `selectMode`：绑定设值先改 mode，再触发补扫。
    /// 旧实现让 Picker 直接写 `model.mode`，onChange 里再调用带 `guard mode != newMode` 的
    /// switchMode，结果永远提前返回、切模式从来不会开扫。
    private var modeSelection: Binding<SpaceInsightModel.Mode> {
        Binding(
            get: { model.mode },
            set: { model.selectMode($0) }
        )
    }

    private var modePicker: some View {
        Picker("", selection: modeSelection) {
            ForEach(SpaceInsightModel.Mode.allCases) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 420)
    }

    @ViewBuilder
    private var content: some View {
        if model.rootURL == nil {
            emptyRoot
        } else if model.isScanning {
            scanningView
        } else if model.mode == .largest {
            largestList
        } else if model.mode == .similar {
            similarList
        } else {
            duplicateList
        }
    }

    private var emptyRoot: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: fontSize + 30))
                .foregroundStyle(.tertiary)
            Text("还没有选择目录")
                .font(.system(size: fontSize + 4, weight: .semibold))
            Text("点击上方「选择目录」，工具会分析其中的最大文件、重复文件与相似图片，可定位或在 Finder 中操作")
                .font(.system(size: fontSize - 1))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var scanningView: some View {
        VStack(spacing: 12) {
            Spacer()
            ProgressView()
                .progressViewStyle(.circular)
            Text("正在扫描 \(model.scannedCount) 个文件…")
                .font(.system(size: fontSize - 1))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
    }

    private var largestList: some View {
        VStack(spacing: 0) {
            modePicker.padding(.vertical, 8)
            if !model.largestFiles.isEmpty {
                selectionBar
            }
            Divider()
            if model.largestFiles.isEmpty {
                emptyResult("没有发现大文件")
            } else {
                List {
                    ForEach(Array(model.largestFiles.enumerated()), id: \.element.id) { index, file in
                        LargeFileRow(
                            rank: index + 1,
                            file: file,
                            fontSize: fontSize,
                            isSelected: model.selectedLargeFileIDs.contains(file.id),
                            onToggle: { model.toggleLargeFileSelection(file.id) },
                            onReveal: { model.revealInFinder(file.url) }
                        )
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    /// 大文件勾选操作栏：全选 / 清空 / 已选统计 / 删除到废纸篓
    private var selectionBar: some View {
        HStack(spacing: 10) {
            Button(model.selectedLargeFileIDs.count == model.largestFiles.count ? "取消全选" : "全选") {
                if model.selectedLargeFileIDs.count == model.largestFiles.count {
                    model.clearLargeFileSelection()
                } else {
                    model.selectAllLargest()
                }
            }
            .font(.system(size: fontSize - 1))
            Text("已选 \(model.selectedLargeFileIDs.count) 个 · \(SizeFormatter.string(from: model.selectedLargeBytes))")
                .font(.system(size: fontSize - 1))
                .foregroundStyle(.secondary)
            Spacer()
            Button(role: .destructive) {
                guard !model.selectedLargeFileIDs.isEmpty else { return }
                confirmDeleteLargest = true
            } label: {
                Label("删除到废纸篓", systemImage: "trash")
                    .font(.system(size: fontSize - 1))
            }
            .buttonStyle(.bordered)
            .disabled(model.selectedLargeFileIDs.isEmpty || model.isDeleting)
            if model.isDeleting {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    /// 判重阈值 Picker 的绑定：走 setDuplicateMinBytes，改阈值即重扫
    private var thresholdSelection: Binding<Int64> {
        Binding(
            get: { model.duplicateMinBytes },
            set: { model.setDuplicateMinBytes($0) }
        )
    }

    private var thresholdPicker: some View {
        HStack {
            Spacer()
            Picker("判重下限", selection: thresholdSelection) {
                ForEach(SpaceInsightModel.MinBytesOption.allCases) { option in
                    Text(option.label).tag(option.bytes)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: 150)
            .font(.system(size: fontSize - 1))
            .help("小于该体积的文件不参与重复判重（清理价值小、噪音大）")
            .accessibilityLabel("判重下限")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    /// 相似图片参与下限 Picker 的绑定：走 setSimilarMinBytes，改阈值即重扫
    private var similarThresholdSelection: Binding<Int64> {
        Binding(
            get: { model.similarMinBytes },
            set: { model.setSimilarMinBytes($0) }
        )
    }

    private var similarThresholdPicker: some View {
        HStack {
            Spacer()
            Picker("参与下限", selection: similarThresholdSelection) {
                ForEach(SpaceInsightModel.SimilarMinBytesOption.allCases) { option in
                    Text(option.label).tag(option.bytes)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: 150)
            .font(.system(size: fontSize - 1))
            .help("小于该体积的图片不参与相似比对（清理价值小、噪音大）")
            .accessibilityLabel("相似图片参与下限")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private var similarList: some View {
        VStack(spacing: 0) {
            modePicker.padding(.vertical, 8)
            Divider()
            similarThresholdPicker
            Divider()
            if model.similarGroups.isEmpty {
                emptyResult("没有发现相似图片")
            } else {
                let total = model.similarGroups.reduce(0) { $0 + $1.wastedBytes }
                List {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("发现 %lld 组相似图片，共可释放 %@（保留每组建议项）"
                            .localized(Int64(model.similarGroups.count), SizeFormatter.string(from: total)))
                            .font(.system(size: fontSize - 1))
                            .foregroundStyle(.secondary)
                        if model.similarIgnoredSmallImages > 0 {
                            Text("另有 %lld 张小于阈值的图片未参与比对".localized(Int64(model.similarIgnoredSmallImages)))
                                .font(.system(size: fontSize - 2))
                                .foregroundStyle(.tertiary)
                        }
                        Text("相似 = 视觉相近（缩放/轻度压缩差异也会命中），不是字节级重复；字节级完全相同请用「重复文件」模式")
                            .font(.system(size: fontSize - 2))
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(model.similarGroups) { group in
                        SimilarGroupRow(group: group, fontSize: fontSize, isDeleting: model.isDeleting) {
                            groupToClean = nil
                            groupToCleanSimilar = group
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var duplicateList: some View {
        VStack(spacing: 0) {
            modePicker.padding(.vertical, 8)
            Divider()
            thresholdPicker
            Divider()
            if model.duplicateGroups.isEmpty {
                emptyResult("没有发现重复文件")
            } else {
                let total = model.duplicateGroups.reduce(0) { $0 + $1.wastedBytes }
                List {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("发现 \(model.duplicateGroups.count) 组重复文件，共可释放 \(SizeFormatter.string(from: total))")
                            .font(.system(size: fontSize - 1))
                            .foregroundStyle(.secondary)
                        if model.duplicateIgnoredSmallFiles > 0 {
                            // 阈值过滤是刻意的：小文件判重没有清理价值，只提示数量不列条目
                            Text("另有 %lld 个小于阈值的小文件疑似重复，未纳入判重".localized(Int64(model.duplicateIgnoredSmallFiles)))
                                .font(.system(size: fontSize - 2))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    ForEach(model.duplicateGroups) { group in
                        DuplicateGroupRow(group: group, fontSize: fontSize, isDeleting: model.isDeleting) {
                            groupToClean = group
                        }
                    }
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

    private var cleanupPresented: Binding<Bool> {
        Binding(
            get: { groupToClean != nil },
            set: { if !$0 { groupToClean = nil } }
        )
    }

    private var cleanupSimilarPresented: Binding<Bool> {
        Binding(
            get: { groupToCleanSimilar != nil },
            set: { if !$0 { groupToCleanSimilar = nil } }
        )
    }

    private var deleteReportPresented: Binding<Bool> {
        Binding(
            get: { model.deleteReport != nil },
            set: { if !$0 { model.deleteReport = nil } }
        )
    }
}

private struct LargeFileRow: View {
    let rank: Int
    let file: LargeFileItem
    let fontSize: Double
    let isSelected: Bool
    let onToggle: () -> Void
    let onReveal: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggle) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: fontSize + 2))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(isSelected ? "取消选择" : "选择")
            .accessibilityLabel(isSelected ? "取消选择 \(file.url.lastPathComponent)" : "选择 \(file.url.lastPathComponent)")

            Text("#\(rank)")
                .font(.system(size: fontSize - 1, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 34, alignment: .trailing)
                .monospacedDigit()
            Image(systemName: "doc.fill")
                .font(.system(size: fontSize))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.url.lastPathComponent)
                    .font(.system(size: fontSize, weight: .medium))
                    .lineLimit(1)
                Text(file.url.path)
                    .font(.system(size: fontSize - 3))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button(action: onReveal) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: fontSize - 1))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("在 Finder 中显示")
            .accessibilityLabel("在 Finder 中显示 \(file.url.lastPathComponent)")

            Text(file.sizeString)
                .font(.system(size: fontSize).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 84, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }
}

private struct DuplicateGroupRow: View {
    let group: DuplicateGroup
    let fontSize: Double
    let isDeleting: Bool
    let onCleanup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: fontSize))
                    .foregroundStyle(.orange)
                Text("\(group.files.count) 份相同 · 单份 \(group.sizeString) · 可释放 \(group.wastedString)")
                    .font(.system(size: fontSize, weight: .medium))
                Spacer()
                Button {
                    onCleanup()
                } label: {
                    Label("清理多余副本", systemImage: "trash")
                        .font(.system(size: fontSize - 1))
                }
                .buttonStyle(.bordered)
                .disabled(isDeleting)
                .help("保留一份，其余移入废纸篓（可恢复）")
            }
            let keep = DuplicateKeepAdvisor.recommendedKeep(in: group.files)
            ForEach(group.files) { file in
                HStack(spacing: 8) {
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(file.url.path)
                        .font(.system(size: fontSize - 3))
                        .foregroundStyle(file.id == keep?.id ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    if file.id == keep?.id {
                        Text("建议保留".localized)
                            .font(.system(size: fontSize - 3, weight: .medium))
                            .foregroundStyle(.green)
                    }
                    Spacer()
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// 相似图片组行：缩略图 + 像素尺寸 + 体积 + 建议保留标记 + 清理按钮
private struct SimilarGroupRow: View {
    let group: SimilarImageGroup
    let fontSize: Double
    let isDeleting: Bool
    let onCleanup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "photo.stack.fill")
                    .font(.system(size: fontSize))
                    .foregroundStyle(.orange)
                Text("%lld 张相似 · 可释放 %@".localized(Int64(group.images.count), group.wastedString))
                    .font(.system(size: fontSize, weight: .medium))
                Spacer()
                Button {
                    onCleanup()
                } label: {
                    Label("清理多余副本", systemImage: "trash")
                        .font(.system(size: fontSize - 1))
                }
                .buttonStyle(.bordered)
                .disabled(isDeleting)
                .help("保留清晰度最高的一张，其余移入废纸篓（可恢复）")
            }
            ForEach(group.images) { image in
                similarItemRow(image)
            }
        }
        .padding(.vertical, 4)
    }

    private func similarItemRow(_ image: SimilarImageItem) -> some View {
        let isKeep = image.id == group.suggestedKeepID
        return HStack(spacing: 10) {
            Group {
                if let thumbnail = ImageThumbnailStore.thumbnail(at: image.url, maxPixel: 48) {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: fontSize))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(image.url.lastPathComponent)
                    .font(.system(size: fontSize - 1, weight: isKeep ? .medium : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("%lld × %lld · %@".localized(Int64(image.pixelWidth), Int64(image.pixelHeight),
                                                  SizeFormatter.string(from: image.size)))
                    .font(.system(size: fontSize - 3).monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(image.url.deletingLastPathComponent().path)
                    .font(.system(size: fontSize - 3))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer()
            if isKeep {
                Text("建议保留".localized)
                    .font(.system(size: fontSize - 3, weight: .medium))
                    .foregroundStyle(.green)
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([image.url])
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: fontSize - 1))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("在 Finder 中显示")
            .accessibilityLabel("在 Finder 中显示 \(image.url.lastPathComponent)")
        }
        .padding(.vertical, 2)
    }
}

