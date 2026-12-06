import Foundation

/// メニューに出すリセット時刻・残量の文字列化（M5MyDashboard と同じ規則）。
public enum ResetTimeFormatter {
    /// 24 時間以内は `16:30`、それ以降は `12/9 10:00`。
    public static func format(_ reset: Date, now: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.month, .day, .hour, .minute], from: reset)
        let time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        if reset.timeIntervalSince(now) < 24 * 3600 {
            return time
        }
        return "\(c.month ?? 0)/\(c.day ?? 0) \(time)"
    }

    /// 0〜1 の残量を `28%` に。
    public static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded(.down)))%"
    }
}
