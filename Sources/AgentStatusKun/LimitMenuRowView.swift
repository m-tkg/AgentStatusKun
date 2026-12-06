import AppKit
import AgentStatusKunCore

/// メニューに置く 1 サービス分の表示（見出し＋棒グラフ）。`NSMenuItem.view` に載せる。
///
/// ```
/// ● Claude
///     5h  ███████░░░░░░░   21%  11:59
///     1w  ████░░░░░░░░░░   28%  12/7 21:00
/// ```
/// クリックで Web UI を開く（カスタムビューの項目は action が発火しないため自前で処理する）。
final class LimitMenuRowView: NSView {
    private struct Metrics {
        static let width: CGFloat = 350
        static let verticalPadding: CGFloat = 4
        static let headerHeight: CGFloat = 20
        static let groupHeight: CGFloat = 17
        static let barLineHeight: CGFloat = 17
        static let dotX: CGFloat = 14
        static let dotDiameter: CGFloat = 9
        static let nameX: CGFloat = 30
        static let labelX: CGFloat = 30
        static let labelWidth: CGFloat = 34
        static let barX: CGFloat = 66
        static let barWidth: CGFloat = 140
        static let barHeight: CGFloat = 7
        static let percentRight: CGFloat = 250
        static let resetX: CGFloat = 258
    }

    private let summary: ServiceSummary
    private let lines: [LimitDetailLine]
    private let now: Date
    private let onClick: () -> Void

