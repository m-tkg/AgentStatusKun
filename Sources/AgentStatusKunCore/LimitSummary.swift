import Foundation

/// 1 つの枠を残量に直したもの。
public struct WindowSummary: Equatable, Sendable {
    public var label: String
    /// 残量（0〜1）。使用率が不明なら nil。
    public var remaining: Double?
    public var reset: Date?
    public var resetText: String?

    public init(label: String, remaining: Double?, reset: Date? = nil, resetText: String? = nil) {
        self.label = label
        self.remaining = remaining
        self.reset = reset
        self.resetText = resetText
    }
}

public struct GroupSummary: Equatable, Sendable {
    public var name: String
    public var fiveHour: WindowSummary?
    public var weekly: WindowSummary?
}

/// メニューバーアイコンの 1 行（＝1 サービス）とメニュー表示に使う要約。
public struct ServiceSummary: Equatable, Sendable {
    public var name: String
    /// 同じサービスがモデル別に分かれて返るとき（Antigravity の Gemini / Claude and GPT など）のモデル名。
    public var model: String? = nil
    public var kind: ServiceKind?
    public var health: ServiceHealth
    public var updated: Date?
    public var fiveHour: WindowSummary?
    public var weekly: WindowSummary?
    /// 5h / weekly 以外の枠（Opus / extra など）。
    public var extras: [WindowSummary]
    /// モデルグループ（2 つ以上あるときだけ意味を持つ）。
    public var groups: [GroupSummary]
}

public enum LimitSummarizer {
    /// collector のレスポンスを、表示順のままサービスごとの残量に要約する。
    /// - Parameters:
    ///   - now: 現在時刻。reset を過ぎた枠は次の取得を待たずに満タン（残量 1）とみなす。
    ///   - hidden: 表示しないサービス種別。
    public static func summarize(_ response: LimitResponse, now: Date, hidden: Set<ServiceKind> = []) -> [ServiceSummary] {
        response.services.compactMap { service in
            let kind = ServiceKind(serviceName: service.name)
            if let kind, hidden.contains(kind) { return nil }
            let windows = service.windows.map { summarize($0, now: now) }
            let model = service.model.flatMap { $0.isEmpty ? nil : $0 }
            return ServiceSummary(
                name: service.name,
                model: model,
                kind: kind,
                health: ServiceHealth(status: service.status),
                updated: service.updated.map(Date.init(timeIntervalSince1970:)),
                fiveHour: first(.fiveHour, in: windows),
                weekly: first(.weekly, in: windows),
                extras: windows.filter { WindowKind(label: $0.label) == .other },
                groups: service.groups.map { group in
                    let gw = group.windows.map { summarize($0, now: now) }
                    return GroupSummary(name: group.name, fiveHour: first(.fiveHour, in: gw), weekly: first(.weekly, in: gw))
                }
            )
        }
    }

    static func summarize(_ window: LimitWindow, now: Date) -> WindowSummary {
        let reset = window.reset.map(Date.init(timeIntervalSince1970:))
        var remaining = window.used.map { min(max((100 - $0) / 100, 0), 1) }
        if remaining != nil, let reset, reset <= now {
            remaining = 1
        }
        return WindowSummary(label: window.label, remaining: remaining, reset: reset, resetText: window.resetText)
    }

    private static func first(_ kind: WindowKind, in windows: [WindowSummary]) -> WindowSummary? {
        windows.first { WindowKind(label: $0.label) == kind }
    }
}
