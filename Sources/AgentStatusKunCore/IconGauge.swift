import CoreGraphics

/// メニューバーアイコンの円グラフ 1 個（＝1 サービス、またはモデルグループ 1 つ）。
public struct IconGauge: Equatable, Sendable {
    public var name: String
    /// 外側（5h）のリングの色を決める。
    public var kind: ServiceKind?
    public var health: ServiceHealth
    /// 外側のリング（黒）の残量（0〜1）。通常は 5h、5h 枠の無いサービス（Muse）は週。
    public var outer: Double?
    /// 内側のリング（サービス色）の残量（0〜1）。通常は週、5h 枠の無いサービスはその他の枠（Muse の extra）。
    public var inner: Double?

    /// サマリからアイコンに並べるゲージを作る。
    /// モデル別に枠が分かれているサービス（Antigravity 等）はモデルごとに 1 個ずつ、
    /// そうでないサービスの後ろ（＝下段）に並べる。モデル別の表し方は collector の版により 2 通りあり、どちらも扱う:
    /// - 1 サービスに `groups` が 2 つ以上ある
    /// - 同じサービスが `model` 違いで複数返る
    /// 例: Claude, Codex, Antigravity(Gemini), Antigravity(Claude and GPT), Muse
    ///   → Claude, Codex, Muse, Gemini, Claude and GPT（3×2 の上段に 3 つ、下段に Antigravity の 2 つ）
    public static func make(from summaries: [ServiceSummary]) -> [IconGauge] {
        var counts: [String: Int] = [:]
        for s in summaries { counts[identity(s), default: 0] += 1 }

        var plain: [IconGauge] = []
        var perModel: [IconGauge] = []
        for s in summaries {
            if s.groups.count > 1 {
                for g in s.groups {
                    perModel.append(IconGauge(name: g.name, kind: s.kind, health: s.health,
                                              outer: g.fiveHour?.remaining, inner: g.weekly?.remaining))
                }
                continue
            }
            let rings = ringValues(s)
            let gauge = IconGauge(name: s.model ?? s.name, kind: s.kind, health: s.health,
                                  outer: rings.outer, inner: rings.inner)
            if (counts[identity(s)] ?? 0) > 1 {
                perModel.append(gauge)
            } else {
                plain.append(gauge)
            }
        }
        return plain + perModel
    }

    /// 外側 = 5h・内側 = 週。5h 枠が無ければ 1 段ずらして外側 = 週・内側 = その他の枠（最初の 1 つ）。
    private static func ringValues(_ s: ServiceSummary) -> (outer: Double?, inner: Double?) {
        if let fiveHour = s.fiveHour {
            return (fiveHour.remaining, s.weekly?.remaining)
        }
        return (s.weekly?.remaining, s.extras.first?.remaining)
    }

    private static func identity(_ s: ServiceSummary) -> String {
        s.kind?.rawValue ?? s.name.lowercased()
    }
}

/// ゲージを並べるグリッド。2 個以下は 1 段、それ以上は 2 段で、左上から右へ詰める。
/// 座標は左上原点・y 下向き（`NSImage(size:flipped: true)` で描く前提）。
public struct GaugeGrid: Equatable {
    /// 1 段のときに大きくなりすぎないための直径の上限。
    public static let maxDiameter: CGFloat = 16
    public static let columnGap: CGFloat = 2
    public static let rowGap: CGFloat = 1

    public let rows: Int
    public let columns: Int
    public let size: CGSize
    public let cells: [CGRect]
    /// グリッド右下のマス（スリープ抑止のマークを置く）。`count` を「ゲージ数 + 1」にすれば必ず空いている。
    public let bottomRightCell: CGRect

    public init(count: Int, height: CGFloat) {
        let n = max(count, 1)
        rows = n <= 2 ? 1 : 2
        columns = Int((Double(n) / Double(rows)).rounded(.up))
        let diameter = min((height - Self.rowGap * CGFloat(rows - 1)) / CGFloat(rows), Self.maxDiameter)
        let gridHeight = diameter * CGFloat(rows) + Self.rowGap * CGFloat(rows - 1)
        let originY = (height - gridHeight) / 2
        let columns = self.columns
        cells = (0..<n).map { i in
            let r = i / columns, c = i % columns
            return CGRect(x: CGFloat(c) * (diameter + Self.columnGap),
                          y: originY + CGFloat(r) * (diameter + Self.rowGap),
                          width: diameter, height: diameter)
        }
        size = CGSize(width: diameter * CGFloat(columns) + Self.columnGap * CGFloat(columns - 1), height: height)
        let last = cells[0]
        bottomRightCell = CGRect(x: CGFloat(columns - 1) * (diameter + Self.columnGap),
                                 y: originY + CGFloat(rows - 1) * (diameter + Self.rowGap),
                                 width: last.width, height: last.height)
    }
}

/// 1 個のゲージの二重リングの寸法。外側 = 5h、内側 = 週。中心は空ける。
public struct GaugeRings: Equatable {
    public struct Ring: Equatable {
        public var outerRadius: CGFloat
        public var innerRadius: CGFloat
        public var midRadius: CGFloat { (outerRadius + innerRadius) / 2 }
        public var width: CGFloat { outerRadius - innerRadius }
    }

    public let outer: Ring
    public let inner: Ring

    public init(diameter: CGFloat) {
        let r = diameter / 2
        // 小さいアイコンでも潰れないよう、比率で割り付ける（直径 11pt で リング約 2pt）。
        let ring = r * 0.38
        let gap = r * 0.1
        outer = Ring(outerRadius: r, innerRadius: r - ring)
        inner = Ring(outerRadius: r - ring - gap, innerRadius: r - ring * 2 - gap)
    }

    /// 残量の弧。12 時から時計回り。角度は度・数学座標（反時計回りが正、y 上向き）。
    /// y 下向きの座標系に描くときは上下反転した上で使う（描画側の責務）。
    public static func arc(fraction: Double) -> (startAngle: CGFloat, endAngle: CGFloat) {
        let f = CGFloat(min(max(fraction, 0), 1))
        return (90, 90 - 360 * f)
    }
}
