import Foundation

/// 锁状态的唯一口径：把「观测」（磁盘上实际是什么）和「目标态」放在一起比较。
///
/// 两个问题分开问，不要混：
/// - `matches` / `isReadable`：这个目录现在能用吗、显示上算不算已经在目标态。
/// - `needsWrite`：要不要真的 chmod 一次，即写一次能不能改变它的权限位。
public enum LockPolicy {
    public static let lockedPermissions: mode_t = 0o000
    public static let unlockedPermissions: mode_t = 0o700

    /// owner 的读 + 执行位。缺执行位就 cd 不进去，所以 0o600 也算锁住。
    private static let accessMask: mode_t = 0o500
    /// st_mode 里只有低 9 位是权限位，目录本身还带 S_IFDIR。
    private static let permissionMask: mode_t = 0o777

    public static func permissions(for target: LockTarget) -> mode_t {
        target == .locked ? lockedPermissions : unlockedPermissions
    }

    /// 观测里的权限位（剥掉 S_IFDIR 之类的文件类型位）
    public static func permissions(of entry: FolderEntry) -> mode_t {
        entry.mode & permissionMask
    }

    /// 可读 = 存在，且 owner 的 r+x 都在
    public static func isReadable(_ entry: FolderEntry) -> Bool {
        entry.exists && (entry.mode & accessMask) == accessMask
    }

    /// 显示口径上，这个观测是否已经是目标态
    public static func matches(_ entry: FolderEntry, _ target: LockTarget) -> Bool {
        entry.exists && isReadable(entry) == (target == .unlocked)
    }

    /// 是否还需要一次 chmod：存在，且权限位不正好等于目标态
    public static func needsWrite(_ entry: FolderEntry, _ target: LockTarget) -> Bool {
        entry.exists && permissions(of: entry) != permissions(for: target)
    }

    /// 一组观测汇总成状态条上的那一个状态
    public static func aggregate(_ entries: [FolderEntry]) -> AggregateState {
        let present = entries.filter { $0.exists }
        guard !present.isEmpty else { return .degraded }
        if entries.contains(where: { $0.error != nil }) { return .degraded }
        if present.allSatisfy({ !isReadable($0) }) { return .locked }
        if present.allSatisfy({ isReadable($0) }) { return .unlocked }
        return .degraded
    }

    /// 有目录被系统拒绝过：需要用户去授予「完全磁盘访问权限」
    public static func needsPermissionGrant(_ entries: [FolderEntry]) -> Bool {
        entries.contains { $0.permissionDenied }
    }
}
