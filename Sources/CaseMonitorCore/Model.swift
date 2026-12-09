import Foundation

// MARK: - Lock Model

public enum LockTarget: Equatable {
    case locked
    case unlocked
}

public struct FolderEntry {
    public let path: String
    public let label: String
    public var exists = true
    public var mode: mode_t = LockPolicy.lockedPermissions
    /// 最近一次 chmod 失败的原因；成功后清空
    public var error: String?
    /// EPERM：被 macOS 的 App Data 保护拦截，需要完全磁盘访问权限
    public var permissionDenied = false

    public init(path: String, label: String) {
        self.path = path
        self.label = label
    }

}

public enum AggregateState: Equatable {
    case locked
    case unlocked
    case degraded
}

// MARK: - Events

/// 值不值得提醒，规则落在记录上：Core 只说出发生了什么，怎么提醒由壳决定。
public enum LockEvent: Equatable {
    /// 权限与目标态不符：改不动，或者被外部改动；原因已经成人话
    case failed(label: String, reason: String)
    /// 之前失败的目录现在到位了
    case restored(label: String)
    /// 想解锁，但 Wi-Fi 开着
    case wifiBlocked
}

// MARK: - App State

public final class AppState {
    public private(set) var folders: [FolderEntry]
    private let lock: FolderLock
    /// 期望状态。实际权限只是它的投影，只有这里决定动作方向。
    public private(set) var target: LockTarget = .locked
    /// 每次状态动作后回调：带来回变化（可能是空的），由壳决定刷新与提醒
    public var didChange: (([LockEvent]) -> Void)?
    private let wifi: WiFiStatus
    private let gate: UnlockGate

    /// 已经接过现状了：此后观测与目标态不符才算一次外部改动
    private var hasTakenBaseline = false

    public var aggregate: AggregateState { LockPolicy.aggregate(folders) }

    /// 有目录被系统拒绝过：需要用户去授予「完全磁盘访问权限」
    public var needsPermissionGrant: Bool { LockPolicy.needsPermissionGrant(folders) }

    /// 要盯的目录，顺序即菜单顺序
    public static let defaultSpecs: [FolderSpec] = [
        FolderSpec(path: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("case")
            .path,
            label: "case"),
        FolderSpec(path: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.kingsoft.wpsoffice.mac.global/Data/.kingsoft/office6/data/backup")
            .path,
            label: "WPS 备份"),
        FolderSpec(path: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures")
            .path,
            label: "照片"),
    ]

    public init(lock: FolderLock, wifi: WiFiStatus, authentication: DeviceAuthentication) {
        self.lock = lock
        self.wifi = wifi
        self.gate = UnlockGate(wifi: wifi, authentication: authentication)
        folders = lock.specs.map { FolderEntry(path: $0.path, label: $0.label) }
        reloadFromDisk()
    }

    // MARK: Reading

    /// 读盘并把观测并进记录；返回值得提醒的变化。
    ///
    /// `reportingDrift` 决定要不要把「观测与目标态不符」当成一次外部改动记进 `error`。
    /// 启动那两次都不报：`init` 与第一次 `sync()` 都是接手现状，不是目睹篡改 ——
    /// 两者的分工只是 `init` 不动手、第一次 `sync()` 照样补锁，但都不出声。
    @discardableResult
    public func reloadFromDisk(reportingDrift: Bool = false) -> [LockEvent] {
        let observed = lock.probe()
        var events: [LockEvent] = []
        for index in folders.indices where index < observed.count {
            folders[index].exists = observed[index].exists
            folders[index].mode = observed[index].mode
            guard observed[index].exists else {
                folders[index].error = nil
                folders[index].permissionDenied = false
                continue
            }
            if LockPolicy.matches(folders[index], target) {
                folders[index].permissionDenied = false
            }
            // 两条口径都要问（ADR-0001）：显示口径不符，或者权限位不是目标值。
            // `0o600` 在菜单上仍显示「已锁定」，owner 却还能读写 —— 那也是一次外部改动。
            let drifted = !LockPolicy.matches(folders[index], target)
                || LockPolicy.needsWrite(folders[index], target)
            if drifted, reportingDrift, folders[index].error == nil {
                // 已经有失败原因就留着：那是更具体的事实，不被漂移盖掉
                if let event = setError(at: index, to: driftReason(for: folders[index])) {
                    events.append(event)
                }
            } else if !drifted, let event = setError(at: index, to: nil) {
                events.append(event)
            }
        }
        return events
    }

