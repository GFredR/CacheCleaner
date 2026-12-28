import SwiftUI

/// 目录分析 · 空间可视化：squarified treemap 铺满当前层级，点击文件夹下钻、面包屑返回。
/// 只读视图（勾选/清理仍在列表模式完成）；tile 数上限内合并「其余」为一块不可点的尾块。
struct DirectoryTreemapView: View {
    @ObservedObject var model: DirectoryAnalysisModel
    @AppStorage("fontSize") private var fontSize: Double = 13
    /// 下钻链（最后一个是当前焦点；空 = 根）
    @State private var focusChain: [DirectoryNode] = []
    @State private var hoveredNode: DirectoryNode?

    /// 单屏最多渲染的 tile 数（超出部分合并成「其余」块，避免上千 ZStack 子视图）
    private let maxTiles = 100

    private var currentChildren: [DirectoryNode] {
        (focusChain.last?.children ?? model.tree)
            .filter { $0.size > 0 }
            .sorted { $0.size > $1.size }
    }

    var body: some View {
        VStack(spacing: 0) {
            breadcrumbBar
            Divider()
            GeometryReader { geo in
                treemap(in: geo.size)
            }
            Divider()
            infoBar
        }
        .onChange(of: model.tree) { _ in
            // 重新扫描/清理后树重建：旧 focus 节点 id 已失效，回到根
            focusChain = []
            hoveredNode = nil
        }
        .onChange(of: model.rootURL) { _ in
            focusChain = []
            hoveredNode = nil
        }
    }

    // MARK: - 面包屑与信息栏

