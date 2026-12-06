import Foundation

/// メニューの棒グラフ表示（サービスごとの詳細）の行。
public enum LimitDetailLine: Equatable, Sendable {
    /// モデルグループの見出し（Antigravity の Gemini など）。
    case group(name: String)
    /// 棒グラフ 1 本。`label` は表示用（5h / 1w / extra など）。
    case bar(label: String, kind: WindowKind, window: WindowSummary)

    public var barKind: WindowKind? {
        if case .bar(_, let kind, _) = self { return kind }
        return nil
    }
}

public enum LimitDetail {
    /// サービスの見出しの下に並べる行。
    /// モデルグループが 2 つ以上あれば（Antigravity 等）グループ毎の 5h / 1w だけを並べる
    /// （サービス全体の 5h / 1w はいずれかのグループの値と同じで重複するため出さない）。
    /// それ以外は 5h → 1w。最後にその他の枠（Muse の extra 等）。
    public static func lines(for summary: ServiceSummary) -> [LimitDetailLine] {
        var lines: [LimitDetailLine] = []
        if summary.groups.count > 1 {
            for group in summary.groups {
                lines.append(.group(name: group.name))
                lines += bars(fiveHour: group.fiveHour, weekly: group.weekly)
            }
        } else {
            lines = bars(fiveHour: summary.fiveHour, weekly: summary.weekly)
        }
        for extra in summary.extras {
            lines.append(.bar(label: extra.label, kind: .other, window: extra))
        }
        return lines
    }

    private static func bars(fiveHour: WindowSummary?, weekly: WindowSummary?) -> [LimitDetailLine] {
        var lines: [LimitDetailLine] = []
        if let w = fiveHour { lines.append(.bar(label: "5h", kind: .fiveHour, window: w)) }
        if let w = weekly { lines.append(.bar(label: "1w", kind: .weekly, window: w)) }
        return lines
    }
}
