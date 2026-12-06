import Darwin
import Foundation
import AgentStatusKunCore

/// Mac 全体のプロセスから、起動中の LLM agent（CLI）を探す。
/// 判定は Core の `AgentProcessMatcher`（mytty と同じ規則）。引数を読めるのは自分のユーザーのプロセスだけだが、
/// エージェントは自分で起動するものなので十分。
enum AgentProcessScanner {
    static func runningAgents() -> Set<AgentKind> {
        var found: Set<AgentKind> = []
        let uid = getuid()
        for pid in allProcessIDs() where pid > 0 {
            guard ownerUID(of: pid) == uid else { continue }
            let procArgs = processArguments(of: pid)
            // 実行ファイルがアップデートで消えたプロセス（Homebrew cask の旧版など）は proc_pidpath が ENOENT になるので、
            // KERN_PROCARGS2 に残る起動時のパスで代用する。
            guard let path = executablePath(of: pid) ?? procArgs?.executablePath else { continue }
            if let agent = AgentProcessMatcher.agent(executablePath: path, arguments: procArgs?.arguments ?? []) {
                found.insert(agent)
            }
        }
        return found
    }

    private static func allProcessIDs() -> [pid_t] {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return [] }
        // 走査中にプロセスが増えても収まるよう余裕を持たせる。
        var buffer = [pid_t](repeating: 0, count: Int(estimated) + 64)
        let count = proc_listallpids(&buffer, Int32(MemoryLayout<pid_t>.size * buffer.count))
        guard count > 0 else { return [] }
        return Array(buffer.prefix(Int(count)))
    }

    private static func ownerUID(of pid: pid_t) -> uid_t? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return info.pbsi_uid
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// `KERN_PROCARGS2` から起動時の実行パスと argv を読む（argv は先頭 3 つまでで足りる）。
    private static func processArguments(of pid: pid_t) -> (executablePath: String?, arguments: [String])? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }

        // 先頭は argc、その後に実行パス、NUL 埋め、argv が NUL 区切りで続く。
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        let pathStart = index
        while index < size, buffer[index] != 0 { index += 1 }  // 実行パス
        let execPath = String(decoding: buffer[pathStart..<index], as: UTF8.self)
        while index < size, buffer[index] == 0 { index += 1 }  // 埋め草
        var args: [String] = []
        while index < size, args.count < min(Int(argc), 3) {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            args.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return (execPath.isEmpty ? nil : execPath, args)
    }
}

/// システムのスリープ抑止（mytty と同じく `ProcessInfo.beginActivity`）。
/// 画面のスリープは止めない（エージェントの作業を続けさせるのが目的のため）。
@MainActor
final class SleepAssertion {
    private var activity: NSObjectProtocol?

    var isHeld: Bool { activity != nil }

    func set(_ hold: Bool) {
        if hold, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled],
                reason: "An LLM agent is running (AgentStatusKun)")
        } else if !hold, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}
