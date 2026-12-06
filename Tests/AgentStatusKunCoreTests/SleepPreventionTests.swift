import XCTest
@testable import AgentStatusKunCore

/// 「LLM agent 起動中はスリープしない」機能の判定ロジックのテスト。
/// エージェントの判定規則は mytty の TerminalAgentProcessDetector.provider に揃えている。
final class AgentProcessMatcherTests: XCTestCase {
    private func match(_ path: String, _ args: [String] = []) -> AgentKind? {
        AgentProcessMatcher.agent(executablePath: path, arguments: args)
    }

    func testClaudeCodeNativeBinaryIsDetectedByArgv0() {
        // ネイティブ版は実体のパスがバージョン番号（~/.local/share/claude/versions/2.1.3）なので argv[0] で判定する
        XCTAssertEqual(match("/Users/u/.local/share/claude/versions/2.1.3", ["claude", "--resume"]), .claudeCode)
    }

    func testClaudeCodeViaNode() {
        XCTAssertEqual(match("/opt/homebrew/bin/node", ["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"]), .claudeCode)
    }

    func testCodexVariants() {
        XCTAssertEqual(match("/opt/homebrew/bin/node", ["node", "/opt/homebrew/bin/codex"]), .codex)
        XCTAssertEqual(match("/opt/homebrew/lib/node_modules/@openai/codex/vendor/codex-aarch64-apple-darwin", ["codex-aarch64-apple-darwin"]), .codex)
    }

    func testGeminiAntigravityOpenCodeCursor() {
        XCTAssertEqual(match("/opt/homebrew/bin/node", ["node", "/opt/homebrew/bin/gemini"]), .gemini)
        XCTAssertEqual(match("/usr/local/bin/agy", ["agy"]), .antigravity)
        XCTAssertEqual(match("/Users/u/.opencode/bin/opencode", ["opencode"]), .openCode)
        XCTAssertEqual(match("/Users/u/.local/bin/cursor-agent", ["cursor-agent"]), .cursor)
    }

    func testCodexAppAndAntigravityIDEAreAgents() {
        XCTAssertEqual(match("/Applications/Codex.app/Contents/MacOS/Codex", ["/Applications/Codex.app/Contents/MacOS/Codex"]), .codexApp)
        XCTAssertEqual(match("/Applications/Antigravity.app/Contents/MacOS/Electron", []), .antigravityIDE)
        XCTAssertEqual(match("/Users/u/Applications/Antigravity.app/Contents/MacOS/Antigravity", []), .antigravityIDE)
    }

    func testHelpersInsideAgentAppsAreNotCountedSeparately() {
        // Helper プロセスや同梱ツールはアプリ本体と重複するので数えない（本体だけで判定）
        XCTAssertNil(match("/Applications/Codex.app/Contents/Frameworks/Codex Helper.app/Contents/MacOS/Codex Helper", ["--type=renderer"]))
        XCTAssertNil(match("/Applications/Codex.app/Contents/Resources/codex", ["codex", "exec"]))
        XCTAssertNil(match("/Applications/Antigravity.app/Contents/Resources/bin/language_server_macos_arm", []))
    }

    func testOtherGUIAppBundlesAreNotAgents() {
        // デスクトップ版 Claude などのチャットアプリは名前が一致しても数えない
        XCTAssertNil(match("/Applications/Claude.app/Contents/MacOS/Claude", ["/Applications/Claude.app/Contents/MacOS/Claude"]))
        XCTAssertNil(match("/Applications/Codex Notes.app/Contents/MacOS/Codex Notes", []))
    }

