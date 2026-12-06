import XCTest
@testable import AgentStatusKunCore

final class ResetTimeFormatterTests: XCTestCase {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    /// 2026-12-06 09:00 JST
    private var now: Date { Date(timeIntervalSince1970: 1796515200) }

    func testWithin24HoursShowsTimeOnly() {
        let reset = now.addingTimeInterval(7.5 * 3600) // 16:30
        XCTAssertEqual(ResetTimeFormatter.format(reset, now: now, timeZone: tokyo), "16:30")
    }

    func testBeyond24HoursShowsDateAndTime() {
        let reset = now.addingTimeInterval(3 * 86400 + 3600) // 12/9 10:00
        XCTAssertEqual(ResetTimeFormatter.format(reset, now: now, timeZone: tokyo), "12/9 10:00")
    }

    func testPercentText() {
        XCTAssertEqual(ResetTimeFormatter.percent(0.284), "28%")
        XCTAssertEqual(ResetTimeFormatter.percent(1), "100%")
        XCTAssertEqual(ResetTimeFormatter.percent(0), "0%")
    }
}

final class BarGeometryTests: XCTestCase {
    func testFilledWidth() {
        let bar = CGRect(x: 10, y: 0, width: 100, height: 6)
        XCTAssertEqual(BarGeometry.filled(bar, fraction: 0.5).width, 50, accuracy: 0.0001)
        XCTAssertEqual(BarGeometry.filled(bar, fraction: 2).width, 100, accuracy: 0.0001)
        XCTAssertEqual(BarGeometry.filled(bar, fraction: -1).width, 0, accuracy: 0.0001)
        XCTAssertEqual(BarGeometry.filled(bar, fraction: 0.5).minX, 10)
    }
}
