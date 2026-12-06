import Foundation

/// スリープ抑止の対象になる LLM agent（CLI）。
public enum AgentKind: String, CaseIterable, Comparable, Sendable {
    case claudeCode, codex, gemini, antigravity, openCode, cursor
    /// デスクトップアプリ（GUI）。
    case codexApp, antigravityIDE

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .gemini: return "Gemini CLI"
        case .antigravity: return "Antigravity"
        case .openCode: return "OpenCode"
        case .cursor: return "Cursor Agent"
        case .codexApp: return "Codex App"
        case .antigravityIDE: return "Antigravity IDE"
        }
    }

    public static func < (lhs: AgentKind, rhs: AgentKind) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// プロセスが LLM agent かを判定する。規則は mytty の `TerminalAgentProcessDetector.provider` に揃えている
/// （実行ファイルのパスと引数の先頭 2 つの basename / パスの一部で判定）。
/// mytty は自分のターミナル内のプロセスだけを見るが、こちらは Mac 全体を見るため、
/// `.app` バンドル内のプロセスは、エージェントのアプリ（Codex アプリ / Antigravity IDE）の本体だけを数え、
/// それ以外（デスクトップ版 Claude、アプリの Helper・同梱ツールなど）は除外する。
public enum AgentProcessMatcher {
    /// 常駐するだけでエージェントのセッションではない補助プロセスのサブコマンド・オプション
    /// （Chrome 拡張のネイティブホスト、Codex デスクトップ/IDE 用の app-server デーモン、MCP サーバー）。
    static let backgroundHelperArguments: Set<String> = ["--chrome-native-host", "app-server", "mcp-server", "mcp"]

    /// エージェントとして数えるデスクトップアプリ（`.app` の名前 → 種類）。
    static let agentApps: [String: AgentKind] = ["codex": .codexApp, "antigravity": .antigravityIDE]

    public static func agent(executablePath: String, arguments: [String]) -> AgentKind? {
        if executablePath.contains(".app/Contents/") {
            return agentApp(executablePath: executablePath)
        }
        // サブコマンドは argv[1]（node 経由なら argv[2]）。どちらかが補助プロセスのものなら除外する。
        if arguments.dropFirst().prefix(2).contains(where: { backgroundHelperArguments.contains($0.lowercased()) }) {
            return nil
        }
        let tokens = ([executablePath] + arguments.prefix(2)).map { $0.lowercased() }
        let basenames = Set(tokens.map { URL(fileURLWithPath: $0).lastPathComponent })
        let invocation = tokens.joined(separator: "\u{0}")

        if basenames.contains("cursor-agent") || invocation.contains("/cursor-agent/") {
            return .cursor
        }
        if basenames.contains("agy") || basenames.contains("antigravity") || invocation.contains("/antigravity/") {
            return .antigravity
        }
        if basenames.contains("claude") || basenames.contains("claude-code") || invocation.contains("/claude-code/") {
            return .claudeCode
        }
        if basenames.contains("opencode") || invocation.contains("/opencode/") {
            return .openCode
        }
        if basenames.contains("codex") || basenames.contains(where: { $0.hasPrefix("codex-") })
            || invocation.contains("/@openai/codex/") {
            return .codex
        }
        if basenames.contains("gemini") || basenames.contains("gemini-cli") || invocation.contains("/gemini-cli/") {
            return .gemini
        }
        return nil
    }

    /// `<名前>.app/Contents/MacOS/<実行ファイル>` のうち、名前がエージェントのアプリのもの（＝アプリ本体）。
    /// Helper（`Contents/Frameworks/… Helper.app/Contents/MacOS/`）は直近の `.app` が Helper なので一致しない。
    private static func agentApp(executablePath: String) -> AgentKind? {
        let components = executablePath.lowercased().split(separator: "/").map(String.init)
        guard components.count >= 4 else { return nil }
        let n = components.count
        guard components[n - 2] == "macos", components[n - 3] == "contents", components[n - 4].hasSuffix(".app") else {
            return nil
        }
        let appName = String(components[n - 4].dropLast(".app".count))
        return agentApps[appName]
    }
}

/// スリープ抑止の状態。メニューバーアイコンのマークとメニューの表示に使う。
public enum SleepPreventionState: Equatable, Sendable {
    /// 設定 OFF（マークなし）。
    case off
    /// 設定 ON だがエージェントが起動していない（スリープは許可）。
    case armed
    /// 設定 ON かつエージェント起動中（スリープを抑止中）。
    case active([AgentKind])

    public init(enabled: Bool, runningAgents: Set<AgentKind>) {
        if !enabled {
            self = .off
        } else if runningAgents.isEmpty {
            self = .armed
        } else {
            self = .active(runningAgents.sorted())
        }
    }

    public var preventsSleep: Bool {
        if case .active = self { return true }
        return false
    }
}