    func testBackgroundHelpersAreNotAgents() {
        // Chrome 拡張用のネイティブホスト・Codex の app-server デーモン・MCP サーバーは常駐するだけで
        // エージェントのセッションではない（数えると常にスリープしなくなる）
        XCTAssertNil(match("/opt/homebrew/Caskroom/claude-code/2.1.330/claude", ["claude", "--chrome-native-host"]))
        XCTAssertNil(match("/Users/u/.codex/packages/app-server-daemon/releases/0.174.0/bin/codex",
                           ["/Users/u/.codex/packages/app-server-daemon/releases/0.174.0/bin/codex", "app-server", "daemon"]))
        XCTAssertNil(match("/opt/homebrew/bin/codex", ["codex", "mcp-server"]))
        XCTAssertNil(match("/Users/u/.local/share/claude/versions/2.1.3", ["claude", "mcp", "serve"]))
        // 通常のサブコマンド・オプションは対象
        XCTAssertEqual(match("/opt/homebrew/bin/codex", ["codex", "exec"]), .codex)
        XCTAssertEqual(match("/opt/homebrew/Caskroom/claude-code/2.1.332/claude", ["claude", "--continue"]), .claudeCode)
    }

    func testBackgroundHelperCheckLooksAtArgumentAfterScriptForNode() {
        // node 経由（argv = node, script, サブコマンド）でも app-server を除外する
        XCTAssertNil(AgentProcessMatcher.agent(executablePath: "/opt/homebrew/bin/node",
                                               arguments: ["node", "/opt/homebrew/bin/codex", "app-server"]))
    }

    func testUnrelatedProcesses() {
        XCTAssertNil(match("/bin/zsh", ["-zsh"]))
        XCTAssertNil(match("/opt/homebrew/bin/node", ["node", "server.js"]))
        // 3 番目以降の引数は見ない（`grep claude` などで誤検出しない）
        XCTAssertNil(match("/usr/bin/grep", ["grep", "-r", "claude"]))
    }
}

final class SleepPreventionStateTests: XCTestCase {
    func testOffWhenDisabled() {
        XCTAssertEqual(SleepPreventionState(enabled: false, runningAgents: [.claudeCode]), .off)
    }

    func testArmedWhenEnabledWithoutAgents() {
        let state = SleepPreventionState(enabled: true, runningAgents: [])
        XCTAssertEqual(state, .armed)
        XCTAssertFalse(state.preventsSleep)
    }

    func testActiveWhenEnabledWithAgents() {
        let state = SleepPreventionState(enabled: true, runningAgents: [.codex, .claudeCode])
        XCTAssertEqual(state, .active([.claudeCode, .codex]))
        XCTAssertTrue(state.preventsSleep)
    }

    func testActiveAgentsAreSortedForStableDisplay() {
        XCTAssertEqual(SleepPreventionState(enabled: true, runningAgents: [.gemini, .claudeCode]),
                       SleepPreventionState(enabled: true, runningAgents: [.claudeCode, .gemini]))
    }
}

final class SleepSettingsTests: XCTestCase {
    func testDefaultIsOff() {
        XCTAssertFalse(Settings.default.sleep.preventWhileAgentRunning)
    }

    func testRoundTripAndMissingKey() throws {
        var s = Settings.default
        s.sleep.preventWhileAgentRunning = true
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s)), s)
        let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"limit":{}}"#.utf8))
        XCTAssertFalse(old.sleep.preventWhileAgentRunning)
    }
}

final class GaugeGridMarkCellTests: XCTestCase {
    func testMarkCellIsBottomRight() {
        // ゲージ 5 個 + マーク → 3×2 の右下
        let grid = GaugeGrid(count: 6, height: 22)
        XCTAssertEqual(grid.bottomRightCell, grid.cells[5])
        // ゲージ 6 個 + マーク = 7 → 4 列。右下（7 個目の次）のマス
        let wide = GaugeGrid(count: 7, height: 22)
        XCTAssertEqual(wide.columns, 4)
        XCTAssertEqual(wide.bottomRightCell.minX, wide.cells[3].minX)
        XCTAssertGreaterThan(wide.bottomRightCell.minY, wide.cells[3].minY)
    }
}
