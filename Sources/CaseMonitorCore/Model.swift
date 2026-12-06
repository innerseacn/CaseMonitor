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
    /// 权限改不动，原因已经成人话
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

    /// 菜单与图标的显示摘要，没有变化就不重建菜单
    public var uiSignature: String {
        let toggle = "\(toggleTitle)|\(toggleIconName)|\(statusIconName)"
        let rows = folders.map { "\(statusText(for: $0))|\(statusIconName(for: $0))" }
        return ([toggle] + rows + [needsPermissionGrant ? "grant" : ""]).joined(separator: ";")
    }


    public var aggregate: AggregateState { LockPolicy.aggregate(folders) }

    public var statusIconName: String {
        switch aggregate {
        case .locked: return "lock.fill"
        case .unlocked: return "lock.open"
        case .degraded: return "lock.badge.xmark"
        }
    }

    public var needsPermissionGrant: Bool { folders.contains { $0.permissionDenied } }

    public var toggleTitle: String { target == .locked ? "解锁" : "锁定" }
    public var toggleIconName: String { target == .locked ? "lock.open" : "lock" }

    /// 要盯的目录，顺序即菜单顺序
    public static let defaultSpecs: [FolderSpec] = [
        FolderSpec(path: "/Users/you/case", label: "case"),
        FolderSpec(path: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.kingsoft.wpsoffice.mac.global/Data/.kingsoft/office6/data/backup")
            .path,
            label: "WPS 备份"),
    ]

    public init(lock: FolderLock, wifi: WiFiStatus, authentication: DeviceAuthentication) {
        self.lock = lock
        self.wifi = wifi
        self.gate = UnlockGate(wifi: wifi, authentication: authentication)
        folders = lock.specs.map { FolderEntry(path: $0.path, label: $0.label) }
        reloadFromDisk()
    }

    // MARK: Reading

    /// 读盘并把观测并进记录；返回值得提醒的变化
    @discardableResult
    public func reloadFromDisk() -> [LockEvent] {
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
                if let event = setError(at: index, to: nil) { events.append(event) }
            }
        }
        return events
    }

    public func statusText(for folder: FolderEntry) -> String {
        guard folder.exists else { return "\(folder.label)：目录不存在" }
        if let error = folder.error { return "\(folder.label)：\(error)" }
        let readable = LockPolicy.isReadable(folder)
        switch (target, readable) {
        case (.locked, false): return "\(folder.label)：已锁定"
        case (.locked, true): return "\(folder.label)：可读（待锁定）"
        case (.unlocked, false): return "\(folder.label)：已锁定（外部改动）"
        case (.unlocked, true): return "\(folder.label)：可读"
        }
    }

    public func statusIconName(for folder: FolderEntry) -> String {
        guard folder.exists, folder.error == nil else { return "exclamationmark.triangle" }
        return LockPolicy.isReadable(folder) ? "lock.open" : "lock.fill"
    }

    // MARK: Converging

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
