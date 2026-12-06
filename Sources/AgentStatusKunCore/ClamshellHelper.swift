import Foundation

// 蓋を閉じてもスリープしない（clamshell sleep の抑止）ための特権ヘルパー関連。
// スリープのアサーションでは蓋閉じのスリープを止められず、確実なのは root での `pmset disablesleep` だけ。
// そこで mytty と同じく、アプリ同梱のデーモン（SMAppService で登録し、ログイン項目で一度だけ許可）を root で動かし、
// XPC 越しに切り替える。

/// アプリと特権ヘルパー（`AgentStatusKunClamshellHelper`）の XPC インターフェース。
@objc public protocol ClamshellHelperXPC {
    /// システム全体のスリープ無効化（`pmset disablesleep`）を切り替える。
    /// 有効の間、デーモンは `watchedPID` を監視し、そのプロセスが終了したら直ちに元へ戻す
    /// （アプリが落ちても Mac が寝ないままにならないように）。`pmset` が成功したかを返す。
    func setKeepAwake(_ enabled: Bool, watchedPID: Int32, reply: @escaping @Sendable (Bool) -> Void)
}

/// アプリ・ヘルパー・`bundle.sh` で共有する名前。launchd のラベル（＝ mach サービス名）は
/// bundle ID から作り、本番とローカルビルドがそれぞれ別のデーモンを持つようにする。
public enum ClamshellHelperService {
    public static func label(bundleIdentifier: String) -> String {
        bundleIdentifier + ".clamshelld"
    }

    public static func plistName(bundleIdentifier: String) -> String {
        label(bundleIdentifier: bundleIdentifier) + ".plist"
    }
}

/// デーモン側の状態機械。`pmset disablesleep` は状態が変わるときだけ実行し、
/// アプリのプロセスを監視して終了したら元へ戻す。副作用は注入するので root なしでテストできる。
public final class ClamshellHelperCore: @unchecked Sendable {
    private let queue = DispatchQueue(label: "clamshell-helper-core")
    private let setDisableSleep: (Bool) -> Bool
    private let isProcessAlive: (pid_t) -> Bool
    private let pollInterval: TimeInterval

    private var enabled = false
    private var watchedPID: pid_t = 0
    private var watchTimer: DispatchSourceTimer?

    public init(
        pollInterval: TimeInterval = 2,
        setDisableSleep: @escaping (Bool) -> Bool,
        isProcessAlive: @escaping (pid_t) -> Bool = { kill($0, 0) == 0 }
    ) {
        self.pollInterval = pollInterval
        self.setDisableSleep = setDisableSleep
        self.isProcessAlive = isProcessAlive
    }

    /// 要求された状態にする。`pmset` が失敗したら false（状態は据え置くので、再試行で再実行される）。
    public func setKeepAwake(_ requested: Bool, watchedPID pid: pid_t) -> Bool {
        queue.sync {
            if requested {
                guard pid > 0, isProcessAlive(pid) else { return false }
                if !enabled {
                    guard setDisableSleep(true) else { return false }
                    enabled = true
                }
                watchedPID = pid
                startWatchTimerLocked()
                return true
            }
            stopWatchTimerLocked()
            if enabled {
                guard setDisableSleep(false) else { return false }
                enabled = false
            }
            return true
        }
    }

    private func startWatchTimerLocked() {
        guard watchTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + pollInterval, repeating: pollInterval)
        timer.setEventHandler { [weak self] in self?.watchTickLocked() }
        timer.resume()
        watchTimer = timer
    }

    private func stopWatchTimerLocked() {
        watchTimer?.cancel()
        watchTimer = nil
    }

    /// タイマーから `queue` 上で呼ばれる。
    private func watchTickLocked() {
        guard enabled else {
            stopWatchTimerLocked()
            return
        }
        if !isProcessAlive(watchedPID) {
            if setDisableSleep(false) {
                enabled = false
                stopWatchTimerLocked()
            }
            // 失敗したらタイマーを残して次の周期で再試行する。
        }
    }
}

/// 蓋を閉じてもスリープしないようにする条件。
/// スリープ抑止中（エージェント起動中）かつ電源接続中だけ。バッテリー駆動ではカバンの中での発熱・電池切れを避けるため有効にしない。
public enum LidClosedKeepAwake {
    public static func isWanted(sleep: SleepPreventionState, onACPower: Bool) -> Bool {
        sleep.preventsSleep && onACPower
    }
}
