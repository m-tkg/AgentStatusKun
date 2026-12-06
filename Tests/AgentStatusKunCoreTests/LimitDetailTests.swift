import XCTest
@testable import AgentStatusKunCore

/// メニューに出す棒グラフ行（サービスごとの詳細）の組み立てのテスト。
final class LimitDetailTests: XCTestCase {
    private func summary(
        health: ServiceHealth = .ok,
        fiveHour: Double? = 0.3, weekly: Double? = 0.6,
        extras: [WindowSummary] = [], groups: [GroupSummary] = []
    ) -> ServiceSummary {
        ServiceSummary(
            name: "Claude", kind: .claude, health: health, updated: nil,
            fiveHour: fiveHour.map { WindowSummary(label: "5h", remaining: $0) },
            weekly: weekly.map { WindowSummary(label: "weekly", remaining: $0) },
            extras: extras, groups: groups)
    }

    func testBasicServiceHasFiveHourThenWeeklyBars() {
        let lines = LimitDetail.lines(for: summary())
        XCTAssertEqual(lines, [
            .bar(label: "5h", kind: .fiveHour, window: WindowSummary(label: "5h", remaining: 0.3)),
            .bar(label: "1w", kind: .weekly, window: WindowSummary(label: "weekly", remaining: 0.6)),
        ])
    }

    func testMissingWindowIsOmitted() {
        let lines = LimitDetail.lines(for: summary(fiveHour: nil))
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?.barKind, .weekly)
    }

    func testExtrasFollowAsOtherBars() {
        let extra = WindowSummary(label: "extra", remaining: 1, resetText: "never")
        let lines = LimitDetail.lines(for: summary(extras: [extra]))
        XCTAssertEqual(lines.last, .bar(label: "extra", kind: .other, window: extra))
    }

    func testMultipleGroupsAddGroupHeadersAndBars() {
        let g1 = GroupSummary(name: "Gemini", fiveHour: WindowSummary(label: "5h", remaining: 0.9), weekly: nil)
        let g2 = GroupSummary(name: "Claude and GPT",
                              fiveHour: WindowSummary(label: "5h", remaining: 0),
                              weekly: WindowSummary(label: "weekly", remaining: 0.07))
        let lines = LimitDetail.lines(for: summary(groups: [g1, g2]))
        // グループ別の枠があるときはサービス全体の 5h / 1w（いずれかのグループと重複する）は出さない
        XCTAssertEqual(lines.count, 2 + 3)
        XCTAssertEqual(lines[0], .group(name: "Gemini"))
        XCTAssertEqual(lines[1].barKind, .fiveHour)
        XCTAssertEqual(lines[2], .group(name: "Claude and GPT"))
        XCTAssertEqual(lines[4].barKind, .weekly)
    }

    func testSingleGroupIsNotExpanded() {
        let g = GroupSummary(name: "Default", fiveHour: WindowSummary(label: "5h", remaining: 0.3), weekly: nil)
        XCTAssertEqual(LimitDetail.lines(for: summary(groups: [g])).count, 2)
    }

    func testErrorWithoutWindowsHasNoBars() {
        XCTAssertTrue(LimitDetail.lines(for: summary(health: .authRequired, fiveHour: nil, weekly: nil)).isEmpty)
    }
}
