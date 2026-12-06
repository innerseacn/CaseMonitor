import Foundation
import Testing

@testable import CaseMonitorCore

@Suite("Folder Lock seam")
struct FolderLockTests {
    @Test("观测合并进记录：目标态没变，记录跟着盘走")
    func reloadMergesObservations() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o755])
        let state = AppState(lock: lock)

        #expect(state.folders.map(\.label) == ["case", "WPS 备份"])
        #expect(state.folders[0].exists)
        #expect(LockPolicy.permissions(of: state.folders[0]) == 0o755)
        // 0o755 能读，但目标态是锁定 → 「可读（待锁定）」
        #expect(state.statusText(for: state.folders[0]) == "case：可读（待锁定）")
        #expect(!state.folders[1].exists)

        // 0o600 缺执行位 → 显示口径下已锁定；动作口径下权限位不标准，收敛会改写
        lock.modes["/fake/case"] = 0o600
        state.reloadFromDisk()
        #expect(state.statusText(for: state.folders[0]) == "case：已锁定")
        #expect(LockPolicy.needsWrite(state.folders[0], .locked))
    }

    @Test("自动收敛把漂移的目录推回锁定，第二次就没事可做")
    func convergeIsIdempotent() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o700, "/fake/wps": 0o600])
        let state = AppState(lock: lock)

        state.convergeAutomatically()

        #expect(lock.modes["/fake/case"] == 0o000)
        #expect(lock.modes["/fake/wps"] == 0o000)
        #expect(lock.attempts.count == 2)
        #expect(state.aggregate == .locked)

        state.convergeAutomatically()
        #expect(lock.attempts.count == 2, "已到位的目录不该再被 chmod")
    }

    @Test("系统拒绝修改时记账：错误落在记录上，状态栏要求授权")
    func refusalIsRecordedNotSwallowed() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o700], refusing: ["/fake/case"])
        let notices = RecordingNotices()
        let state = AppState(lock: lock, notices: notices)

        state.convergeAutomatically()

        let caseEntry = state.folders[0]
        #expect(caseEntry.error == "系统拒绝修改，需要「完全磁盘访问权限」")
        #expect(caseEntry.permissionDenied)
        #expect(state.needsPermissionGrant)
        #expect(state.aggregate == .degraded)
        #expect(notices.bodies == ["case：系统拒绝修改，需要「完全磁盘访问权限」"])
        #expect(lock.modes["/fake/case"] == 0o700, "被拒绝的目录权限不该被假装改掉")

        // 再来一次：错误还在，但不再重复提醒
        state.convergeAutomatically()
        #expect(notices.bodies.count == 1)
        #expect(state.folders[0].error != nil)
    }

    @Test("写成功会清掉之前的错误")
    func successClearsPriorFailure() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o700], refusing: ["/fake/case"])
        let notices = RecordingNotices()
        let state = AppState(lock: lock, notices: notices)

        state.convergeAutomatically()
        #expect(state.folders[0].error != nil)

        lock.refusing = []
        state.convergeAutomatically()

        #expect(state.folders[0].error == nil)
        #expect(!state.folders[0].permissionDenied)
        #expect(!state.needsPermissionGrant)
        #expect(notices.bodies.contains("case：已恢复正常"))
    }

    @Test("目标态只在推的时候改，写失败不改目标态")
    func targetSurvivesFailedWrites() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/wps": 0o755], refusing: ["/fake/wps"])
        let state = AppState(lock: lock, notices: RecordingNotices())

        state.convergeAutomatically()

        #expect(state.target == .locked)
        #expect(state.toggleTitle == "解锁")
        #expect(state.uiSignature != AppState(lock: FakeLock(specs: twoSpecs)).uiSignature)
    }
}
