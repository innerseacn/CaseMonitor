import Foundation
import Testing

@testable import CaseMonitorCore

@Suite("Folder Lock seam")
struct FolderLockTests {
    @Test("观测合并进记录：目标态没变，记录跟着盘走")
    func reloadMergesObservations() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o755])
        let state = makeAppState(lock: lock)

        #expect(state.folders.map(\.label) == ["case", "WPS 备份"])
        #expect(state.folders[0].exists)
        #expect(LockPolicy.permissions(of: state.folders[0]) == 0o755)
        // 0o755 能读，但目标态是锁定 → 「可读（待锁定）」
        #expect(MenuPresentation.statusText(for: state.folders[0], target: state.target) == "case：可读（待锁定）")
        #expect(!state.folders[1].exists)

        // 0o600 缺执行位 → 显示口径下已锁定；动作口径下权限位不标准，收敛会改写
        lock.modes["/fake/case"] = 0o600
        state.reloadFromDisk()
        #expect(MenuPresentation.statusText(for: state.folders[0], target: state.target) == "case：已锁定")
        #expect(LockPolicy.needsWrite(state.folders[0], .locked))
    }

    @Test("自动收敛把漂移的目录推回锁定，第二次就没事可做")
    func convergeIsIdempotent() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o700, "/fake/wps": 0o600])
        let state = makeAppState(lock: lock)

        let events = state.convergeAutomatically()

        #expect(lock.modes["/fake/case"] == 0o000)
        #expect(lock.modes["/fake/wps"] == 0o000)
        #expect(lock.attempts.count == 2)
        #expect(state.aggregate == .locked)
        #expect(events.isEmpty, "写成功没什么可提醒的")

        state.convergeAutomatically()
        #expect(lock.attempts.count == 2, "已到位的目录不该再被 chmod")
    }

    @Test("系统拒绝修改时记账：错误落在记录上，状态栏要求授权")
    func refusalIsRecordedNotSwallowed() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o700], refusing: ["/fake/case"])
        let state = makeAppState(lock: lock)

        let events = state.convergeAutomatically()

        #expect(events == [.failed(label: "case", reason: "系统拒绝修改，需要「完全磁盘访问权限」")])
        #expect(state.folders[0].error == "系统拒绝修改，需要「完全磁盘访问权限」")
        #expect(state.folders[0].permissionDenied)
        #expect(state.needsPermissionGrant)
        #expect(state.aggregate == .degraded)
        #expect(lock.modes["/fake/case"] == 0o700, "被拒绝的目录权限不该被假装改掉")

        // 再来一次：错误还在，同一个原因不再重复提醒
        #expect(state.convergeAutomatically().isEmpty)
        #expect(state.folders[0].error != nil)
    }

    @Test("换了个失败方式就要再提醒一次：去重按原因，不按次数")
    func changedReasonIsAnnounced() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o700], refusing: ["/fake/case"])
        let state = makeAppState(lock: lock)

        let first = state.convergeAutomatically()
        lock.refusing = []
        lock.failing = ["/fake/case"]
        let second = state.convergeAutomatically()

        #expect(first.count == 1)
        #expect(second == [.failed(label: "case", reason: "权限修改失败（Permission denied）")])
    }

    @Test("写成功会清掉之前的错误")
    func successClearsPriorFailure() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o700], refusing: ["/fake/case"])
        let state = makeAppState(lock: lock)

        state.convergeAutomatically()
        #expect(state.folders[0].error != nil)

        lock.refusing = []
        let events = state.convergeAutomatically()

        #expect(state.folders[0].error == nil)
        #expect(!state.folders[0].permissionDenied)
        #expect(!state.needsPermissionGrant)
        #expect(events == [.restored(label: "case")])
    }

    @Test("目标态只在推的时候改，写失败不改目标态")
    func targetSurvivesFailedWrites() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/wps": 0o755], refusing: ["/fake/wps"])
        let state = makeAppState(lock: lock)

        state.convergeAutomatically()

        #expect(state.target == .locked)
        #expect(MenuPresentation.plan(for: state).toggle == MenuRow(title: "解锁", symbol: "lock.open"))
        #expect(MenuPresentation.plan(for: state)
                    != MenuPresentation.plan(for: makeAppState(lock: FakeLock(specs: twoSpecs))),
                "记下了失败就得让界面重建")
    }
}
