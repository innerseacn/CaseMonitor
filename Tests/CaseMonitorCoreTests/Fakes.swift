import Foundation

@testable import CaseMonitorCore

// 三个假端口：内存里的锁、记下来的通知、可编排的 Wi-Fi 与认证。
// 测试进程不碰文件系统、不抓通知中心、不弹认证框。

let twoSpecs = [
    FolderSpec(path: "/fake/case", label: "case"),
    FolderSpec(path: "/fake/wps", label: "WPS 备份"),
]

/// 内存里的假锁：权限位存在字典里
final class FakeLock: FolderLock {
    let specs: [FolderSpec]
    /// 存在的目录 → 权限位；不在字典里代表目录不存在
    var modes: [String: mode_t]
    /// chmod 会被系统拒绝（EPERM）的目录
    var refusing: Set<String>
    /// chmod 因别的原因失败的目录（EACCES），用来模拟「换了个失败方式」
    var failing: Set<String>
    /// 一共真的动过几次手
    private(set) var attempts: [FolderWrite] = []

    init(specs: [FolderSpec], modes: [String: mode_t] = [:], refusing: Set<String> = [], failing: Set<String> = []) {
        self.specs = specs
        self.modes = modes
        self.refusing = refusing
        self.failing = failing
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
            } else if failing.contains(observed.path) {
                write = FolderWrite(path: observed.path, target: target, outcome: .failed(errno: EACCES))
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

/// 只用假端口组装的 AppState：不碰文件系统、不抓通知中心、不弹认证框
func makeAppState(lock: FolderLock,
                  wifi: FakeWiFi = FakeWiFi(),
                  authentication: FakeAuthentication = FakeAuthentication()) -> AppState {
    AppState(lock: lock, wifi: wifi, authentication: authentication)
}

final class FakeWiFi: WiFiStatus {
    var isOn: Bool

    init(isOn: Bool = false) {
        self.isOn = isOn
    }
}

/// 可编排的认证：`answer` 决定结果（顺便可以改动世界，模拟认证期间发生的事），
/// `autoAnswers = false` 时把 completion 存下来，由测试决定何时落地。
final class FakeAuthentication: DeviceAuthentication {
    var answer: () -> Bool = { true }
    var autoAnswers = true
    private(set) var requests: [String] = []
    private(set) var pending: [(_ granted: Bool) -> Void] = []

    func request(reason: String, completion: @escaping (_ granted: Bool) -> Void) {
        requests.append(reason)
        if autoAnswers {
            completion(answer())
        } else {
            pending.append(completion)
        }
    }

    /// 把存下来的请求按顺序落地
    func answerPending(_ granted: Bool = true) {
        for completion in pending { completion(granted) }
        pending.removeAll()
    }
}
