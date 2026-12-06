import Foundation

/// collector（mtkg-org/miscpi-llmlimit-container）の `GET /api/device/llm` のレスポンス。
/// M5MyDashboard と同じ API。表示用に整形済みなので、アプリは描画だけを担う。
public struct LimitResponse: Decodable, Equatable {
    /// collector 側の現在時刻（UNIX 秒）。
    public var now: TimeInterval?
    /// `remaining` / `used`（Web UI の設定）。本アプリは常に残量を表示するため参考値。
    public var display: String?
    public var services: [ServiceStatus]

    public init(now: TimeInterval? = nil, display: String? = nil, services: [ServiceStatus]) {
        self.now = now
        self.display = display
        self.services = services
    }

    public static func decode(_ data: Data) throws -> LimitResponse {
        try JSONDecoder().decode(LimitResponse.self, from: data)
    }

    private enum CodingKeys: String, CodingKey { case now, display, services }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        now = try c.decodeIfPresent(TimeInterval.self, forKey: .now)
        display = try c.decodeIfPresent(String.self, forKey: .display)
        services = try c.decodeIfPresent([ServiceStatus].self, forKey: .services) ?? []
    }
}

/// 1 サービス（Claude / Codex / Antigravity / Muse）の状態。
public struct ServiceStatus: Decodable, Equatable {
    public var name: String
    public var model: String?
    /// `ok` / `auth` / `error` / `pending`
    public var status: String
    public var updated: TimeInterval?
    public var windows: [LimitWindow]
    /// モデルグループごとの枠（Codex / Antigravity）。無ければ空。
    public var groups: [LimitGroup]

    public init(name: String, model: String? = nil, status: String = "ok", updated: TimeInterval? = nil,
                windows: [LimitWindow] = [], groups: [LimitGroup] = []) {
        self.name = name
        self.model = model
        self.status = status
        self.updated = updated
        self.windows = windows
        self.groups = groups
    }

    private enum CodingKeys: String, CodingKey { case name, model, status, updated, windows, groups }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "?"
        model = try c.decodeIfPresent(String.self, forKey: .model)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "error"
        updated = try c.decodeIfPresent(TimeInterval.self, forKey: .updated)
        windows = try c.decodeIfPresent([LimitWindow].self, forKey: .windows) ?? []
        groups = try c.decodeIfPresent([LimitGroup].self, forKey: .groups) ?? []
    }
}

public struct LimitGroup: Decodable, Equatable {
    public var name: String
    public var windows: [LimitWindow]

    public init(name: String, windows: [LimitWindow]) {
        self.name = name
        self.windows = windows
    }

    private enum CodingKeys: String, CodingKey { case name, windows }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "?"
        windows = try c.decodeIfPresent([LimitWindow].self, forKey: .windows) ?? []
    }
}

/// 1 つの利用枠（5h / weekly / モデル別など）。
public struct LimitWindow: Decodable, Equatable {
    public var label: String
    /// 使用率（0〜100）。
    public var used: Double?
    /// リセット時刻（UNIX 秒）。
    public var reset: TimeInterval?
    /// collector が時刻の代わりに出す文言（`12/9` / `never` など）。
    public var resetText: String?

    public init(label: String, used: Double?, reset: TimeInterval? = nil, resetText: String? = nil) {
        self.label = label
        self.used = used
        self.reset = reset
        self.resetText = resetText
    }

    private enum CodingKeys: String, CodingKey {
        case label, used, reset
        case resetText = "reset_text"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? "?"
        used = try c.decodeIfPresent(Double.self, forKey: .used)
        reset = try c.decodeIfPresent(TimeInterval.self, forKey: .reset)
        resetText = try c.decodeIfPresent(String.self, forKey: .resetText)
    }
}

/// アイコンの丸の色を決めるサービス種別。
public enum ServiceKind: String, CaseIterable, Codable, Sendable {
    case claude, codex, antigravity, muse

    public init?(serviceName: String) {
        let n = serviceName.lowercased()
        guard let kind = ServiceKind.allCases.first(where: { n.contains($0.rawValue) }) else { return nil }
        self = kind
    }

    /// 表示名（固有名詞のためローカライズしない）。
    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .muse: return "Muse"
        }
    }
}

public enum WindowKind: Equatable, Sendable {
    case fiveHour, weekly, other

    public init(label: String) {
        switch label.lowercased() {
        case "5h": self = .fiveHour
        case "weekly", "1w", "week", "7d": self = .weekly
        default: self = .other
        }
    }
}

public enum ServiceHealth: Equatable, Sendable {
    case ok, authRequired, pending, error

    public init(status: String) {
        switch status.lowercased() {
        case "ok": self = .ok
        case "auth": self = .authRequired
        case "pending": self = .pending
        default: self = .error
        }
    }
}
