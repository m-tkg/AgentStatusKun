import XCTest
@testable import AgentStatusKunCore

/// collector (`GET /api/device/llm`) のレスポンスをデコードし、アイコン用の残量に要約するロジックのテスト。
final class LimitSummaryTests: XCTestCase {
    /// 実際の collector のレスポンス（2026-12 時点）をそのまま使う。
    private let sampleJSON = """
    {"now":1796516153,"display":"remaining","interval":{"battery":300,"usb":60},"services":[
     {"name":"Claude","model":null,"status":"ok","updated":1796516081,"windows":[
       {"label":"5h","used":72,"reset":1796525999,"reset_text":null},
       {"label":"weekly","used":71,"reset":1796644800,"reset_text":null}]},
     {"name":"Codex","model":null,"status":"ok","updated":1796516081,"windows":[
       {"label":"5h","used":2,"reset":1796527172,"reset_text":null},
       {"label":"weekly","used":0,"reset":1797113972,"reset_text":null}]},
     {"name":"Antigravity","model":null,"status":"ok","updated":1796516081,"windows":[
       {"label":"5h","used":3,"reset":1796527290,"reset_text":null},
       {"label":"weekly","used":1,"reset":1797114090,"reset_text":null}],
      "groups":[
       {"name":"Gemini","windows":[{"label":"5h","used":3,"reset":1796527290,"reset_text":null}]},
       {"name":"Claude and GPT","windows":[{"label":"5h","used":100,"reset":1796530624,"reset_text":null},
                                           {"label":"weekly","used":93,"reset":1796626646,"reset_text":null}]}]},
     {"name":"Muse","model":null,"status":"ok","updated":1796514343,"windows":[
       {"label":"weekly","used":5,"reset":1796742000,"reset_text":"12/9"},
       {"label":"extra","used":0,"reset":null,"reset_text":"never"}]}
    ]}
    """

    private var now: Date { Date(timeIntervalSince1970: 1796516153) }

    private func decode() throws -> LimitResponse {
        try LimitResponse.decode(Data(sampleJSON.utf8))
    }

    // MARK: - デコード

    func testDecodesServicesWindowsAndGroups() throws {
        let response = try decode()
        XCTAssertEqual(response.services.map(\.name), ["Claude", "Codex", "Antigravity", "Muse"])
        XCTAssertEqual(response.services[0].windows.first?.label, "5h")
        XCTAssertEqual(response.services[0].windows.first?.used, 72)
        XCTAssertEqual(response.services[2].groups.map(\.name), ["Gemini", "Claude and GPT"])
        XCTAssertEqual(response.services[3].windows[1].resetText, "never")
        XCTAssertNil(response.services[3].windows[1].reset)
        XCTAssertEqual(response.now, 1796516153)
    }

    func testDecodesMissingOptionalFields() throws {
        let json = #"{"services":[{"name":"Claude"}]}"#
        let response = try LimitResponse.decode(Data(json.utf8))
        XCTAssertEqual(response.services.count, 1)
        XCTAssertEqual(response.services[0].status, "error")
        XCTAssertTrue(response.services[0].windows.isEmpty)
        XCTAssertTrue(response.services[0].groups.isEmpty)
    }

    // MARK: - サービス種別

    func testServiceKindFromName() {
        XCTAssertEqual(ServiceKind(serviceName: "Claude"), .claude)
        XCTAssertEqual(ServiceKind(serviceName: "codex"), .codex)
        XCTAssertEqual(ServiceKind(serviceName: "Antigravity"), .antigravity)
        XCTAssertEqual(ServiceKind(serviceName: "Muse"), .muse)
        XCTAssertNil(ServiceKind(serviceName: "Unknown"))
    }

    func testWindowKindFromLabel() {
        XCTAssertEqual(WindowKind(label: "5h"), .fiveHour)
        XCTAssertEqual(WindowKind(label: "weekly"), .weekly)
        XCTAssertEqual(WindowKind(label: "1w"), .weekly)
        XCTAssertEqual(WindowKind(label: "Opus"), .other)
    }

    // MARK: - 要約

