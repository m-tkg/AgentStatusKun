import AppKit
import AgentStatusKunCore
import IOKit.ps
import ServiceManagement

/// 蓋を閉じてもスリープしないようにする（外部ディスプレイ無しで蓋を閉じたときの clamshell sleep を止める）。
/// スリープのアサーションでは止められず、使えるのは root での `pmset disablesleep` だけなので、
/// 同梱の特権ヘルパー `AgentStatusKunClamshellHelper`（SMAppService のデーモン）に XPC で頼む。
/// 初回だけシステム設定の「ログイン項目」で許可が要り、以降はパスワードを求めない。
/// デーモンはアプリの PID を監視し、アプリが落ちたら元へ戻す。仕組みは mytty の `ClamshellSleepBlocker` と同じ。
///
/// 有効にするかどうか（エージェント起動中かつ電源接続中）は呼び出し側が `setDesired` で渡す。
@MainActor
final class ClamshellSleepBlocker {
    /// 現在、蓋閉じスリープを止めているか。
    private(set) var isArmed = false
    /// デーモンがシステム設定で未許可のため使えない。
    private(set) var needsApproval = false
    /// 直近のデーモンへの要求が失敗した（XPC が通らない・pmset が失敗した）。
    private(set) var lastRequestFailed = false
    /// `isArmed` / `needsApproval` / `lastRequestFailed` が変わったときの通知。
    var onChange: (() -> Void)?

    /// 登録の失敗内容（メニューに出す）。
    var registrationErrorDescription: String? { daemon?.registrationErrorDescription }
    /// アプリのバンドルから起動していない（`swift run` 等）ため使えない。
    var isAvailable: Bool { daemon != nil }

    private let daemon: ClamshellDaemonClient?
    private var desired = false
    /// デーモンに最後に受け付けられた状態（nil は不明）。
    private var requestedOfDaemon: Bool?
    private var requestInFlight = false

    init() {
        if Bundle.main.bundleURL.pathExtension == "app",
           let identifier = Bundle.main.bundleIdentifier,
           identifier.hasPrefix("com.mtkg.agentstatuskun") {
            daemon = ClamshellDaemonClient(bundleIdentifier: identifier)
        } else {
            daemon = nil
        }
        daemon?.onInvalidated = { [weak self] in
            // デーモンが落ちて再起動すると状態を失うので、次の apply で要求し直す。
            guard let self else { return }
            self.requestedOfDaemon = nil
            self.setArmed(false)
            self.apply()
        }
    }

    /// デーモンを登録する（未登録のときだけ）。登録するとシステム設定で許可を求められる。
    func registerIfNeeded() {
        daemon?.registerIfNeeded()
        apply()
    }

    func openApprovalSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func setDesired(_ keepAwake: Bool) {
        desired = keepAwake
        apply()
    }

    private func apply() {
        guard let daemon, !requestInFlight else { return }
        guard daemon.isApproved else {
            requestedOfDaemon = nil
            setArmed(false)
            setNeedsApproval(daemon.requiresApproval)
            return
        }
        setNeedsApproval(false)
        guard requestedOfDaemon != desired else { return }
        let requested = desired
        requestInFlight = true
        daemon.setKeepAwake(requested, watchedPID: ProcessInfo.processInfo.processIdentifier) { [weak self] success in
            guard let self else { return }
            self.requestInFlight = false
            self.requestedOfDaemon = success ? requested : nil
            if self.lastRequestFailed == success {
                self.lastRequestFailed = !success
                self.onChange?()
            }
            self.setArmed(success && requested)
            // 応答待ちの間に望む状態が変わっていたら追いかける（失敗時は次の setDesired で再試行）。
            if success, self.desired != requested {
                self.apply()
            }
        }
    }

    private func setArmed(_ armed: Bool) {
        guard isArmed != armed else { return }
        isArmed = armed
        onChange?()
    }

    private func setNeedsApproval(_ needed: Bool) {
        guard needsApproval != needed else { return }
        needsApproval = needed
        onChange?()
    }
}

/// SMAppService での登録と、`AgentStatusKunClamshellHelper` への XPC 接続。
@MainActor
private final class ClamshellDaemonClient {
    private let label: String
    private let service: SMAppService
    private var connection: NSXPCConnection?
    var onInvalidated: (() -> Void)?

    init(bundleIdentifier: String) {
        label = ClamshellHelperService.label(bundleIdentifier: bundleIdentifier)
        service = SMAppService.daemon(plistName: ClamshellHelperService.plistName(bundleIdentifier: bundleIdentifier))
    }

    var isApproved: Bool { service.status == .enabled }
    var requiresApproval: Bool { service.status == .requiresApproval }
    private(set) var registrationErrorDescription: String?

    func registerIfNeeded() {
        guard service.status == .notRegistered || service.status == .notFound else { return }
        do {
            try service.register()
            registrationErrorDescription = nil
        } catch {
            registrationErrorDescription = error.localizedDescription
        }
    }

    func setKeepAwake(_ enabled: Bool, watchedPID: pid_t, completion: @escaping @MainActor (Bool) -> Void) {
        let deliver = DeliverOnce(completion)
        guard let proxy = xpcProxy(onError: { Task { @MainActor in deliver.run(false) } }) else {
            deliver.run(false)
            return
        }
        proxy.setKeepAwake(enabled, watchedPID: watchedPID) { success in
            Task { @MainActor in deliver.run(success) }
        }
    }

    private func xpcProxy(onError: @escaping @Sendable () -> Void) -> ClamshellHelperXPC? {
        if connection == nil {
            let connection = NSXPCConnection(machServiceName: label, options: .privileged)
            connection.remoteObjectInterface = NSXPCInterface(with: ClamshellHelperXPC.self)
            connection.invalidationHandler = { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.connection != nil else { return }
                    self.connection = nil
                    self.onInvalidated?()
                }
            }
            connection.resume()
            self.connection = connection
        }
        return connection?.remoteObjectProxyWithErrorHandler { _ in onError() } as? ClamshellHelperXPC
    }
}

/// XPC の応答とエラーの両方が呼ばれうるので、完了処理を 1 回にまとめる。
private final class DeliverOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var completion: (@MainActor (Bool) -> Void)?

    init(_ completion: @escaping @MainActor (Bool) -> Void) {
        self.completion = completion
    }

    @MainActor
    func run(_ success: Bool) {
        lock.lock()
        let completion = completion
        self.completion = nil
        lock.unlock()
        completion?(success)
    }
}

/// 電源（AC / バッテリー）の監視。蓋閉じスリープ抑止を電源接続中だけに限るために使う。
@MainActor
final class PowerSourceMonitor {
    var onChange: (() -> Void)?
    private var source: CFRunLoopSource?

    /// 電源アダプタから給電中か。バッテリーの無い Mac や取得できないときは true。
    var isOnACPower: Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
        else { return true }
        return (type as String) != kIOPMBatteryPowerKey
    }

    func start() {
        guard source == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<PowerSourceMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.onChange?() }
        }, context)?.takeRetainedValue() else { return }
        // メニューを開いている間（イベントトラッキング中）も通知を受けるため common モードに載せる。
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.source = source
    }
}