    init(summary: ServiceSummary, now: Date, onClick: @escaping () -> Void) {
        self.summary = summary
        self.lines = LimitDetail.lines(for: summary)
        self.now = now
        self.onClick = onClick
        super.init(frame: NSRect(x: 0, y: 0, width: Metrics.width, height: Self.height(for: lines)))
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private static func height(for lines: [LimitDetailLine]) -> CGFloat {
        lines.reduce(Metrics.verticalPadding * 2 + Metrics.headerHeight) { total, line in
            switch line {
            case .group: return total + Metrics.groupHeight
            case .bar: return total + Metrics.barLineHeight
            }
        }
    }

    // MARK: - 描画

    private var isHighlighted: Bool { enclosingMenuItem?.isHighlighted ?? false }

    override func draw(_ dirtyRect: NSRect) {
        let highlighted = isHighlighted
        if highlighted {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
        let primary: NSColor = highlighted ? .white : .labelColor
        let secondary: NSColor = highlighted ? NSColor.white.withAlphaComponent(0.8) : .secondaryLabelColor
        let track: NSColor = highlighted ? NSColor.white.withAlphaComponent(0.3) : NSColor.labelColor.withAlphaComponent(0.15)

        var y = Metrics.verticalPadding
        drawHeader(y: y, primary: primary, secondary: secondary)
        y += Metrics.headerHeight

        for line in lines {
            switch line {
            case .group(let name):
                draw(name, at: NSPoint(x: Metrics.labelX, y: y), height: Metrics.groupHeight,
                     font: .systemFont(ofSize: 11, weight: .medium), color: secondary)
                y += Metrics.groupHeight
            case .bar(let label, let kind, let window):
                drawBar(label: label, kind: kind, window: window, y: y,
                        primary: primary, secondary: secondary, track: track, highlighted: highlighted)
                y += Metrics.barLineHeight
            }
        }
    }

    private func drawHeader(y: CGFloat, primary: NSColor, secondary: NSColor) {
        let dot = NSRect(x: Metrics.dotX, y: y + (Metrics.headerHeight - Metrics.dotDiameter) / 2,
                         width: Metrics.dotDiameter, height: Metrics.dotDiameter)
        let color = LimitIconRenderer.color(for: summary.kind)
        if summary.health == .ok {
            color.setFill()
            NSBezierPath(ovalIn: dot).fill()
        } else {
            color.setStroke()
            let path = NSBezierPath(ovalIn: dot.insetBy(dx: 0.75, dy: 0.75))
            path.lineWidth = 1.5
            path.stroke()
        }

        let name = summary.kind?.displayName ?? summary.name
        let nameFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        var x = Metrics.nameX + draw(name, at: NSPoint(x: Metrics.nameX, y: y), height: Metrics.headerHeight,
                                     font: nameFont, color: primary)
        // モデル別に分かれて返るサービス（Antigravity の Gemini など）はモデル名を添える。
        if let model = summary.model {
            x += 6 + draw(model, at: NSPoint(x: x + 6, y: y), height: Metrics.headerHeight,
                          font: .systemFont(ofSize: 13), color: secondary,
                          maxWidth: Metrics.width - x - 80)
        }
        if let status = statusText {
            draw(status, at: NSPoint(x: x + 8, y: y), height: Metrics.headerHeight,
                 font: .systemFont(ofSize: 11), color: summary.health == .authRequired ? .systemRed : secondary)
        }
    }

    private var statusText: String? {
        switch summary.health {
        case .ok: return nil
        case .authRequired: return L.string("menu.status.auth")
        case .pending: return L.string("menu.status.pending")
        case .error: return L.string("menu.status.error")
        }
    }

    private func drawBar(label: String, kind: WindowKind, window: WindowSummary, y: CGFloat,
                         primary: NSColor, secondary: NSColor, track: NSColor, highlighted: Bool) {
        let digits = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        draw(label, at: NSPoint(x: Metrics.labelX, y: y), height: Metrics.barLineHeight,
             font: digits, color: secondary, maxWidth: Metrics.labelWidth)

        let bar = NSRect(x: Metrics.barX, y: y + (Metrics.barLineHeight - Metrics.barHeight) / 2,
                         width: Metrics.barWidth, height: Metrics.barHeight)
        let radius = bar.height / 2
        let clip = NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius)
        track.setFill()
        clip.fill()
        if let remaining = window.remaining, remaining > 0 {
            NSGraphicsContext.saveGraphicsState()
            clip.addClip()
            barColor(kind, highlighted: highlighted).setFill()
            NSBezierPath(rect: BarGeometry.filled(bar, fraction: remaining)).fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        let percent = window.remaining.map(ResetTimeFormatter.percent) ?? "--"
        let percentAttrs: [NSAttributedString.Key: Any] = [.font: digits, .foregroundColor: primary]
        let percentWidth = (percent as NSString).size(withAttributes: percentAttrs).width
        draw(percent, at: NSPoint(x: Metrics.percentRight - percentWidth, y: y), height: Metrics.barLineHeight,
             font: digits, color: primary)

        if let reset = resetText(window) {
            draw(reset, at: NSPoint(x: Metrics.resetX, y: y), height: Metrics.barLineHeight,
                 font: digits, color: secondary, maxWidth: Metrics.width - Metrics.resetX - 8)
        }
    }

    /// アイコンと同じ配色: 5h = 黒（ダークでは白）、週 = サービスの色、その他の枠 = 灰。
    private func barColor(_ kind: WindowKind, highlighted: Bool) -> NSColor {
        switch kind {
        case .fiveHour: return highlighted ? .white : LimitIconRenderer.fiveHourColor
        case .weekly: return LimitIconRenderer.weeklyColor(for: summary.kind)
        case .other: return .systemGray
        }
    }

    private func resetText(_ w: WindowSummary) -> String? {
        if let reset = w.reset {
            return reset > now ? ResetTimeFormatter.format(reset, now: now) : nil
        }
        if let text = w.resetText, !text.isEmpty { return text }
        return nil
    }

    /// 行の高さの中で縦中央に 1 行描く。描いた幅を返す。
    @discardableResult
    private func draw(_ text: String, at origin: NSPoint, height: CGFloat, font: NSFont, color: NSColor,
                      maxWidth: CGFloat? = nil) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attrs)
        let width = min(size.width, maxWidth ?? .greatestFiniteMagnitude)
        let rect = NSRect(x: origin.x, y: origin.y + (height - size.height) / 2, width: width, height: size.height)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        var a = attrs
        a[.paragraphStyle] = style
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: a)
        return width
    }

    // MARK: - クリック

    override func mouseUp(with event: NSEvent) {
        guard let menu = enclosingMenuItem?.menu else { return }
        menu.cancelTracking()
        onClick()
    }
}
