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

    @Test("漂移提醒：该锁却被打开 ⇒ 一条「被改动」+ 一条「已恢复」")
    func driftIntoReadableIsReportedThenRestored() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o000, "/fake/wps": 0o000])
        let state = makeAppState(lock: lock)
        var emitted: [LockEvent] = []
        state.didChange = { emitted.append(contentsOf: $0) }

        // 第一次 sync 只接手现状：启动时就开着的目录不算篡改
        lock.modes["/fake/case"] = 0o700
        state.sync()
        #expect(emitted.isEmpty, "启动那次不提漂移")
        #expect(lock.modes["/fake/case"] == 0o000, "但照样补锁")

        lock.modes["/fake/case"] = 0o700      // 运行中被外部打开
        state.sync()

        #expect(emitted == [
            .failed(label: "case", reason: "权限被外部改动（现在可读）"),
            .restored(label: "case"),
        ])
        #expect(lock.modes["/fake/case"] == 0o000, "同一次 sync 里就补回锁")
        #expect(state.folders[0].error == nil, "补锁成功后记录干净")
    }

    @Test("漂移提醒：解锁态被外部锁上 ⇒ 提一次，而且不自动解锁")
    func driftIntoUnreadableIsReportedOnce() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o000, "/fake/wps": 0o000])
        let state = makeAppState(lock: lock)
        var emitted: [LockEvent] = []
        state.didChange = { emitted.append(contentsOf: $0) }

        state.sync()                          // 启动那次：只接手现状
        state.toggle()                        // Wi-Fi 关着、认证默认通过 ⇒ 解锁
        #expect(state.target == .unlocked)
        emitted.removeAll()

        lock.modes["/fake/wps"] = 0o000       // 外部把它锁上
        state.sync()

        #expect(emitted == [.failed(label: "WPS 备份", reason: "权限被外部改动（现在不可读）")])
        #expect(lock.modes["/fake/wps"] == 0o000, "自动收敛永不自动解锁")

        emitted.removeAll()
        state.sync()
        #expect(emitted.isEmpty, "同一个原因不重复提醒")
        #expect(state.aggregate == .degraded, "漂移没修好之前图标保持警示")
    }

    @Test("显示没变但权限位不对（0o600）也算被改动：owner 还能读写就不是「已锁定」")
    func partiallyOpenPermissionsCountAsDrift() {
        let lock = FakeLock(specs: twoSpecs, modes: ["/fake/case": 0o000, "/fake/wps": 0o000])
        let state = makeAppState(lock: lock)
        var emitted: [LockEvent] = []
        state.didChange = { emitted.append(contentsOf: $0) }

        state.sync()                          // 启动那次：只接手现状
        lock.modes["/fake/case"] = 0o600      // 显示口径仍是「已锁定」
        state.sync()

        #expect(emitted == [
            .failed(label: "case", reason: "权限被外部改动（权限位 0600）"),
            .restored(label: "case"),
        ])
        #expect(lock.modes["/fake/case"] == 0o000, "同一次 sync 里补成目标权限")
        #expect(MenuPresentation.statusText(for: state.folders[0], target: state.target)
                == "case：已锁定", "补完之后文案回到正常说法")
    }
}
