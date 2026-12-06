import Foundation
import XCTest
@testable import AgentStatusKunCore

/// 蓋を閉じてもスリープしない機能（特権ヘルパー側の状態機械と、有効にする条件）のテスト。
/// ヘルパーの仕組みは mytty の `ClamshellHelperCore` に揃えている。
final class ClamshellHelperCoreTests: XCTestCase {
    private final class PMSetLog: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Bool] = []
        var result = true

        func record(_ value: Bool) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            values.append(value)
            return result
        }

        var calls: [Bool] {
            lock.lock()
            defer { lock.unlock() }
            return values
        }
    }

    private final class LockedBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Bool
        init(_ value: Bool) { stored = value }
        var value: Bool {
            get { lock.lock(); defer { lock.unlock() }; return stored }
            set { lock.lock(); defer { lock.unlock() }; stored = newValue }
        }
    }

    func testAppliesPMSetOnlyWhenStateChanges() {
        let log = PMSetLog()
        let core = ClamshellHelperCore(setDisableSleep: { log.record($0) }, isProcessAlive: { _ in true })
        XCTAssertTrue(core.setKeepAwake(true, watchedPID: 42))
        XCTAssertTrue(core.setKeepAwake(true, watchedPID: 42))
        XCTAssertEqual(log.calls, [true])
        XCTAssertTrue(core.setKeepAwake(false, watchedPID: 42))
        XCTAssertTrue(core.setKeepAwake(false, watchedPID: 42))
        XCTAssertEqual(log.calls, [true, false])
    }

    func testRejectsEnablingForDeadOrInvalidProcess() {
        let log = PMSetLog()
        let core = ClamshellHelperCore(setDisableSleep: { log.record($0) }, isProcessAlive: { _ in false })
        XCTAssertFalse(core.setKeepAwake(true, watchedPID: 42))
        XCTAssertFalse(core.setKeepAwake(true, watchedPID: 0))
        XCTAssertTrue(log.calls.isEmpty)
    }

    func testKeepsPreviousStateWhenPMSetFails() {
        let log = PMSetLog()
        log.result = false
        let core = ClamshellHelperCore(setDisableSleep: { log.record($0) }, isProcessAlive: { _ in true })
        XCTAssertFalse(core.setKeepAwake(true, watchedPID: 42))
        // 失敗したので有効になっていない扱い。再試行すると pmset をもう一度呼ぶ。
        log.result = true
        XCTAssertTrue(core.setKeepAwake(true, watchedPID: 42))
        XCTAssertEqual(log.calls, [true, true])
    }

    func testRestoresSleepWhenWatchedProcessExits() async throws {
        let log = PMSetLog()
        let alive = LockedBox(true)
        let core = ClamshellHelperCore(
            pollInterval: 0.05, setDisableSleep: { log.record($0) }, isProcessAlive: { _ in alive.value })
        XCTAssertTrue(core.setKeepAwake(true, watchedPID: 42))
        alive.value = false
        var restored = false
        for _ in 0..<100 {
            if log.calls == [true, false] {
                restored = true
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(restored)
    }

    func testServiceLabelDerivesFromBundleIdentifier() {
        XCTAssertEqual(ClamshellHelperService.label(bundleIdentifier: "com.mtkg.agentstatuskun"),
                       "com.mtkg.agentstatuskun.clamshelld")
        XCTAssertEqual(ClamshellHelperService.plistName(bundleIdentifier: "com.mtkg.agentstatuskun.local"),
                       "com.mtkg.agentstatuskun.local.clamshelld.plist")
    }
}

final class LidClosedKeepAwakeTests: XCTestCase {
    func testOnlyWhilePreventingSleepOnACPower() {
        let active = SleepPreventionState.active([.claudeCode])
        XCTAssertTrue(LidClosedKeepAwake.isWanted(sleep: active, onACPower: true))
        XCTAssertFalse(LidClosedKeepAwake.isWanted(sleep: active, onACPower: false))
        XCTAssertFalse(LidClosedKeepAwake.isWanted(sleep: .armed, onACPower: true))
        XCTAssertFalse(LidClosedKeepAwake.isWanted(sleep: .off, onACPower: true))
    }
}
