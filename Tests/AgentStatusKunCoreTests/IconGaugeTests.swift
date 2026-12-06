import XCTest
@testable import AgentStatusKunCore

/// メニューバーアイコンの円グラフ（ゲージ）の組み立てと配置のテスト。
final class IconGaugeTests: XCTestCase {
    private func service(_ name: String, groups: [GroupSummary] = [], health: ServiceHealth = .ok) -> ServiceSummary {
        ServiceSummary(
            name: name, kind: ServiceKind(serviceName: name), health: health, updated: nil,
            fiveHour: WindowSummary(label: "5h", remaining: 0.5),
            weekly: WindowSummary(label: "weekly", remaining: 0.8),
            extras: [], groups: groups)
    }

    private let agGroups = [
        GroupSummary(name: "Gemini", fiveHour: WindowSummary(label: "5h", remaining: 0.97), weekly: nil),
        GroupSummary(name: "Claude and GPT",
                     fiveHour: WindowSummary(label: "5h", remaining: 0),
                     weekly: WindowSummary(label: "weekly", remaining: 0.07)),
    ]

    // MARK: - ゲージの並び

    func testGroupedServicesComeAfterPlainServicesOneGaugePerGroup() {
        let gauges = IconGauge.make(from: [
            service("Claude"), service("Codex"), service("Antigravity", groups: agGroups), service("Muse"),
        ])
        XCTAssertEqual(gauges.map(\.name), ["Claude", "Codex", "Muse", "Gemini", "Claude and GPT"])
        XCTAssertEqual(gauges[3].kind, .antigravity)
        XCTAssertEqual(gauges[4].kind, .antigravity)
        XCTAssertEqual(gauges[4].outer, 0)
        XCTAssertEqual(gauges[4].inner, 0.07)
        XCTAssertNil(gauges[3].inner)
        XCTAssertEqual(gauges[0].outer, 0.5)
        XCTAssertEqual(gauges[0].inner, 0.8)
    }

    func testSameServiceSplitByModelGoesToBottomRow() {
        // collector が Antigravity をモデル別の 2 サービスとして返す形式
        var gemini = service("Antigravity"); gemini.model = "Gemini"
        var other = service("Antigravity"); other.model = "Claude and GPT"
        other.fiveHour = WindowSummary(label: "5h", remaining: 0)
        let gauges = IconGauge.make(from: [service("Claude"), service("Codex"), gemini, other, service("Muse")])
        XCTAssertEqual(gauges.map(\.name), ["Claude", "Codex", "Muse", "Gemini", "Claude and GPT"])
        XCTAssertEqual(gauges[4].kind, .antigravity)
        XCTAssertEqual(gauges[4].outer, 0)
    }

    func testSingleServiceWithModelStaysInTopRow() {
        var codex = service("Codex"); codex.model = "gpt-5"
        let gauges = IconGauge.make(from: [codex, service("Claude")])
        XCTAssertEqual(gauges.map(\.name), ["gpt-5", "Claude"])
    }

    func testServiceWithoutFiveHourUsesWeeklyOutsideAndExtraInside() {
        // Muse（5h 枠なし）: 外側（黒）= 1w、内側（サービス色）= extra
        let muse = ServiceSummary(
            name: "Muse", kind: .muse, health: .ok, updated: nil,
            fiveHour: nil,
            weekly: WindowSummary(label: "weekly", remaining: 0.95),
            extras: [WindowSummary(label: "extra", remaining: 0.4, resetText: "never")], groups: [])
        let gauge = IconGauge.make(from: [muse])[0]
        XCTAssertEqual(gauge.outer, 0.95)
        XCTAssertEqual(gauge.inner, 0.4)
    }

    func testServiceWithoutFiveHourOrExtraHasEmptyInner() {
        let s = ServiceSummary(
            name: "Muse", kind: .muse, health: .ok, updated: nil,
            fiveHour: nil, weekly: WindowSummary(label: "weekly", remaining: 0.5), extras: [], groups: [])
        let gauge = IconGauge.make(from: [s])[0]
        XCTAssertEqual(gauge.outer, 0.5)
        XCTAssertNil(gauge.inner)
    }

