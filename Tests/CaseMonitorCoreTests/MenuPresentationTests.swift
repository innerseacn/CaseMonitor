import Foundation
import Testing

@testable import CaseMonitorCore

/// 构造一条目录记录：只填展示关心的字段，不碰磁盘
private func entry(_ mode: mode_t, exists: Bool = true, error: String? = nil) -> FolderEntry {
    var entry = FolderEntry(path: "/fake/case", label: "case")
    entry.exists = exists
    entry.mode = mode | S_IFDIR
    entry.error = error
    return entry
}

@Suite("Menu Presentation")
struct MenuPresentationTests {
    @Test("目标态与现实的四种错位各有说法")
    func fourMismatchesReadDifferently() {
        let readable = entry(0o700)
        #expect(MenuPresentation.statusText(for: readable, target: .locked) == "case：可读（待锁定）")
        #expect(MenuPresentation.statusText(for: readable, target: .unlocked) == "case：可读")

        let sealed = entry(0o000)
        #expect(MenuPresentation.statusText(for: sealed, target: .locked) == "case：已锁定")
        #expect(MenuPresentation.statusText(for: sealed, target: .unlocked) == "case：已锁定（外部改动）")
    }

    @Test("目录不存在或出过错时，文案先说问题")
    func problemsTakeTheFrontRow() {
        #expect(MenuPresentation.statusText(for: entry(0o700, exists: false), target: .locked)
                    == "case：目录不存在")
        let failed = entry(0o700, error: "系统拒绝修改，需要「完全磁盘访问权限」")
        #expect(MenuPresentation.statusText(for: failed, target: .locked)
                    == "case：系统拒绝修改，需要「完全磁盘访问权限」")
        #expect(MenuPresentation.symbol(for: failed) == "exclamationmark.triangle")
    }

    @Test("状态栏图标跟着聚合态走")
    func statusSymbolFollowsAggregate() {
        #expect(MenuPresentation.symbol(for: .locked) == "lock.fill")
        #expect(MenuPresentation.symbol(for: .unlocked) == "lock.open")
        #expect(MenuPresentation.symbol(for: .degraded) == "lock.badge.xmark")
    }

    @Test("只有真被系统拒绝过才插「授予权限」一行")
    func grantRowAppearsOnlyAfterRefusal() {
        var clean = entry(0o000)
        #expect(MenuPresentation.plan(target: .locked, folders: [clean], aggregate: .locked).grantRow == nil)

        clean.permissionDenied = true
        let plan = MenuPresentation.plan(target: .locked, folders: [clean], aggregate: .degraded)
        #expect(plan.grantRow?.title == "打开「完全磁盘访问权限」设置…")
        #expect(plan.grantRow?.symbol == "gearshape")
        #expect(plan.folders[0].symbol == "lock.fill", "权限其实还锁着，图标按能不能读")
    }

    @Test("同样的状态翻出同样的 MenuPlan，界面因此不重建")
    func sameStateSamePlan() {
        let entries = [entry(0o000), entry(0o700)]
        let plan = MenuPresentation.plan(target: .locked, folders: entries, aggregate: .degraded)
        #expect(MenuPresentation.plan(target: .locked, folders: entries, aggregate: .degraded) == plan)
        #expect(MenuPresentation.plan(target: .unlocked, folders: entries, aggregate: .degraded) != plan,
                "目标态变了就得重建")
    }

    @Test("plan(for:) 把状态整份翻出来，壳不必自己读领域字段")
    func planReadsTheWholeState() {
        let lock = FakeLock(specs: twoSpecs,
                            modes: ["/fake/case": 0o700, "/fake/wps": 0o000],
                            refusing: ["/fake/case"])
        let state = makeAppState(lock: lock)
        state.convergeAutomatically()

        let plan = MenuPresentation.plan(for: state)
        #expect(plan.statusSymbol == "lock.badge.xmark")
        #expect(plan.toggle == MenuRow(title: "解锁", symbol: "lock.open"))
        #expect(plan.folders[0].title == "case：系统拒绝修改，需要「完全磁盘访问权限」")
        #expect(plan.folders[1].title == "WPS 备份：已锁定")
        #expect(plan.grantRow != nil)
    }
}