    /// 漂移怎么说：显示口径变了就说可读／不可读；显示没变但权限位不是目标值，
    /// 就把实际权限位报出来（`0o600` 那种「已锁定」但其实还能读写）。
    private func driftReason(for entry: FolderEntry) -> String {
        if LockPolicy.matches(entry, target) {
            return "权限被外部改动（权限位 0\(String(format: "%03o", LockPolicy.permissions(of: entry)))）"
        }
        return LockPolicy.isReadable(entry)
            ? "权限被外部改动（现在可读）"
            : "权限被外部改动（现在不可读）"
    }


    // MARK: Converging
    /// 唯一的同步入口：读盘 → 自动收敛 → 把变化一次发出去。
    /// 定时器、Wi-Fi 事件、启动都走这里；谁触发都不用记得中间那几步。
    public func sync() {
        let events = reloadFromDisk(reportingDrift: hasTakenBaseline) + convergeAutomatically()
        hasTakenBaseline = true
        didChange?(events)
    }

    /// 定时器与 Wi-Fi 事件驱动的自动收敛：只锁，永不自动解锁。
    @discardableResult
    public func convergeAutomatically() -> [LockEvent] {
        if wifi.isOn, target == .unlocked {
            target = .locked
        }
        guard target == .locked else { return [] }
        return apply(to: .locked)
    }

    public func toggle() {
        if target == .unlocked {
            didChange?(apply(to: .locked))
            return
        }

        // Wi-Fi 开着时先把漂移的目录补锁，再问解锁门槛；请求不排队
        didChange?(convergeAutomatically())
        gate.request(reason: "解锁文件夹需要授权") { [weak self] decision in
            guard let self else { return }
            switch decision {
            case .busy:
                break
            case .notAuthenticated:
                self.didChange?([])
            case .wifiOn:
                self.didChange?([.wifiBlocked])
            case .granted:
                let events = self.apply(to: .unlocked)
                // 一个目录都没能读开，目标态就没实现，退回锁定
                if !self.folders.contains(where: { LockPolicy.isReadable($0) }) {
                    self.target = .locked
                }
                self.didChange?(events)
            }
        }
    }

    /// 定下目标态，并让 FolderLock 把目录推过去；写失败只在观测上记账
    @discardableResult
    private func apply(to newTarget: LockTarget) -> [LockEvent] {
        target = newTarget
        return lock.converge(to: newTarget).compactMap { record($0) }
    }

    private func record(_ write: FolderWrite) -> LockEvent? {
        guard let index = folders.firstIndex(where: { $0.path == write.path }) else { return nil }
        switch write.outcome {
        case .written:
            folders[index].mode = LockPolicy.permissions(for: write.target)
            folders[index].permissionDenied = false
            return setError(at: index, to: nil)
        case let .refused(code):
            return recordFailure(at: index, errno: code, denied: true)
        case let .failed(code):
            return recordFailure(at: index, errno: code, denied: false)
        }
    }

    private func recordFailure(at index: Int, errno code: Int32, denied: Bool) -> LockEvent? {
        folders[index].permissionDenied = denied
        let reason = denied
            ? "系统拒绝修改，需要「完全磁盘访问权限」"
            : "权限修改失败（\(String(cString: strerror(code)))）"
        return setError(at: index, to: reason)
    }

    /// 提醒只取决于记录上的 error 翻不翻转：同一个原因不重复提醒，
    /// 原因变了就提醒（新的失败方式不该被沉默吞掉），原因清了就是恢复。
    private func setError(at index: Int, to reason: String?) -> LockEvent? {
        let label = folders[index].label
        guard folders[index].error != reason else { return nil }
        folders[index].error = reason
        if let reason { return .failed(label: label, reason: reason) }
        return .restored(label: label)
    }

}