    func testSingleGroupUsesServiceLevelValues() {
        let one = [GroupSummary(name: "Default", fiveHour: WindowSummary(label: "5h", remaining: 0.1), weekly: nil)]
        let gauges = IconGauge.make(from: [service("Codex", groups: one)])
        XCTAssertEqual(gauges.map(\.name), ["Codex"])
        XCTAssertEqual(gauges[0].outer, 0.5)
    }

    func testHealthIsCarriedToGroupGauges() {
        let gauges = IconGauge.make(from: [service("Antigravity", groups: agGroups, health: .authRequired)])
        XCTAssertEqual(gauges.map(\.health), [.authRequired, .authRequired])
    }

    // MARK: - グリッド

    func testFiveGaugesMakeThreeByTwoGrid() {
        let grid = GaugeGrid(count: 5, height: 22)
        XCTAssertEqual(grid.columns, 3)
        XCTAssertEqual(grid.rows, 2)
        XCTAssertEqual(grid.cells.count, 5)
        // 上段は左から右へ、下段は左から
        XCTAssertEqual(grid.cells[0].minY, grid.cells[2].minY)
        XCTAssertLessThan(grid.cells[0].minX, grid.cells[1].minX)
        XCTAssertLessThan(grid.cells[1].minX, grid.cells[2].minX)
        XCTAssertGreaterThan(grid.cells[3].minY, grid.cells[0].maxY - 0.0001)
        XCTAssertEqual(grid.cells[3].minX, grid.cells[0].minX)
        XCTAssertEqual(grid.cells[4].minX, grid.cells[1].minX)
    }

    func testCellsAreSquareAndInsideBounds() {
        for count in 1...8 {
            let grid = GaugeGrid(count: count, height: 22)
            for cell in grid.cells {
                XCTAssertEqual(cell.width, cell.height, accuracy: 0.0001)
                XCTAssertGreaterThanOrEqual(cell.minY, 0)
                XCTAssertLessThanOrEqual(cell.maxY, 22 + 0.0001)
                XCTAssertGreaterThanOrEqual(cell.minX, 0)
                XCTAssertLessThanOrEqual(cell.maxX, grid.size.width + 0.0001)
            }
            for (a, b) in zip(grid.cells, grid.cells.dropFirst()) where a.minY == b.minY {
                XCTAssertLessThanOrEqual(a.maxX, b.minX)
            }
        }
    }

    func testUpToTwoGaugesUseOneRowAndAreCapped() {
        let grid = GaugeGrid(count: 2, height: 22)
        XCTAssertEqual(grid.rows, 1)
        XCTAssertEqual(grid.columns, 2)
        XCTAssertLessThanOrEqual(grid.cells[0].width, GaugeGrid.maxDiameter)
    }

    func testZeroGaugesStillReservesOneCell() {
        // 取得前のプレースホルダ用に 1 マス確保する
        XCTAssertEqual(GaugeGrid(count: 0, height: 22).cells.count, 1)
    }

    // MARK: - リング

    func testRingsAreNestedOutsideIn() {
        let rings = GaugeRings(diameter: 10)
        XCTAssertEqual(rings.outer.outerRadius, 5, accuracy: 0.0001)
        XCTAssertGreaterThan(rings.outer.outerRadius, rings.outer.innerRadius)
        XCTAssertGreaterThan(rings.outer.innerRadius, rings.inner.outerRadius)
        XCTAssertGreaterThan(rings.inner.outerRadius, rings.inner.innerRadius)
        XCTAssertGreaterThan(rings.inner.innerRadius, 0)
    }

    func testArcSweepFromTwelveOClockClockwise() {
        // 残量 25% → 12 時から時計回りに 90 度（数学座標では 90° から 0° へ）
        let arc = GaugeRings.arc(fraction: 0.25)
        XCTAssertEqual(arc.startAngle, 90, accuracy: 0.0001)
        XCTAssertEqual(arc.endAngle, 0, accuracy: 0.0001)
        XCTAssertEqual(GaugeRings.arc(fraction: 2).endAngle, -270, accuracy: 0.0001)
        XCTAssertEqual(GaugeRings.arc(fraction: -1).endAngle, 90, accuracy: 0.0001)
    }
}
