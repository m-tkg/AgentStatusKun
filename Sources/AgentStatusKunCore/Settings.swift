import Foundation

/// アプリ全体の設定。機能ごとにサブ構造体を持ち、機能追加時はここにプロパティを足して拡張する。
///
/// 前方/後方互換のため Codable は欠損キーを既定値で補完する（古い/新しい設定ファイルでも壊れない）。
public struct Settings: Codable, Equatable {
    /// 「一般」まわりの設定。
    /// 自動起動（ログイン項目）はシステム側が source of truth のため、ここには保存しない。
    public var general: GeneralSettings
    /// 「リミット」タブ（取得元・更新間隔・表示するサービス）。
    public var limit: LimitSettings
    /// スリープ抑止（メニューから切り替える）。
    public var sleep: SleepSettings

    public init(general: GeneralSettings = GeneralSettings(), limit: LimitSettings = LimitSettings(),
                sleep: SleepSettings = SleepSettings()) {
        self.general = general
        self.limit = limit
        self.sleep = sleep
    }

    /// 既定設定。
    public static let `default` = Settings()

    private enum CodingKeys: String, CodingKey {
        case general
        case limit
        case sleep
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.general = try container.decodeIfPresent(GeneralSettings.self, forKey: .general)
            ?? GeneralSettings()
        self.limit = try container.decodeIfPresent(LimitSettings.self, forKey: .limit)
            ?? LimitSettings()
        self.sleep = try container.decodeIfPresent(SleepSettings.self, forKey: .sleep)
            ?? SleepSettings()
    }
}

/// 「一般」タブに対応する設定。
/// 現状は永続化する項目が無い（機能を追加したらここにプロパティを足し、
/// `decodeIfPresent ?? 既定値` のパターンで欠損キーを補完する）。
public struct GeneralSettings: Codable, Equatable {
    public init() {}
}

/// 「リミット」タブに対応する設定。
public struct LimitSettings: Codable, Equatable {
    public static let defaultAPIURL = "https://llmlimit.mtkg/api/device/llm"
    public static let defaultRefreshInterval = 60
    public static let minimumRefreshInterval = 15
    /// 設定画面で選べる更新間隔（秒）。
    public static let refreshIntervalChoices = [30, 60, 300, 900]

    /// collector の `GET /api/device/llm` の URL。
    public var apiURL: String
    /// 取得間隔（秒）。
    public var refreshInterval: Int
    /// アイコン・メニューに出さないサービス。
    public var hiddenServices: Set<ServiceKind>

    public init(apiURL: String = LimitSettings.defaultAPIURL,
                refreshInterval: Int = LimitSettings.defaultRefreshInterval,
                hiddenServices: Set<ServiceKind> = []) {
        self.apiURL = apiURL
        self.refreshInterval = refreshInterval
        self.hiddenServices = hiddenServices
    }

    public var effectiveRefreshInterval: Int { max(refreshInterval, Self.minimumRefreshInterval) }

    private enum CodingKeys: String, CodingKey { case apiURL, refreshInterval, hiddenServices }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiURL = try c.decodeIfPresent(String.self, forKey: .apiURL) ?? Self.defaultAPIURL
        refreshInterval = try c.decodeIfPresent(Int.self, forKey: .refreshInterval) ?? Self.defaultRefreshInterval
        // 未知の種別（将来のサービス）を含んでいても壊れないよう、文字列で読んでから変換する。
        let raw = try c.decodeIfPresent([String].self, forKey: .hiddenServices) ?? []
        hiddenServices = Set(raw.compactMap(ServiceKind.init(rawValue:)))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(apiURL, forKey: .apiURL)
        try c.encode(refreshInterval, forKey: .refreshInterval)
        try c.encode(hiddenServices.map(\.rawValue).sorted(), forKey: .hiddenServices)
    }
}

/// スリープ抑止の設定。
public struct SleepSettings: Codable, Equatable {
    /// LLM agent（CLI）が起動している間はシステムをスリープさせない。
    public var preventWhileAgentRunning: Bool

    public init(preventWhileAgentRunning: Bool = false) {
        self.preventWhileAgentRunning = preventWhileAgentRunning
    }

    private enum CodingKeys: String, CodingKey { case preventWhileAgentRunning }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preventWhileAgentRunning = try c.decodeIfPresent(Bool.self, forKey: .preventWhileAgentRunning) ?? false
    }
}
