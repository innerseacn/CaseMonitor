import AppKit
import Carbon
import CoreWLAN
import Foundation
import LocalAuthentication
import UserNotifications

// MARK: - Lock Model

public enum LockTarget: Equatable {
    case locked
    case unlocked
}

public enum FolderMode {
    public static let locked: mode_t = 0o000
    public static let unlocked: mode_t = 0o700
    /// owner 的读 + 执行位
    public static let accessMask: mode_t = 0o500
}

public struct FolderEntry {
    public let path: String
    public let label: String
    public var exists = true
    public var mode: mode_t = FolderMode.locked
    /// 最近一次 chmod 失败的原因；成功后清空
    public var error: String?
    /// EPERM：被 macOS 的 App Data 保护拦截，需要完全磁盘访问权限
    public var permissionDenied = false

    public init(path: String, label: String) {
        self.path = path
        self.label = label
    }

    /// 目录需要 owner 的读 + 执行位才算可用
    public var isUnlocked: Bool { exists && (mode & FolderMode.accessMask) == FolderMode.accessMask }
    public var isLocked: Bool { exists && !isUnlocked }
}

public enum AggregateState {
    case locked
    case unlocked
    case degraded
}

// MARK: - App State

public final class AppState {
    public private(set) var folders: [FolderEntry]
    /// 期望状态。实际权限只是它的投影，只有这里决定动作方向。
    public private(set) var target: LockTarget = .locked
    public var onChange: (() -> Void)?
    private var authenticating = false
    private var authContext: LAContext?

    /// 菜单与图标的显示摘要，没有变化就不重建菜单
    public var uiSignature: String {
        let toggle = "\(toggleTitle)|\(toggleIconName)|\(statusIconName)"
        let rows = folders.map { "\(statusText(for: $0))|\(statusIconName(for: $0))" }
        return ([toggle] + rows + [needsPermissionGrant ? "grant" : ""]).joined(separator: ";")
    }

    public var isWiFiOn: Bool {
        CWWiFiClient.shared().interface()?.powerOn() ?? false
    }

    public var aggregate: AggregateState {
        let present = folders.filter { $0.exists }
        guard !present.isEmpty else { return .degraded }
        if folders.contains(where: { $0.error != nil }) { return .degraded }
        if present.allSatisfy({ $0.isLocked }) { return .locked }
        if present.allSatisfy({ $0.isUnlocked }) { return .unlocked }
        return .degraded
    }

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

    public init() {
        folders = [
            FolderEntry(path: "/Users/you/case", label: "case"),
            FolderEntry(path: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Containers/com.kingsoft.wpsoffice.mac.global/Data/.kingsoft/office6/data/backup")
                .path,
                label: "WPS 备份"),
        ]
        reloadFromDisk()
    }

    // MARK: Reading

    public func reloadFromDisk() {
        for index in folders.indices {
            var info = stat()
            guard stat(folders[index].path, &info) == 0 else {
                folders[index].exists = false
                folders[index].mode = FolderMode.locked
                folders[index].error = nil
                folders[index].permissionDenied = false
                continue
            }
            folders[index].exists = true
            folders[index].mode = info.st_mode
            if folders[index].error != nil && isAtTarget(folders[index]) {
                folders[index].error = nil
                folders[index].permissionDenied = false
                notify(title: "CaseMonitor", body: "\(folders[index].label)：已恢复正常")
            }
        }
    }

    public func statusText(for folder: FolderEntry) -> String {
        guard folder.exists else { return "\(folder.label)：目录不存在" }
        if let error = folder.error { return "\(folder.label)：\(error)" }
        if target == .locked {
            return folder.isLocked ? "\(folder.label)：已锁定" : "\(folder.label)：可读（待锁定）"
        }
        return folder.isUnlocked ? "\(folder.label)：可读" : "\(folder.label)：已锁定（外部改动）"
    }

    public func statusIconName(for folder: FolderEntry) -> String {
        guard folder.exists, folder.error == nil else { return "exclamationmark.triangle" }
        return folder.isLocked ? "lock.fill" : "lock.open"
    }

    // MARK: Converging

    /// 定时器与 Wi-Fi 事件驱动的自动收敛：只锁，永不自动解锁。
    public func convergeAutomatically() {
        if isWiFiOn, target == .unlocked {
            target = .locked
        }
        guard target == .locked else { return }
        lockAll()
    }

    public func toggle() {
        guard !authenticating else { return }

        if target == .unlocked {
            target = .locked
            lockAll()
            onChange?()
            return
        }

        // Wi-Fi 开着时先把漂移的目录补锁，再拒绝解锁；请求不排队
        convergeAutomatically()
        onChange?()
        guard !isWiFiOn else {
            notifyWiFiBlocked()
            return
        }

        authenticating = true
        requestAuthentication { [weak self] success in
            DispatchQueue.main.async {
                guard let self else { return }
                self.authenticating = false
                self.authContext = nil
                guard success, !self.isWiFiOn else {
                    if success { self.notifyWiFiBlocked() }
                    self.onChange?()
                    return
                }
                self.target = .unlocked
                self.unlockAll()
                if !self.folders.contains(where: { $0.exists && $0.isUnlocked }) {
                    self.target = .locked
                }
                self.onChange?()
            }
        }
    }

    private func lockAll() {
        for index in folders.indices where folders[index].exists && !folders[index].isLocked {
            changeMode(FolderMode.locked, at: index)
        }
    }

    private func unlockAll() {
        for index in folders.indices where folders[index].exists && folders[index].mode != FolderMode.unlocked {
            changeMode(FolderMode.unlocked, at: index)
        }
    }

    private func changeMode(_ mode: mode_t, at index: Int) {
        let label = folders[index].label
        guard chmod(folders[index].path, mode) == 0 else {
            let code = errno
            let denied = code == EPERM
            let message = denied
                ? "系统拒绝修改，需要「完全磁盘访问权限」"
                : "权限修改失败（\(String(cString: strerror(code)))）"
            let isFirstFailure = folders[index].error == nil
            folders[index].error = message
            folders[index].permissionDenied = denied
            if isFirstFailure {
                notify(title: "CaseMonitor", body: "\(label)：\(message)")
            }
            return
        }
        folders[index].mode = mode
        folders[index].permissionDenied = false
        if folders[index].error != nil {
            folders[index].error = nil
            notify(title: "CaseMonitor", body: "\(label)：已恢复正常")
        }
    }

    private func isAtTarget(_ folder: FolderEntry) -> Bool {
        target == .locked ? folder.isLocked : folder.isUnlocked
    }

    // MARK: Authentication

    private func requestAuthentication(_ completion: @escaping (Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            completion(false)
            return
        }
        authContext = context
        context.evaluatePolicy(.deviceOwnerAuthentication,
                               localizedReason: "解锁文件夹需要授权") { success, _ in
            completion(success)
        }
    }

    // MARK: Notifications

    private func notifyWiFiBlocked() {
        notify(title: "CaseMonitor", body: "WiFi 已开启，请先关闭 WiFi 再解锁文件夹")
    }

    private func notify(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let enabled = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
            guard enabled else {
                DispatchQueue.main.async { self.showAlert(title: title, message: body) }
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let request = UNNotificationRequest(identifier: UUID().uuidString,
                                                content: content,
                                                trigger: nil)
            center.add(request)
        }
    }

    private func showAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}
