import AppKit
import CaseMonitorCore
import UserNotifications

/// 把 LockEvent 送到人面前：系统通知优先，未授权时退回模态弹窗。
/// 「值不值得提醒」的规则在 Core 的记录上，这里只管投递。
enum Notices {
    static func deliver(_ event: LockEvent) {
        switch event {
        case let .failed(label, reason):
            shout("\(label)：\(reason)")
        case let .restored(label):
            shout("\(label)：已恢复正常")
        case .wifiBlocked:
            shout("WiFi 已开启，请先关闭 WiFi 再解锁文件夹")
        }
    }

    private static func shout(_ body: String, title: String = "CaseMonitor") {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let enabled = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
            guard enabled else {
                DispatchQueue.main.async { showAlert(title: title, message: body) }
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

    private static func showAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}
