import Foundation
import Testing

@testable import CaseMonitorCore

/// 内存里的假锁：权限位存在字典里，不碰真实文件系统
private final class FakeLock: FolderLock {
    let specs: [FolderSpec]
    /// 存在的目录 → 权限位；不在字典里代表目录不存在
    var modes: [String: mode_t]
    /// chmod 会被系统拒绝（EPERM）的目录
    var refusing: Set<String>
    /// 一共真的动过几次手
    private(set) var attempts: [FolderWrite] = []

    init(specs: [FolderSpec], modes: [String: mode_t] = [:], refusing: Set<String> = []) {
        self.specs = specs
        self.modes = modes
        self.refusing = refusing
    }

    func probe() -> [FolderEntry] {
        specs.map { spec in
            var entry = FolderEntry(path: spec.path, label: spec.label)
            guard let mode = modes[spec.path] else {
                entry.exists = false
                return entry
            }
            entry.exists = true
            // stat 带回来的还有类型位，这里照抄现实
            entry.mode = mode | S_IFDIR
            return entry
        }
    }

    func converge(to target: LockTarget) -> [FolderWrite] {
        let wanted = LockPolicy.permissions(for: target)
        var writes: [FolderWrite] = []
        for observed in probe() where LockPolicy.needsWrite(observed, target) {
            let write: FolderWrite
            if refusing.contains(observed.path) {
                write = FolderWrite(path: observed.path, target: target, outcome: .refused(errno: EPERM))
            } else {
                modes[observed.path] = wanted
                write = FolderWrite(path: observed.path, target: target, outcome: .written)
            }
            attempts.append(write)
            writes.append(write)
        }
        return writes
    }
}

/// 记下投递了什么，不让测试进程去抓通知中心
private final class RecordingNotices: NoticeDelivery {
    private(set) var bodies: [String] = []

    func deliver(title: String, body: String) {
        bodies.append(body)
    }
}

private let twoSpecs = [
    FolderSpec(path: "/fake/case", label: "case"),
    FolderSpec(path: "/fake/wps", label: "WPS 备份"),
]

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
