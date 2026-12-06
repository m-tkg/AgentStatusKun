import Foundation
import AgentStatusKunCore

// 蓋閉じスリープ抑止の特権ヘルパー（デーモン）。
// アプリ内の `Contents/MacOS/AgentStatusKunClamshellHelper` に同梱し、SMAppService で launchd デーモンとして登録、
// XPC で呼ばれる。行うのは `pmset disablesleep` だけで、受け付けるのは本プロジェクトのチームで署名された
// AgentStatusKun だけ。仕組みは mytty の `mytty-clamshell-helper` と同じ。

/// 自分を含むアプリの bundle ID（…/X.app/Contents/MacOS/AgentStatusKunClamshellHelper）。
/// launchd の BundleProgram は argv[0] をバンドル相対で渡すので、dyld が持つ絶対パスから解決する。
private func enclosingBundleIdentifier() -> String? {
    guard let executableURL = Bundle.main.executableURL else { return nil }
    let bundleURL = executableURL.resolvingSymlinksInPath()
        .deletingLastPathComponent()  // MacOS
        .deletingLastPathComponent()  // Contents
        .deletingLastPathComponent()  // X.app
    guard bundleURL.pathExtension == "app",
          let identifier = Bundle(url: bundleURL)?.bundleIdentifier,
          identifier.hasPrefix("com.mtkg.agentstatuskun"),
          identifier.count < 64
    else { return nil }
    return identifier
}

private func runPMSet(disableSleep: Bool) -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    process.arguments = ["disablesleep", disableSleep ? "1" : "0"]
    do {
        try process.run()
    } catch {
        return false
    }
    process.waitUntilExit()
    return process.terminationStatus == 0
}

private final class HelperListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let exported: ClamshellHelperExported

    init(core: ClamshellHelperCore) {
        exported = ClamshellHelperExported(core: core)
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // 本プロジェクトのチームで署名された AgentStatusKun（本番 / ローカル）以外は、メッセージが届く前に拒否する。
        let requirement = #"anchor apple generic and "#
            + #"(identifier "com.mtkg.agentstatuskun" or identifier "com.mtkg.agentstatuskun.local") and "#
            + #"certificate leaf[subject.OU] = "G72M73C546""#
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: ClamshellHelperXPC.self)
        connection.exportedObject = exported
        connection.resume()
        return true
    }
}

private final class ClamshellHelperExported: NSObject, ClamshellHelperXPC {
    private let core: ClamshellHelperCore

    init(core: ClamshellHelperCore) {
        self.core = core
    }

    func setKeepAwake(_ enabled: Bool, watchedPID: Int32, reply: @escaping @Sendable (Bool) -> Void) {
        reply(core.setKeepAwake(enabled, watchedPID: watchedPID))
    }
}

guard let bundleIdentifier = enclosingBundleIdentifier() else {
    // AgentStatusKun のバンドルから起動されていなければ何もしない。
    exit(1)
}

private let core = ClamshellHelperCore(setDisableSleep: runPMSet)
private let delegate = HelperListenerDelegate(core: core)
private let listener = NSXPCListener(machServiceName: ClamshellHelperService.label(bundleIdentifier: bundleIdentifier))
listener.delegate = delegate
listener.resume()
RunLoop.main.run()
