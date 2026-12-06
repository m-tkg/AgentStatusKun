import AppKit
import AgentStatusKunCore

/// メニューバーアイコンの描画。
///
/// サービス（モデルグループが複数あるサービスはグループ）ごとに円グラフ 1 個を作り、
/// 2 段のグリッドに並べた 1 枚の画像にする（例: 上段 Claude / Codex / Muse、下段 Antigravity の 2 グループ）。
/// 円グラフは二重リングで、外側 = 5h 残量（黒。ダークでは白）、
/// 内側 = 週残量（サービスの色: Claude = オレンジ / Codex = 水色 / Antigravity = 赤 / Muse = 青）を 12 時から時計回りに塗る。
/// 5h 枠の無いサービス（Muse）は 1 段ずらして外側 = 週、内側 = その他の枠（extra）。ok 以外の状態のゲージは薄く描く。
/// 色付きなので template 画像にはしない。下地（トラック）の色はメニューバーの明暗に追従させるため、
/// `drawingHandler` 方式で描画のたびに現在の外観から解決する。
enum LimitIconRenderer {
    /// 5h は黒。ダークのメニューバーでは黒が背景に溶けるため、文字色（ライト = 黒 / ダーク = 白）で描く。
    static var fiveHourColor: NSColor { .labelColor }
    /// 週はサービスの色。
    static func weeklyColor(for kind: ServiceKind?) -> NSColor { color(for: kind) }

    static func color(for kind: ServiceKind?) -> NSColor {
        switch kind {
        case .claude: return NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1) // Claude のオレンジ
        case .codex: return NSColor(srgbRed: 0.35, green: 0.78, blue: 0.98, alpha: 1)  // 水色
        case .antigravity: return .systemRed
        case .muse: return .systemBlue
        case nil: return .systemGray
        }
    }

    /// - Parameters:
    ///   - gauges: 並べる円グラフ（左上から右へ、2 段）。空なら取得前のプレースホルダ 1 個。
    ///   - dimmed: 取得に失敗し続けていて値が古いとき true（全体を薄くする）。
    ///   - sleep: スリープ抑止の状態。off 以外ならグリッド右下のマスにマークを描く。
    static func image(gauges: [IconGauge], dimmed: Bool, height: CGFloat, sleep: SleepPreventionState = .off) -> NSImage {
        let showsMark = sleep != .off
        // マークを出すときは 1 マス余分に取り、右下を必ず空ける。
        let grid = GaugeGrid(count: max(gauges.count, 1) + (showsMark ? 1 : 0), height: height)
        let gaugeCount = max(gauges.count, 1)
        let image = NSImage(size: grid.size, flipped: false) { _ in
            let alpha: CGFloat = dimmed ? 0.45 : 1
            let track = NSColor.labelColor.withAlphaComponent(0.22 * alpha)
            for (i, cell) in grid.cells.prefix(gaugeCount).enumerated() {
                drawGauge(i < gauges.count ? gauges[i] : nil, in: flip(cell, height: grid.size.height), track: track, alpha: alpha)
            }
            if showsMark {
                drawSleepMark(sleep, in: flip(grid.bottomRightCell, height: grid.size.height))
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "AgentStatusKun"
        return image
    }

    /// GaugeGrid は y 下向きなので、y 上向きの描画座標へ反転する。
    private static func flip(_ cell: CGRect, height: CGFloat) -> NSRect {
        NSRect(x: cell.minX, y: height - cell.maxY, width: cell.width, height: cell.height)
    }

    /// スリープ抑止のマーク（コーヒーカップ）。設定 ON で待機中（エージェント未起動）は黒（ダークでは白）、
    /// エージェントが見つかってスリープを抑止しているときは赤。
    private static func drawSleepMark(_ state: SleepPreventionState, in rect: NSRect) {
        let name = "cup.and.saucer.fill"
        let config = NSImage.SymbolConfiguration(pointSize: rect.height * 0.8, weight: .semibold)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        // 縦横比を保ってマスに収める。
        let scale = min(rect.width / symbol.size.width, rect.height / symbol.size.height)
        let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
        let target = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                            width: size.width, height: size.height)
        symbol.draw(in: target)
        // テンプレートのシンボルを塗る。マスの中だけなのでゲージには掛からない。
        // 黒はダークのメニューバーで見えなくなるため、文字色（ライト = 黒 / ダーク = 白）を使う。
        (state.preventsSleep ? NSColor.systemRed : NSColor.labelColor).set()
        target.fill(using: .sourceAtop)
    }

    private static func drawGauge(_ gauge: IconGauge?, in rect: NSRect, track: NSColor, alpha: CGFloat) {
        // 取得前・要再認証・取得エラーのゲージは薄く描く。
        let alpha = (gauge?.health == .ok) ? alpha : alpha * 0.4
        let rings = GaugeRings(diameter: rect.width)
        let center = NSPoint(x: rect.midX, y: rect.midY)
        drawRing(rings.outer, center: center, fraction: gauge?.outer, color: fiveHourColor, track: track, alpha: alpha)
        // 内側（週）の下地はサービスの色を薄くしたもの。週が 0% でも色でサービスを見分けられる。
        let innerColor = weeklyColor(for: gauge?.kind)
        let innerTrack = gauge == nil ? track : innerColor.withAlphaComponent(0.3 * alpha)
        drawRing(rings.inner, center: center, fraction: gauge?.inner, color: innerColor, track: innerTrack, alpha: alpha)
    }

    private static func drawRing(_ ring: GaugeRings.Ring, center: NSPoint, fraction: Double?,
                                 color: NSColor, track: NSColor, alpha: CGFloat) {
        let trackPath = NSBezierPath()
        trackPath.appendArc(withCenter: center, radius: ring.midRadius, startAngle: 0, endAngle: 360)
        trackPath.lineWidth = ring.width
        track.setStroke()
        trackPath.stroke()
        guard let fraction, fraction > 0 else { return }
        let arc = GaugeRings.arc(fraction: fraction)
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: ring.midRadius,
                       startAngle: arc.startAngle, endAngle: arc.endAngle, clockwise: true)
        path.lineWidth = ring.width
        path.lineCapStyle = .butt
        color.withAlphaComponent(alpha).setStroke()
        path.stroke()
    }

    /// サービスの色の丸を 1 つだけ描いた画像（メニュー項目用）。
    static func dotImage(for kind: ServiceKind?, diameter: CGFloat = 9) -> NSImage {
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            color(for: kind).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

}
