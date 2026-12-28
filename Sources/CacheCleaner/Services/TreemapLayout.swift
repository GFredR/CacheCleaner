import Foundation
import CoreGraphics

/// Squarified treemap 布局（Bruls, Huizing & van Wijk 的矩形树图算法），
/// 纯函数、无 IO、结果确定性——视图层只负责把 tile 画出来。
///
/// 设计红线（SquarifiedTreemapTests 钉死）：
/// 1. 铺满：非空输入的全部 tile 面积之和 = bounds 面积（浮点误差内），且全部落在 bounds 内
/// 2. 不重叠：任意两个 tile 的交集面积为 0
/// 3. 确定性：同一输入（含乱序输入——内部先按 size 降序排）两次调用结果完全一致
/// 4. size ≤ 0 的条目不产出 tile（避免除零/空 tile）
/// 5. 行方向沿剩余矩形的短边推进，行内逐条目尝试合并，最差长宽比不再变优即截行——
///    常规输入下 tile 长宽比接近 1（平铺观感）
enum SquarifiedTreemap {

    struct Entry {
        let id: UUID
        let size: Double
    }

    struct Tile: Identifiable {
        let id: UUID
        let rect: CGRect
    }

    /// 输入条目（任意顺序），输出铺满 bounds 的 tile 集合
    static func layout(entries: [Entry], in bounds: CGRect) -> [Tile] {
        guard bounds.width > 0, bounds.height > 0 else { return [] }
        let positive = entries.filter { $0.size > 0 }
        let totalSize = positive.reduce(0) { $0 + $1.size }
        guard totalSize > 0, !positive.isEmpty else { return [] }

        // 面积归一化到 bounds 面积，再按 size 降序（算法要求）
        let scale = Double(bounds.width * bounds.height) / totalSize
        let items = positive
            .map { Item(id: $0.id, area: $0.size * scale) }
            .sorted { $0.area > $1.area }

        var tiles: [Tile] = []
        squarify(items, in: bounds, out: &tiles)
        return tiles
    }

    private struct Item {
        let id: UUID
        let area: Double
    }

    /// 行的最差长宽比（Bruls 论文公式）
    private static func worstAspect(row: [Item], length: Double) -> Double {
        let s = row.reduce(0) { $0 + $1.area }
        guard s > 0, length > 0 else { return .infinity }
        let maxArea = row.map(\.area).max() ?? 0
        let minArea = row.map(\.area).min() ?? 0
        guard minArea > 0 else { return .infinity }
        return max(length * length * maxArea / (s * s), s * s / (length * length * minArea))
    }

    /// 主循环：每次从剩余条目取一行（沿短边推进），剩余矩形递归给下一行
    private static func squarify(_ queue: [Item], in bounds: CGRect, out tiles: inout [Tile]) {
        var rect = bounds
        var items = queue
        while !items.isEmpty, rect.width > 0, rect.height > 0 {
            let shorter = Double(min(rect.width, rect.height))

            // 贪心选行：逐个尝试并入，最差长宽比不再变优即截行
            var row: [Item] = [items.removeFirst()]
            var bestWorst = worstAspect(row: row, length: shorter)
            while !items.isEmpty {
                let candidate = row + [items[0]]
                let w = worstAspect(row: candidate, length: shorter)
                if w <= bestWorst {
                    row = candidate
                    items.removeFirst()
                    bestWorst = w
                } else {
                    break
                }
            }

            let rowArea = row.reduce(0) { $0 + $1.area }
            if rowArea <= 0 { continue }

            if rect.width >= rect.height {
                // 宽 ≥ 高：短边是高 → 行铺成「纵向条带」（贴左），条带宽 = 行面积 / 高，
                // 行内条目沿高度按面积切分（Bruls 论文方向：行垂直于长边）
                let stripWidth = min(rowArea / Double(rect.height), Double(rect.width))
                guard stripWidth > 0 else { break }
                let x = Double(rect.minX)
                var y = Double(rect.minY)
                for item in row {
                    let h = min(item.area / stripWidth, Double(rect.maxY) - y)
                    tiles.append(Tile(id: item.id, rect: CGRect(x: x, y: y, width: stripWidth, height: h)))
                    y += h
                }
                rect = CGRect(x: rect.minX + stripWidth, y: rect.minY,
                              width: rect.width - stripWidth, height: rect.height)
            } else {
                // 高 > 宽：短边是宽 → 行铺成「横向条带」（贴上），条带高 = 行面积 / 宽，
                // 行内条目沿宽度按面积切分
                let stripHeight = min(rowArea / Double(rect.width), Double(rect.height))
                guard stripHeight > 0 else { break }
                var x = Double(rect.minX)
                let y = Double(rect.minY)
                for item in row {
                    let w = min(item.area / stripHeight, Double(rect.maxX) - x)
                    tiles.append(Tile(id: item.id, rect: CGRect(x: x, y: y, width: w, height: stripHeight)))
                    x += w
                }
                rect = CGRect(x: rect.minX, y: rect.minY + stripHeight,
                              width: rect.width, height: rect.height - stripHeight)
            }
        }
    }
}