    func testSummarizesRemainingFractions() throws {
        let summaries = LimitSummarizer.summarize(try decode(), now: now)
        XCTAssertEqual(summaries.count, 4)
        let claude = summaries[0]
        XCTAssertEqual(claude.kind, .claude)
        XCTAssertEqual(claude.health, .ok)
        XCTAssertEqual(try XCTUnwrap(claude.fiveHour?.remaining), 0.28, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(claude.weekly?.remaining), 0.29, accuracy: 0.0001)
        XCTAssertEqual(claude.fiveHour?.reset, Date(timeIntervalSince1970: 1796525999))
    }

    func testServiceWithoutFiveHourWindowHasNilFiveHour() throws {
        let muse = LimitSummarizer.summarize(try decode(), now: now)[3]
        XCTAssertNil(muse.fiveHour)
        XCTAssertEqual(try XCTUnwrap(muse.weekly?.remaining), 0.95, accuracy: 0.0001)
        // 5h / weekly 以外の枠は extras に残す（メニューで表示する）
        XCTAssertEqual(muse.extras.map(\.label), ["extra"])
    }

    func testGroupsAreSummarized() throws {
        let ag = LimitSummarizer.summarize(try decode(), now: now)[2]
        XCTAssertEqual(ag.groups.map(\.name), ["Gemini", "Claude and GPT"])
        XCTAssertEqual(try XCTUnwrap(ag.groups[1].fiveHour?.remaining), 0.0, accuracy: 0.0001)
        XCTAssertNil(ag.groups[0].weekly)
    }

    func testResetInThePastMeansFullyRemaining() throws {
        // 5h の reset (1796525999) を過ぎたら、次の取得を待たずに満タンとみなす
        let later = Date(timeIntervalSince1970: 1796526000)
        let claude = LimitSummarizer.summarize(try decode(), now: later)[0]
        XCTAssertEqual(claude.fiveHour?.remaining, 1.0)
        XCTAssertEqual(try XCTUnwrap(claude.weekly?.remaining), 0.29, accuracy: 0.0001)
    }

    func testRemainingIsClamped() throws {
        let json = #"{"services":[{"name":"Claude","status":"ok","windows":[{"label":"5h","used":130},{"label":"weekly","used":-5}]}]}"#
        let s = LimitSummarizer.summarize(try LimitResponse.decode(Data(json.utf8)), now: now)[0]
        XCTAssertEqual(s.fiveHour?.remaining, 0)
        XCTAssertEqual(s.weekly?.remaining, 1)
    }

    func testWindowWithoutUsedHasNilRemaining() throws {
        let json = #"{"services":[{"name":"Claude","status":"ok","windows":[{"label":"5h","used":null}]}]}"#
        let s = LimitSummarizer.summarize(try LimitResponse.decode(Data(json.utf8)), now: now)[0]
        XCTAssertNotNil(s.fiveHour)
        XCTAssertNil(s.fiveHour?.remaining)
    }

    func testModelIsCarriedAndEmptyModelIsNil() throws {
        let json = #"{"services":[{"name":"Antigravity","model":"Gemini","status":"ok","windows":[]},{"name":"Claude","model":"","status":"ok"}]}"#
        let s = LimitSummarizer.summarize(try LimitResponse.decode(Data(json.utf8)), now: now)
        XCTAssertEqual(s[0].model, "Gemini")
        XCTAssertNil(s[1].model)
        XCTAssertNil(try decode().services[0].model)
    }

    func testHealthMapping() {
        XCTAssertEqual(ServiceHealth(status: "ok"), .ok)
        XCTAssertEqual(ServiceHealth(status: "auth"), .authRequired)
        XCTAssertEqual(ServiceHealth(status: "pending"), .pending)
        XCTAssertEqual(ServiceHealth(status: "error"), .error)
        XCTAssertEqual(ServiceHealth(status: "whatever"), .error)
    }

    func testHiddenServicesAreExcluded() throws {
        let summaries = LimitSummarizer.summarize(try decode(), now: now, hidden: [.codex, .muse])
        XCTAssertEqual(summaries.map(\.name), ["Claude", "Antigravity"])
    }
}
