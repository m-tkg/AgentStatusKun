import XCTest
@testable import AgentStatusKunCore

/// `AgentStatusKunCore.Settings` の Codable 互換性テスト。
/// 設定の永続化そのもの（ファイル入出力）は kunkit の `KunSettingsStore` が担うため、
/// ここではアプリ固有の設定モデルが「欠損キーを既定値で補完する」前方/後方互換を検証する。
/// 固有の設定項目を足したら、その既定値・ラウンドトリップもここに追加すること。
final class SettingsTests: XCTestCase {
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    func testEncodeDecodeRoundTrip() throws {
        let settings = Settings.default
        let data = try encoder.encode(settings)
        let decoded = try JSONDecoder().decode(Settings.self, from: data)
        XCTAssertEqual(decoded, settings)
    }

    func testDecodesEmptyObjectAsDefault() throws {
        // 空 JSON（全キー欠損）でも既定値で埋まる。
        let data = Data("{}".utf8)
        let decoded = try JSONDecoder().decode(Settings.self, from: data)
        XCTAssertEqual(decoded, .default)
    }
}

final class LimitSettingsTests: XCTestCase {
    func testDefaults() {
        let s = Settings.default.limit
        XCTAssertEqual(s.apiURL, "https://llmlimit.mtkg/api/device/llm")
        XCTAssertEqual(s.refreshInterval, 60)
        XCTAssertTrue(s.hiddenServices.isEmpty)
    }

    func testDecodesPartialLimitWithDefaults() throws {
        let data = Data(#"{"limit":{"refreshInterval":300}}"#.utf8)
        let decoded = try JSONDecoder().decode(Settings.self, from: data)
        XCTAssertEqual(decoded.limit.refreshInterval, 300)
        XCTAssertEqual(decoded.limit.apiURL, LimitSettings.defaultAPIURL)
    }

    func testRoundTripWithHiddenServices() throws {
        var s = Settings.default
        s.limit.hiddenServices = [.muse, .codex]
        s.limit.apiURL = "https://example.invalid/api"
        let decoded = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(decoded, s)
    }

    func testRefreshIntervalIsClampedToMinimum() {
        var s = LimitSettings()
        s.refreshInterval = 1
        XCTAssertEqual(s.effectiveRefreshInterval, LimitSettings.minimumRefreshInterval)
    }
}
