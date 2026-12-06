import AppKit
import OSLog
import AgentStatusKunCore
import KunAppKit
import KunIntegrationBridge
import KunSupport
import KunUpdateKit

private let log = Logger(subsystem: "com.mtkg.agentstatuskun", category: "app")

/// アプリ本体。設定の読込・反映、ステータスバー UI・設定ウィンドウ・
/// アップデート・kuntraykun 連携の配線を担う。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = KunSettingsStore<Settings>(
        url: KunSettingsStore<Settings>.defaultURL(appFolderName: "AgentStatusKun"), defaultValue: .default)

    private var settings = Settings.default

    private var statusBar: StatusBarController?
    private var settingsWindowController: SettingsWindowController?
    private var updateCheckTimer: Timer?
    private var kuntraykunBridge: KuntraykunBridge?

    // アップデート関連。
    private let updateService = UpdateService()
    private let selfUpdater = SelfUpdater(appName: "AgentStatusKun")
    private var availableRelease: ReleaseInfo?

    // リミット取得関連。
    private let fetcher = LimitFetcher()
    private var refreshTimer: Timer?
    private var lastResponse: LimitResponse?
    private var lastSuccess: Date?
    private var lastError: String?
    private var isFetching = false

    // スリープ抑止関連（LLM agent 起動中はスリープしない）。
    /// エージェントの起動を確認する間隔（秒）。
    private static let agentScanInterval: TimeInterval = 10
    private let sleepAssertion = SleepAssertion()
    private var agentScanTimer: Timer?
    private var runningAgents: Set<AgentKind> = []
    private var isScanning = false
    /// 蓋を閉じてもスリープしない（エージェント起動中かつ電源接続中だけ。特権ヘルパー経由）。
    private let clamshellBlocker = ClamshellSleepBlocker()
    private let powerMonitor = PowerSourceMonitor()

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings = store.load()

        statusBar = StatusBarController(
            openSettings: { [weak self] in self?.openSettings() },
            checkForUpdate: { [weak self] in self?.startUpdateCheck(interactive: true) },
            refreshNow: { [weak self] in self?.refreshLimits() },
            openWebUI: { [weak self] in self?.openWebUI() },
            toggleSleepPrevention: { [weak self] in self?.toggleSleepPrevention() },
            openLidApprovalSettings: { [weak self] in self?.clamshellBlocker.openApprovalSettings() },
            quit: { NSApp.terminate(nil) }
        )

        // kuntraykun 連携（kunkit）: 管理対象なら自分のアイコンを隠し、showMenu でメニューを出す。
        // v4: メニュー構造を共有してサブメニュー表示・項目実行にも応じる（初回書き出しは start() 内）。
        let bridge = statusBar!.makeKuntraykunBridge()
        bridge.start()
        kuntraykunBridge = bridge
        // メニュー文言の変化（アップデート有無）でスナップショットを書き出し直す。
        statusBar?.onMenuContentChanged = { [weak self] in
            self?.kuntraykunBridge?.exportMenuSnapshot()
        }

        // 蓋閉じスリープ抑止: ヘルパーの状態や電源が変わったら描き直す（描き直しの中で有効/無効を決め直す）。
        clamshellBlocker.onChange = { [weak self] in self?.renderLimits() }
        powerMonitor.onChange = { [weak self] in self?.renderLimits() }
        powerMonitor.start()

        // 設定の反映（取得タイマーの開始と初回取得を含む）。
        applySettings(settings)

        startUpdateCheck(interactive: false)
        startUpdateTimer()
    }

    /// 設定を各所へ反映する。
    /// `previous` が nil（起動時）なら全て反映し、それ以外は変わった部分だけ反映する。
    private func applySettings(_ settings: Settings, previous: Settings? = nil) {
        let limit = settings.limit
        if previous?.limit.effectiveRefreshInterval != limit.effectiveRefreshInterval {
            restartRefreshTimer(interval: limit.effectiveRefreshInterval)
        }
        if previous?.limit.apiURL != limit.apiURL {
            lastResponse = nil
            lastSuccess = nil
            lastError = nil
            refreshLimits()
        } else if previous?.limit.hiddenServices != limit.hiddenServices {
            renderLimits()
        }
        if previous?.sleep != settings.sleep {
            applySleepPrevention()
        }
    }

    // MARK: - スリープ抑止

    /// メニューの「エージェント起動中はスリープしない」の切り替え。
    private func toggleSleepPrevention() {
        let old = settings
        settings.sleep.preventWhileAgentRunning.toggle()
        try? store.save(settings)
        applySettings(settings, previous: old)
        if settings.sleep.preventWhileAgentRunning, clamshellBlocker.needsApproval {
            confirmLidApproval()
        }
    }

    /// 蓋閉じスリープ抑止のヘルパーが未許可なら、説明してからシステム設定を開く（ON に切り替えたときだけ）。
    private func confirmLidApproval() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L.string("alert.lid_approval.title")
        alert.informativeText = L.string("alert.lid_approval.body")
        alert.addButton(withTitle: L.string("alert.lid_approval.open"))
        alert.addButton(withTitle: L.string("alert.lid_approval.later"))
        if alert.runModal() == .alertFirstButtonReturn {
            clamshellBlocker.openApprovalSettings()
        }
    }

    /// 設定 ON の間だけエージェントの起動を定期確認する。OFF なら確認をやめて抑止も解く。
    private func applySleepPrevention() {
        agentScanTimer?.invalidate()
        agentScanTimer = nil
        if settings.sleep.preventWhileAgentRunning {
            let timer = Timer.scheduledTimer(withTimeInterval: Self.agentScanInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scanAgents()
                }
            }
            timer.tolerance = 2
            agentScanTimer = timer
            // 蓋閉じスリープ抑止のヘルパーを登録しておく（初回はシステム設定で許可が必要）。
            clamshellBlocker.registerIfNeeded()
            scanAgents()
        } else {
            runningAgents = []
        }
        renderLimits()
    }

    /// プロセス一覧の走査はバックグラウンドで行い、結果だけメインスレッドで反映する。
    private func scanAgents() {
        guard !isScanning else { return }
        isScanning = true
        Task { @MainActor in
            let agents = await Task.detached(priority: .utility) { AgentProcessScanner.runningAgents() }.value
            isScanning = false
            guard settings.sleep.preventWhileAgentRunning else { return }
            if agents != runningAgents {
                log.notice("running agents: \(agents.map(\.rawValue).sorted().joined(separator: ","), privacy: .public)")
            }
            runningAgents = agents
            renderLimits()
        }
    }

    private var sleepState: SleepPreventionState {
        SleepPreventionState(enabled: settings.sleep.preventWhileAgentRunning, runningAgents: runningAgents)
    }

    func applicationWillTerminate(_ notification: Notification) {
        sleepAssertion.set(false)
        // 応答を待たずに終了しても、ヘルパーがこのプロセスの終了を見て元へ戻す。
        clamshellBlocker.setDesired(false)
    }

    /// メニューに出す蓋閉じスリープ抑止の状態。
    private func lidStatus(for sleep: SleepPreventionState, onACPower: Bool) -> LidStatus {
        guard sleep != .off, clamshellBlocker.isAvailable else { return .hidden }
        if clamshellBlocker.isArmed { return .armed }
        if clamshellBlocker.needsApproval { return .needsApproval }
        if let error = clamshellBlocker.registrationErrorDescription { return .unavailable(error) }
        if sleep.preventsSleep {
            if !onACPower { return .onBattery }
            if clamshellBlocker.lastRequestFailed { return .unavailable(L.string("menu.sleep.lid.helper_failed")) }
        }
        return .hidden
    }

    // MARK: - リミット取得

    private func restartRefreshTimer(interval: Int) {
        refreshTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(interval), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshLimits()
            }
        }
        timer.tolerance = min(10, TimeInterval(interval) * 0.1)
        refreshTimer = timer
    }

    /// collector から取得してアイコン・メニューを更新する。失敗時は前回値を残し、メニューにエラーを出す。
    private func refreshLimits() {
        guard !isFetching else { return }
        isFetching = true
        let url = settings.limit.apiURL
        Task { @MainActor in
            let result: Result<LimitResponse, Error>
            do {
                result = .success(try await fetcher.fetch(urlString: url))
            } catch {
                result = .failure(error)
            }
            isFetching = false
            // 取得中に URL が変わったら、古い URL の結果は捨てて取り直す。
            guard url == settings.limit.apiURL else {
                refreshLimits()
                return
            }
            switch result {
            case .success(let response):
                lastResponse = response
                lastSuccess = Date()
                lastError = nil
            case .failure(let error):
                log.error("limit fetch failed: \(error.localizedDescription, privacy: .public)")
                lastError = error.localizedDescription
            }
            renderLimits()
        }
    }

    private func renderLimits() {
        let sleep = sleepState
        sleepAssertion.set(sleep.preventsSleep)
        let onACPower = powerMonitor.isOnACPower
        clamshellBlocker.setDesired(LidClosedKeepAwake.isWanted(sleep: sleep, onACPower: onACPower))
        let now = Date()
        let summaries = lastResponse.map {
            LimitSummarizer.summarize($0, now: now, hidden: settings.limit.hiddenServices)
        } ?? []
        // 取得間隔の 3 倍以上成功していなければ古い値として薄く表示する。
        let staleAfter = TimeInterval(settings.limit.effectiveRefreshInterval * 3)
        let isStale = lastSuccess.map { now.timeIntervalSince($0) > staleAfter } ?? true
        statusBar?.update(state: .init(
            summaries: summaries, lastSuccess: lastSuccess, errorMessage: lastError, isStale: isStale, now: now,
            sleep: sleep, lid: lidStatus(for: sleep, onACPower: onACPower)))
    }

    private func openWebUI() {
        guard let url = LimitFetcher.webUIURL(fromAPI: settings.limit.apiURL) else { return }
        NSWorkspace.shared.open(url)
    }

    private func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                initialSettings: settings,
                onChange: { [weak self] newSettings in
                    guard let self else { return }
                    let old = self.settings
                    var newSettings = newSettings
                    // スリープ抑止はメニューで切り替える項目。設定ダイアログが開いたままでも
                    // ダイアログ側の古い値で上書きしないよう、現在値を引き継ぐ。
                    newSettings.sleep = old.sleep
                    self.settings = newSettings
                    self.applySettings(newSettings, previous: old)
                    try? self.store.save(newSettings)
                }
            )
        }
        settingsWindowController?.show()
    }

    // MARK: - アップデート

    /// 定期サイレントチェック＋スリープ復帰チェックを開始する。
    /// 間隔と tolerance は kun シリーズ共通の `KunUpdateSchedule`（kunkit）を参照する
    /// （取得は kunkit の ETag 条件付きリクエストのため、変更が無ければレート制限も消費しない）。
    /// `Timer` はスリープ中に発火しないため、`didWakeNotification` で復帰時にも即チェックする。
    private func startUpdateTimer() {
        let timer = Timer.scheduledTimer(
            withTimeInterval: KunUpdateSchedule.checkInterval, repeats: true
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.startUpdateCheck(interactive: false)
            }
        }
        timer.tolerance = KunUpdateSchedule.checkIntervalTolerance
        updateCheckTimer = timer

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc private func systemDidWake() {
        startUpdateCheck(interactive: false)
        // スリープ中は取得タイマーも止まっているので、復帰時にすぐ取り直す。
        refreshLimits()
    }

    private func startUpdateCheck(interactive: Bool) {
        Task { @MainActor in
            do {
                let release = try await updateService.fetchLatestRelease()
                let isNewer = VersionComparator.isNewer(
                    tag: release.tagName, than: UpdateService.currentVersion)
                if isNewer {
                    availableRelease = release
                    statusBar?.setUpdateAvailable(tag: release.tagName)
                } else {
                    availableRelease = nil
                    statusBar?.clearUpdateAvailable()
                }
                // kuntraykun にもアップデート有無を伝える（集約バッジ/赤丸用）。
                kuntraykunBridge?.reportUpdate(isNewer)
                if interactive {
                    if isNewer {
                        promptInstall(release)
                    } else {
                        showInfo(L.format("update.latest", UpdateService.currentVersion))
                    }
                }
            } catch {
                log.error("update check failed: \(error.localizedDescription, privacy: .public)")
                if interactive {
                    showError(L.format("update.check_failed", error.localizedDescription))
                }
            }
        }
    }

    private func promptInstall(_ release: ReleaseInfo) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L.format("update.available.title", release.tagName)
        alert.informativeText = L.format("update.available.body", UpdateService.currentVersion)
        alert.addButton(withTitle: L.string("update.button.update"))
        alert.addButton(withTitle: L.string("update.button.open_release"))
        alert.addButton(withTitle: L.string("button.cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            performUpdate(release)
        case .alertSecondButtonReturn:
            if let url = URL(string: release.htmlUrl) { NSWorkspace.shared.open(url) }
        default:
            break
        }
    }

    private func performUpdate(_ release: ReleaseInfo) {
        Task { @MainActor in
            do {
                try await selfUpdater.performUpdate(to: release)
            } catch {
                log.error("self-update failed: \(error.localizedDescription, privacy: .public)")
                showError(L.format("update.failed", error.localizedDescription))
            }
        }
    }

    private func showInfo(_ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "AgentStatusKun"
        alert.informativeText = text
        alert.runModal()
    }

    private func showError(_ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L.string("alert.error.title")
        alert.informativeText = text
        alert.runModal()
    }
}
