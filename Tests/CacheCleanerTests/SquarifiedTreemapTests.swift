import XCTest
import CoreGraphics
@testable import CacheCleanerCore

/// Squarified treemap 布局测试：铺满 / 不重叠 / 确定性 / 长宽比 / 边界
final class SquarifiedTreemapTests: XCTestCase {

    private func entries(_ sizes: [Double]) -> [SquarifiedTreemap.Entry] {
        sizes.map { SquarifiedTreemap.Entry(id: UUID(), size: $0) }
    }

    private let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    private func area(_ r: CGRect) -> Double {
        Double(r.width * r.height)
    }

    private func intersectionArea(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b)
        return i.isNull ? 0 : Double(i.width * i.height)
    }

    // MARK: - 边界

    func testEmptyInput() {
        XCTAssertEqual(SquarifiedTreemap.layout(entries: [], in: bounds).count, 0)
        // 面积全 0
        XCTAssertEqual(SquarifiedTreemap.layout(entries: entries([0, 0]), in: bounds).count, 0)
        // bounds 为空
        XCTAssertEqual(
            SquarifiedTreemap.layout(entries: entries([1]), in: CGRect(x: 0, y: 0, width: 0, height: 100)).count,
            0)
    }

    func testZeroAndNegativeSizesFiltered() {
        let all = entries([10, 0, -3, 5])
        let tiles = SquarifiedTreemap.layout(entries: all, in: bounds)
        XCTAssertEqual(tiles.count, 2)
        let ids = Set(tiles.map(\.id))
        for entry in all where entry.size > 0 {
            XCTAssertTrue(ids.contains(entry.id))
        }
    }

    func testSingleItemFillsBounds() {
        let tile = SquarifiedTreemap.layout(entries: entries([7]), in: bounds).first
        XCTAssertNotNil(tile)
        // 允许浮点误差
        XCTAssertEqual(area(tile!.rect), Double(bounds.width * bounds.height), accuracy: 0.01)
    }

    // MARK: - 铺满与不重叠

    func testTilesCoverBoundsAndDoNotOverlap() {
        let input = entries([40, 30, 15, 9, 4, 2, 1])
        let tiles = SquarifiedTreemap.layout(entries: input, in: bounds)

        XCTAssertEqual(tiles.count, input.count)
        let total = tiles.reduce(0) { $0 + area($1.rect) }
        XCTAssertEqual(total, Double(bounds.width * bounds.height), accuracy: 0.01)

        for tile in tiles {
            XCTAssertGreaterThanOrEqual(tile.rect.minX, bounds.minX - 0.001)
            XCTAssertGreaterThanOrEqual(tile.rect.minY, bounds.minY - 0.001)
            XCTAssertLessThanOrEqual(tile.rect.maxX, bounds.maxX + 0.001)
            XCTAssertLessThanOrEqual(tile.rect.maxY, bounds.maxY + 0.001)
        }

        for i in 0..<tiles.count {
            for j in (i + 1)..<tiles.count {
                XCTAssertEqual(intersectionArea(tiles[i].rect, tiles[j].rect), 0, accuracy: 1e-6,
                               "tile \(i) 与 tile \(j) 重叠")
            }
        }
    }

    /// 大小悬殊的输入（真实目录常见形态）同样不重叠不越界
    func testSkewedSizesStillValid() {
        let input = entries([900, 80, 40, 20, 10, 3, 1, 0.5])
        let tiles = SquarifiedTreemap.layout(entries: input, in: bounds)
        XCTAssertEqual(tiles.count, input.count)
        let total = tiles.reduce(0) { $0 + area($1.rect) }
        XCTAssertEqual(total, Double(bounds.width * bounds.height), accuracy: 0.01)
        for i in 0..<tiles.count {
            for j in (i + 1)..<tiles.count {
                XCTAssertEqual(intersectionArea(tiles[i].rect, tiles[j].rect), 0, accuracy: 1e-6)
            }
        }
    }

    // MARK: - 确定性与面积守恒

    func testDeterministicAndOrderIndependent() {
        let a = entries([10, 7, 3, 2])
        let shuffled = Array(a.reversed())
        let t1 = SquarifiedTreemap.layout(entries: a, in: bounds)
        let t2 = SquarifiedTreemap.layout(entries: shuffled, in: bounds)
        XCTAssertEqual(t1.count, t2.count)
        for (x, y) in zip(t1, t2) {
            XCTAssertEqual(x.id, y.id)
            XCTAssertEqual(x.rect.minX, y.rect.minX, accuracy: 1e-9)
            XCTAssertEqual(x.rect.minY, y.rect.minY, accuracy: 1e-9)
            XCTAssertEqual(x.rect.width, y.rect.width, accuracy: 1e-9)
            XCTAssertEqual(x.rect.height, y.rect.height, accuracy: 1e-9)
        }
    }

    /// 面积比例守恒：tile 面积之比 ≈ 输入 size 之比
    func testAreaProportionalToSize() {
        let input = entries([60, 30, 10])
        let tiles = SquarifiedTreemap.layout(entries: input, in: bounds)
        XCTAssertEqual(tiles.count, 3)
        let byID = Dictionary(uniqueKeysWithValues: tiles.map { ($0.id, area($0.rect)) })
        let total = Double(bounds.width * bounds.height)
        for entry in input {
            let expected = entry.size / 100 * total
            XCTAssertEqual(try XCTUnwrap(byID[entry.id]), expected, accuracy: expected * 0.01)
        }
    }

    // MARK: - 长宽比

    func testAspectRatioReasonable() {
        let input = entries([40, 30, 20, 10, 6, 3, 2])
        let tiles = SquarifiedTreemap.layout(entries: input, in: bounds)
        for tile in tiles {
            let w = Double(tile.rect.width)
            let h = Double(tile.rect.height)
            guard w > 0, h > 0 else { continue }
            let aspect = max(w / h, h / w)
            // squarified 逐行贪心不回头：最后一行继承剩余矩形的形状，单条目无法再优化，
            // 因此只放宽到 10 挡明显退化（铺满/不重叠/面积守恒由其它用例钉死）
            XCTAssertLessThanOrEqual(aspect, 10.0, "tile 长宽比异常：\(tile.rect)")
        }
    }
}
