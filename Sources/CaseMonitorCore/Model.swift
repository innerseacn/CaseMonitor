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

// MARK: - App State

public final class AppState {
    public private(set) var folders: [FolderEntry]
    private let lock: FolderLock
    private let notices: NoticeDelivery
    /// 期望状态。实际权限只是它的投影，只有这里决定动作方向。
    public private(set) var target: LockTarget = .locked
    public var onChange: (() -> Void)?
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

    public init(lock: FolderLock = POSIXFolderLock(specs: AppState.defaultSpecs),
                notices: NoticeDelivery = SystemNoticeDelivery(),
                wifi: WiFiStatus = SystemWiFiStatus(),
                authentication: DeviceAuthentication = SystemAuthentication()) {
        self.lock = lock
        self.notices = notices
        self.wifi = wifi
        self.gate = UnlockGate(wifi: wifi, authentication: authentication)
        folders = lock.specs.map { FolderEntry(path: $0.path, label: $0.label) }
        reloadFromDisk()
    }

    // MARK: Reading

    public func reloadFromDisk() {
        let observed = lock.probe()
        for index in folders.indices where index < observed.count {
            folders[index].exists = observed[index].exists
            folders[index].mode = observed[index].mode
            guard observed[index].exists else {
                folders[index].error = nil
                folders[index].permissionDenied = false
                continue
            }
            if folders[index].error != nil && LockPolicy.matches(folders[index], target) {
                folders[index].error = nil
                folders[index].permissionDenied = false
                notices.deliver(title: "CaseMonitor", body: "\(folders[index].label)：已恢复正常")
            }
        }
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
    public func convergeAutomatically() {
        if wifi.isOn, target == .unlocked {
            target = .locked
        }
        guard target == .locked else { return }
        apply(to: .locked)
    }

    public func toggle() {
        if target == .unlocked {
            apply(to: .locked)
            onChange?()
            return
        }

        // Wi-Fi 开着时先把漂移的目录补锁，再问解锁门槛；请求不排队
        convergeAutomatically()
        onChange?()
        gate.request(reason: "解锁文件夹需要授权") { [weak self] decision in
            guard let self else { return }
            switch decision {
            case .busy:
                break
            case .notAuthenticated:
                self.onChange?()
            case .wifiOn:
                self.notifyWiFiBlocked()
                self.onChange?()
            case .granted:
                self.apply(to: .unlocked)
                // 一个目录都没能读开，目标态就没实现，退回锁定
                if !self.folders.contains(where: { LockPolicy.isReadable($0) }) {
                    self.target = .locked
                }
                self.onChange?()
            }
        }
    }

    /// 定下目标态，并让 FolderLock 把目录推过去；写失败只在观测上记账
    private func apply(to newTarget: LockTarget) {
        target = newTarget
        for write in lock.converge(to: newTarget) {
            record(write)
        }
    }

    private func record(_ write: FolderWrite) {
        guard let index = folders.firstIndex(where: { $0.path == write.path }) else { return }
        switch write.outcome {
        case .written:
            folders[index].mode = LockPolicy.permissions(for: write.target)
            folders[index].permissionDenied = false
            if folders[index].error != nil {
                folders[index].error = nil
                notices.deliver(title: "CaseMonitor", body: "\(folders[index].label)：已恢复正常")
            }
        case let .refused(code):
            recordFailure(at: index, errno: code, denied: true)
        case let .failed(code):
            recordFailure(at: index, errno: code, denied: false)
        }
    }

    private func recordFailure(at index: Int, errno code: Int32, denied: Bool) {
        let label = folders[index].label
        let message = denied
            ? "系统拒绝修改，需要「完全磁盘访问权限」"
            : "权限修改失败（\(String(cString: strerror(code)))）"
        let isFirstFailure = folders[index].error == nil
        folders[index].error = message
        folders[index].permissionDenied = denied
        if isFirstFailure {
            notices.deliver(title: "CaseMonitor", body: "\(label)：\(message)")
        }
    }



    // MARK: Notifications

    private func notifyWiFiBlocked() {
        notices.deliver(title: "CaseMonitor", body: "WiFi 已开启，请先关闭 WiFi 再解锁文件夹")
    }
}
