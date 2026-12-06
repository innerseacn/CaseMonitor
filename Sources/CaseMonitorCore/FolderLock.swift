import Foundation

/// 要盯的目录（配置，不是观测）
public struct FolderSpec {
    public let path: String
    public let label: String

    public init(path: String, label: String) {
        self.path = path
        self.label = label
    }
}

/// 一次写权限位的结果。只带事实回来，不发消息、不碰 UI。
public enum LockOutcome: Equatable {
    case written
    /// 系统拒绝修改（EPERM）：多半是缺「完全磁盘访问权限」
    case refused(errno: Int32)
    case failed(errno: Int32)
}

/// 「哪个目录、推到哪个目标态、结果如何」
public struct FolderWrite: Equatable {
    public let path: String
    public let target: LockTarget
    public let outcome: LockOutcome

    public init(path: String, target: LockTarget, outcome: LockOutcome) {
        self.path = path
        self.target = target
        self.outcome = outcome
    }
}

/// 锁动作的 seam：读盘与写权限位。真实现走 stat/chmod，测试里换成内存里的假实现，
/// 于是 AppState 怎么调它（什么时候推、推成什么、写失败怎么记账）都能在没有系统权限的进程里跑。
public protocol FolderLock {
    /// 被管的目录，顺序即菜单顺序
    var specs: [FolderSpec] { get }

    /// 只读：现在每个目录是什么权限
    func probe() -> [FolderEntry]

    /// 把还没到位的目录推到 target，回报每一次真的动过手
    func converge(to target: LockTarget) -> [FolderWrite]
}

public struct POSIXFolderLock: FolderLock {
    public let specs: [FolderSpec]

    public init(specs: [FolderSpec]) {
        self.specs = specs
    }

    public func probe() -> [FolderEntry] {
        specs.map { spec in
            var entry = FolderEntry(path: spec.path, label: spec.label)
            var info = stat()
            guard stat(spec.path, &info) == 0 else {
                entry.exists = false
                entry.mode = LockPolicy.lockedPermissions
                return entry
            }
            entry.exists = true
            entry.mode = info.st_mode
            return entry
        }
    }

    public func converge(to target: LockTarget) -> [FolderWrite] {
        let wanted = LockPolicy.permissions(for: target)
        return probe().compactMap { observed in
            guard LockPolicy.needsWrite(observed, target) else { return nil }
            guard chmod(observed.path, wanted) == 0 else {
                let code = errno
                let outcome: LockOutcome = code == EPERM ? .refused(errno: code) : .failed(errno: code)
                return FolderWrite(path: observed.path, target: target, outcome: outcome)
            }
            return FolderWrite(path: observed.path, target: target, outcome: .written)
        }
    }
}
