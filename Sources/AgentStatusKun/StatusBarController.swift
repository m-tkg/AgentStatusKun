import AppKit
import AgentStatusKunCore
import KunIntegrationBridge

/// メニューバー常駐アイコンとメニューを管理する。
/// アイコンは LLM Agent の残りリミット（サービスごとに ● ═══ を縦に積んだもの）を描く。
/// 設定項目自体は設定ダイアログに集約し、メニューは残量の詳細と入口だけを提供する。
@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    /// ステータスメニュー本体。kuntraykun 連携時はこのメニューを指定座標へ popUp する。
    private let menu = NSMenu()

    private let openSettings: () -> Void
    private let checkForUpdate: () -> Void
    private let refreshNow: () -> Void
    private let openWebUI: () -> Void
    private let toggleSleepPrevention: () -> Void
    private let openLidApprovalSettings: () -> Void
    private let quitApp: () -> Void
    private var updateItem: NSMenuItem!
    /// 残量の詳細（サービスごとの行）を差し込む位置の目印。
    private var limitItems: [NSMenuItem] = []
    private var lastUpdateItem: NSMenuItem!
    private var errorItem: NSMenuItem!
    private var sleepToggleItem: NSMenuItem!
    private var sleepStatusItem: NSMenuItem!
    /// 蓋閉じスリープ抑止の状態（未許可のときはクリックでシステム設定を開く）。
    private var lidStatusItem: NSMenuItem!
    /// 新版ありを示す赤バッジ（アイコン右下にオーバーレイ）。
    private var badgeView: NSView?
    /// バッジの横位置（アイコン幅に追従させる）。
    private var badgeLeading: NSLayoutConstraint?
    /// メニュー内容（文言・チェック状態）が変わったときの通知。kuntraykun 連携の再書き出しに使う。
    var onMenuContentChanged: (() -> Void)?

    /// 同じ内容なら描き直し・書き出しをしないための前回値。
    private var lastIconKey: String?
    private var lastMenuKey: String?

    private static var checkUpdateTitle: String { L.string("menu.check_update") }

    /// ローカル検証ビルド（バンドルID が `.local` で終わる）かどうか。
    private var isLocalBuild: Bool {
        (Bundle.main.bundleIdentifier ?? "").hasSuffix(".local")
    }

    /// アイコンの高さ。円グラフを 2 段に積むため、メニューバーの太さいっぱい近くまで使う。
    private var iconHeight: CGFloat {
        max(18, min(NSStatusBar.system.thickness, 24) - 1)
    }

    init(
        openSettings: @escaping () -> Void,
        checkForUpdate: @escaping () -> Void,
        refreshNow: @escaping () -> Void,
        openWebUI: @escaping () -> Void,
        toggleSleepPrevention: @escaping () -> Void,
        openLidApprovalSettings: @escaping () -> Void,
        quit: @escaping () -> Void
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.openSettings = openSettings
        self.checkForUpdate = checkForUpdate
        self.refreshNow = refreshNow
        self.openWebUI = openWebUI
        self.toggleSleepPrevention = toggleSleepPrevention
        self.openLidApprovalSettings = openLidApprovalSettings
        self.quitApp = quit
        super.init()

        if let button = statusItem.button {
            button.image = LimitIconRenderer.image(gauges: [], dimmed: true, height: iconHeight)
            if isLocalBuild {
                button.title = " " + L.string("menu_bar.local")
                button.imagePosition = .imageLeading
            }
            installBadge(on: button)
        }
        // kuntraykun 一覧用に、現在のメニューバーアイコンを共有場所へ書き出す（連携 v2）。
        // アイコンを差し替える箇所（update(state:)）でも export し直す。
        KuntraykunIconExport.export(statusItem.button?.image)

        menu.autoenablesItems = false
        // 先頭にバージョン情報（操作不可）。ローカルビルドは併記する。
        var versionTitle = L.format("menu.version", UpdateService.currentVersion)
        if isLocalBuild { versionTitle += " (" + L.string("menu_bar.local") + ")" }
        let versionItem = NSMenuItem(title: versionTitle, action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        menu.addItem(.separator())
        // ここ（index 2）からサービスごとの行を差し込む。
        menu.addItem(.separator())
        lastUpdateItem = NSMenuItem(title: L.string("menu.last_update.never"), action: nil, keyEquivalent: "")
        lastUpdateItem.isEnabled = false
        menu.addItem(lastUpdateItem)
        errorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        errorItem.isEnabled = false
        errorItem.isHidden = true
        menu.addItem(errorItem)
        menu.addItem(menuItem(title: L.string("menu.refresh"), action: #selector(handleRefresh), key: "r"))
        menu.addItem(menuItem(title: L.string("menu.open_web_ui"), action: #selector(handleOpenWebUI), key: ""))
        menu.addItem(.separator())
        sleepToggleItem = menuItem(title: L.string("menu.sleep.toggle"), action: #selector(handleToggleSleep), key: "")
        menu.addItem(sleepToggleItem)
        sleepStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        sleepStatusItem.isEnabled = false
        sleepStatusItem.indentationLevel = 1
        sleepStatusItem.isHidden = true
        menu.addItem(sleepStatusItem)
        lidStatusItem = menuItem(title: "", action: #selector(handleOpenLidApproval), key: "")
        lidStatusItem.indentationLevel = 1
        lidStatusItem.isHidden = true
        menu.addItem(lidStatusItem)
        menu.addItem(.separator())
        menu.addItem(menuItem(title: L.string("menu.settings"), action: #selector(handleOpenSettings), key: ","))
        updateItem = menuItem(title: Self.checkUpdateTitle, action: #selector(handleCheckForUpdate), key: "")
        menu.addItem(updateItem)
        menu.addItem(.separator())
        menu.addItem(menuItem(title: L.string("menu.quit"), action: #selector(handleQuit), key: "q"))
        statusItem.menu = menu
    }

    // MARK: - リミット表示

    struct LimitState {
        var summaries: [ServiceSummary]
        /// 最後に取得に成功した時刻。
        var lastSuccess: Date?
        /// 直近の取得エラー（成功したら nil）。
        var errorMessage: String?
        /// 値が古い（取得失敗が続いている）か。
        var isStale: Bool
        var now: Date
        /// スリープ抑止の状態（アイコン右下のマークとメニューのチェック）。
        var sleep: SleepPreventionState
        /// 蓋閉じスリープ抑止の状態（メニューの状態行）。
        var lid: LidStatus = .hidden
    }

    func update(state: LimitState) {
        updateIcon(state)
        updateMenu(state)
        updateSleepItems(state.sleep, lid: state.lid)
    }

    private var lastSleepState: SleepPreventionState?
    private var lastLidStatus: LidStatus?

    private func updateSleepItems(_ sleep: SleepPreventionState, lid: LidStatus) {
        guard sleep != lastSleepState || lid != lastLidStatus else { return }
        lastSleepState = sleep
        lastLidStatus = lid
        switch lid {
        case .hidden:
            lidStatusItem.isHidden = true
        case .armed:
            lidStatusItem.title = L.string("menu.sleep.lid.armed")
        case .onBattery:
            lidStatusItem.title = L.string("menu.sleep.lid.battery")
        case .needsApproval:
            lidStatusItem.title = L.string("menu.sleep.lid.approve")
        case .unavailable(let reason):
            lidStatusItem.title = L.format("menu.sleep.lid.unavailable", reason)
        }
        if lid != .hidden { lidStatusItem.isHidden = false }
        // クリックできるのは未許可のときだけ（システム設定を開く）。
        lidStatusItem.isEnabled = lid == .needsApproval
        sleepToggleItem.state = sleep == .off ? .off : .on
        switch sleep {
        case .off:
            sleepStatusItem.isHidden = true
        case .armed:
            sleepStatusItem.title = L.string("menu.sleep.armed")
            sleepStatusItem.isHidden = false
        case .active(let agents):
            sleepStatusItem.title = L.format("menu.sleep.active", agents.map(\.displayName).joined(separator: ", "))
            sleepStatusItem.isHidden = false
        }
        // チェック状態・文言が変わったので kuntraykun 用スナップショットを書き出し直す（連携 v4）。
        onMenuContentChanged?()
    }

    private func updateIcon(_ state: LimitState) {
        let key = iconKey(state)
        guard key != lastIconKey, let button = statusItem.button else { return }
        lastIconKey = key
        let image = LimitIconRenderer.image(gauges: IconGauge.make(from: state.summaries),
                                           dimmed: state.isStale || state.lastSuccess == nil,
                                           height: iconHeight, sleep: state.sleep)
        button.image = image
        badgeLeading?.constant = image.size.width - (badgeView?.frame.width ?? 8)
        KuntraykunIconExport.export(image)
    }

    private func iconKey(_ state: LimitState) -> String {
        // 1% 単位で変わったときだけ描き直す。
        func pct(_ v: Double?) -> String { v.map { String(Int($0 * 100)) } ?? "-" }
        let cells = IconGauge.make(from: state.summaries).map {
            "\($0.kind?.rawValue ?? $0.name):\($0.name):\($0.health):\(pct($0.outer)):\(pct($0.inner))"
        }
        return cells.joined(separator: "|") + "|stale=\(state.isStale || state.lastSuccess == nil)|h=\(iconHeight)|sleep=\(state.sleep.markKey)"
    }

    private func updateMenu(_ state: LimitState) {
        // サービスごとに 1 項目。表示は棒グラフのカスタムビュー、title は kuntraykun のサブメニュー
        // （連携 v4。ビューは共有されない）向けの 1 行の文字表記。
        let rows = state.summaries.map { s -> (title: String, detail: String) in
            let detail = LimitDetail.lines(for: s).map { line -> String in
                switch line {
                case .group(let name): return "[" + name + "]"
                case .bar(let label, _, let w): return windowText(w, label: label, now: state.now)
                }
            }.joined(separator: ",")
            return (serviceLine(s, now: state.now), detail)
        }
        let lastUpdate: String
        if let t = state.lastSuccess {
            lastUpdate = L.format("menu.last_update", ResetTimeFormatter.format(t, now: t))
        } else {
            lastUpdate = L.string("menu.last_update.never")
        }
        let error = state.errorMessage.map { L.format("menu.fetch_error", $0) }

        let key = rows.map { $0.title + "#" + $0.detail }.joined(separator: "\n")
            + "\n" + lastUpdate + "\n" + (error ?? "")
        guard key != lastMenuKey else { return }
        lastMenuKey = key

        for item in limitItems { menu.removeItem(item) }
        limitItems = []
        if state.summaries.isEmpty {
            let item = NSMenuItem(title: L.string("menu.no_data"), action: nil, keyEquivalent: "")
            item.isEnabled = false
            limitItems.append(item)
        }
        for (summary, row) in zip(state.summaries, rows) {
            let item = menuItem(title: row.title, action: #selector(handleOpenWebUI), key: "")
            item.view = LimitMenuRowView(summary: summary, now: state.now) { [weak self] in
                self?.openWebUI()
            }
            limitItems.append(item)
        }
        for (offset, item) in limitItems.enumerated() {
            menu.insertItem(item, at: 2 + offset)
        }
        lastUpdateItem.title = lastUpdate
        errorItem.title = error ?? ""
        errorItem.isHidden = error == nil
        // メニュー文言が変わったので kuntraykun 用スナップショットを書き出し直す（連携 v4）。
        onMenuContentChanged?()
    }

    private func serviceLine(_ s: ServiceSummary, now: Date) -> String {
        var name = s.kind?.displayName ?? s.name
        if let model = s.model { name += " " + model }
        switch s.health {
        case .authRequired: return name + "  " + L.string("menu.status.auth")
        case .pending: return name + "  " + L.string("menu.status.pending")
        case .error where s.fiveHour == nil && s.weekly == nil: return name + "  " + L.string("menu.status.error")
        default: break
        }
        var parts: [String] = []
        if let w = s.fiveHour { parts.append(windowText(w, label: "5h", now: now)) }
        if let w = s.weekly { parts.append(windowText(w, label: "1w", now: now)) }
        var line = name + "  " + parts.joined(separator: "   ")
        if s.health == .error { line += "  " + L.string("menu.status.error") }
        return line
    }

    /// `5h 28% (16:30)`。
    private func windowText(_ w: WindowSummary, label: String, now: Date) -> String {
        var text = label + " " + (w.remaining.map(ResetTimeFormatter.percent) ?? "--")
        if let reset = w.reset, reset > now {
            text += " (" + ResetTimeFormatter.format(reset, now: now) + ")"
        } else if w.reset == nil, let resetText = w.resetText, !resetText.isEmpty {
            text += " (" + resetText + ")"
        }
        return text
    }

    // MARK: - アップデート

    func setUpdateAvailable(tag: String) {
        updateItem.title = L.format("menu.install_update", tag)
        badgeView?.isHidden = false
        // メニュー文言が変わったので kuntraykun 用スナップショットを書き出し直す（連携 v4）。
        onMenuContentChanged?()
    }

    func clearUpdateAvailable() {
        updateItem.title = Self.checkUpdateTitle
        badgeView?.isHidden = true
        onMenuContentChanged?()
    }

    /// 赤バッジをアイコン右下へオーバーレイする。位置はアイコン画像の幅基準で固定し、
    /// 「ローカル」テキスト併記時（imagePosition = .imageLeading）でも常にアイコングリフの右下に乗せる。
    /// アイコン幅は表示内容で変わりうるため、`badgeLeading` を描き直しのたびに更新する。
    private func installBadge(on button: NSStatusBarButton) {
        let size: CGFloat = 8
        let iconWidth = button.image?.size.width ?? 18
        let badge = UpdateBadgeView(diameter: size)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.isHidden = true
        button.addSubview(badge)
        let leading = badge.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: iconWidth - size)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: size),
            badge.heightAnchor.constraint(equalToConstant: size),
            leading,
            badge.bottomAnchor.constraint(equalTo: button.bottomAnchor),
        ])
        badgeView = badge
        badgeLeading = leading
    }

    // MARK: - kuntraykun 連携

    /// kuntraykun 連携ブリッジを標準配線で生成する（アイコンの隠し/popUp/メニュー書き出し/項目実行は
    /// kunkit 側の既定実装。`NSStatusItem` は破棄せず保持し isVisible で隠す）。
    func makeKuntraykunBridge() -> KuntraykunBridge {
        KuntraykunBridge(statusItem: statusItem, menu: menu)
    }

    private func menuItem(title: String, action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func handleOpenSettings() { openSettings() }
    @objc private func handleCheckForUpdate() { checkForUpdate() }
    @objc private func handleRefresh() { refreshNow() }
    @objc private func handleOpenWebUI() { openWebUI() }
    @objc private func handleToggleSleep() { toggleSleepPrevention() }
    @objc private func handleOpenLidApproval() { openLidApprovalSettings() }
    @objc private func handleQuit() { quitApp() }
}

private extension SleepPreventionState {
    /// アイコンの描き直し判定用（マークの見た目は off / 待機 / 抑止中の 3 通り）。
    var markKey: String {
        switch self {
        case .off: return "off"
        case .armed: return "armed"
        case .active: return "active"
        }
    }
}

/// メニューに出す蓋閉じスリープ抑止の状態。
enum LidStatus: Equatable {
    /// 出さない（スリープ抑止 OFF、エージェント未起動で問題も無い、など）。
    case hidden
    /// 蓋を閉じてもスリープしない状態にしている。
    case armed
    /// エージェント起動中だがバッテリー駆動なので、蓋を閉じるとスリープする。
    case onBattery
    /// ヘルパーがシステム設定で未許可（クリックで開く）。
    case needsApproval
    /// ヘルパーを使えない（理由付き）。
    case unavailable(String)
}