    private var breadcrumbBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.grid.3x3.square")
                .font(.system(size: fontSize - 1))
                .foregroundStyle(.secondary)
            Text("可视化".localized)
                .font(.system(size: fontSize - 1, weight: .medium))
            if !focusChain.isEmpty {
                Button {
                    focusChain.removeLast()
                    hoveredNode = nil
                } label: {
                    Label("上一级".localized, systemImage: "chevron.left")
                        .font(.system(size: fontSize - 2))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("返回上一级目录")
                .accessibilityLabel("返回上一级目录")
            }
            Text(breadcrumbText)
                .font(.system(size: fontSize - 2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer()
            Text("点击文件夹下钻；勾选与清理请在列表模式完成".localized)
                .font(.system(size: fontSize - 3))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var breadcrumbText: String {
        ([model.rootName] + focusChain.map(\.name)).joined(separator: " / ")
    }

    private var infoBar: some View {
        HStack(spacing: 8) {
            if let node = hoveredNode {
                Image(systemName: node.isFolder ? "folder.fill" : "doc.fill")
                    .font(.system(size: fontSize - 1))
                    .foregroundStyle(node.isFolder ? Color.blue : (node.level?.color ?? .secondary))
                Text(node.name)
                    .font(.system(size: fontSize - 1, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(node.sizeString)
                    .font(.system(size: fontSize - 1).monospacedDigit())
                    .foregroundStyle(.secondary)
                if let level = node.level {
                    Text(level.label)
                        .font(.system(size: fontSize - 3, weight: .medium))
                        .foregroundStyle(level.color)
                }
                if node.isFolder {
                    Text("含 %lld 个文件".localized(Int64(node.fileCount)))
                        .font(.system(size: fontSize - 3))
                        .foregroundStyle(.tertiary)
                }
                Text(node.url.path)
                    .font(.system(size: fontSize - 3))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            } else {
                Text("当前层级：%@，共 %@".localized(breadcrumbText,
                                                SizeFormatter.string(from: currentTotalSize)))
                    .font(.system(size: fontSize - 2))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }

    private var currentTotalSize: Int64 {
        currentChildren.reduce(0) { $0 + $1.size }
    }

    // MARK: - Treemap

    /// 可视化里「其余」合并块的固定 id（不与真实节点冲突）
    private static let remainderID = UUID()

    private func treemap(in size: CGSize) -> some View {
        let bounds = CGRect(origin: .zero, size: size)
        let children = currentChildren
        let shown = Array(children.prefix(maxTiles))
        let remainderCount = children.count - shown.count
        var entries = shown.map { SquarifiedTreemap.Entry(id: $0.id, size: Double($0.size)) }
        if remainderCount > 0, let smallest = shown.last, smallest.size > 0 {
            entries.append(SquarifiedTreemap.Entry(id: Self.remainderID, size: Double(smallest.size)))
        }
        let tiles = SquarifiedTreemap.layout(entries: entries, in: bounds)
        let remainderSize: Int64 = children.dropFirst(maxTiles).reduce(0) { $0 + $1.size }

        return ZStack(alignment: .topLeading) {
            // 背景兜底：极小条目不足以出 tile 时仍可见
            Rectangle().fill(Color.secondary.opacity(0.06))
            ForEach(displayTiles(from: tiles, in: bounds)) { tile in
                tileView(tile, in: bounds)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("空间可视化：\(breadcrumbText)")
        .overlay {
            if remainderCount > 0 {
                // 「其余 N 项」提示（视觉合并块本身不可点）
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Text("其余 %lld 项未单独显示".localized(Int64(remainderCount)))
                            .font(.system(size: fontSize - 3))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                            .help(SizeFormatter.string(from: remainderSize))
                    }
                    .padding(8)
                }
                .allowsHitTesting(false)
            }
        }
    }

    /// 布局坐标（CG 数学，y 向上）翻转到视图坐标（y 向下）
    private func displayTiles(from tiles: [SquarifiedTreemap.Tile], in bounds: CGRect) -> [SquarifiedTreemap.Tile] {
        tiles.map { tile in
            let r = tile.rect
            return SquarifiedTreemap.Tile(
                id: tile.id,
                rect: CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height))
        }
    }

    @ViewBuilder
    private func tileView(_ tile: SquarifiedTreemap.Tile, in bounds: CGRect) -> some View {
        if tile.id == Self.remainderID {
            Rectangle()
                .fill(Color.secondary.opacity(0.10))
                .overlay(alignment: .bottomTrailing) {
                    Text("…".localized)
                        .font(.system(size: fontSize - 3))
                        .foregroundStyle(.tertiary)
                        .padding(3)
                }
        } else if let node = nodeByID(tile.id) {
            tileBody(node: node, rect: tile.rect)
        }
    }

    private func tileBody(node: DirectoryNode, rect: CGRect) -> some View {
        let isHovered = hoveredNode?.id == node.id
        let showLabel = rect.height >= 18 && rect.width >= 56
        let fill: Color = node.isFolder
            ? Color.blue.opacity(isHovered ? 0.45 : 0.30)
            : (node.level?.color ?? .secondary).opacity(isHovered ? 0.55 : 0.38)
        return Rectangle()
            .fill(fill)
            .overlay(
                Rectangle().strokeBorder(
                    isHovered ? Color.primary.opacity(0.5) : Color.white.opacity(0.35),
                    lineWidth: isHovered ? 2 : 1
                )
            )
            .overlay(alignment: .topLeading) {
                if showLabel {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 3) {
                            if node.isFolder {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: fontSize - 4))
                            }
                            Text(node.name)
                                .font(.system(size: fontSize - 3, weight: .medium))
                                .lineLimit(1)
                        }
                        Text(node.sizeString)
                            .font(.system(size: fontSize - 4).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 3)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                hoveredNode = hovering ? node : (hoveredNode?.id == node.id ? nil : hoveredNode)
            }
            .onTapGesture {
                if node.isFolder {
                    focusChain.append(node)
                    hoveredNode = nil
                } else {
                    model.revealInFinder(node.url)
                }
            }
            .help(node.isFolder ? "点击下钻：\(node.name)（\(node.sizeString)）" : "在 Finder 中显示：\(node.name)")
            .accessibilityLabel(node.isFolder
                                ? "文件夹 \(node.name)，大小 \(node.sizeString)，含 %lld 个文件".localized(Int64(node.fileCount))
                                : "文件 \(node.name)，大小 \(node.sizeString)，\(node.level?.label ?? "")")
    }

    /// 在（当前层级的）有限集合里找节点——只搜当前 children 与 focusChain 沿途缓存，
    /// 不做全树递归（treemap 只展示一层）
    private func nodeByID(_ id: UUID) -> DirectoryNode? {
        currentChildren.first { $0.id == id }
    }
}
