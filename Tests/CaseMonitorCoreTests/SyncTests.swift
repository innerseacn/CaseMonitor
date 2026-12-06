import Foundation
import Testing

@testable import CaseMonitorCore

@Suite("Sync 入口")
struct SyncTests {
    @Test("sync() 一次走完：读盘、补锁、发变化")
    func syncRunsTheWholeCycle() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o000, "/fake/wps": 0o000])
        let state = makeAppState(lock: lock)
        var refreshes = 0
        var emitted: [LockEvent] = []
        state.didChange = { events in
            refreshes += 1
            emitted.append(contentsOf: events)
        }

        // 世界漂了：case 被外部改成可读
        lock.modes["/fake/case"] = 0o700
        state.sync()

        #expect(lock.modes["/fake/case"] == 0o000, "漂走的目录被补锁")
        #expect(refreshes == 1, "一次触发只刷新一次")
        #expect(emitted.isEmpty, "补锁成功没什么可提醒")

        state.sync()
        #expect(lock.attempts.count == 1, "已经到位的目录不该再被 chmod")
        #expect(refreshes == 2)
    }

    @Test("sync() 把失败也发出去：触发方不用自己收集事件")
    func syncCarriesFailures() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o700], refusing: ["/fake/case"])
        let state = makeAppState(lock: lock)
        var emitted: [LockEvent] = []
        state.didChange = { emitted.append(contentsOf: $0) }

        state.sync()

        #expect(emitted == [.failed(label: "case", reason: "系统拒绝修改，需要「完全磁盘访问权限」")])
        #expect(state.aggregate == .degraded)
    }
}
