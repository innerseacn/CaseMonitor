import AppKit
import Foundation
import UserNotifications

/// 「该提醒用户的事」怎么送到用户面前。AppState 只说发生了什么，不自己抓通知中心。
public protocol NoticeDelivery {
    func deliver(title: String, body: String)
}

/// 默认投递方式：系统通知优先，未授权时退回模态弹窗。
public struct SystemNoticeDelivery: NoticeDelivery {
    public init() {}

    public func deliver(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let enabled = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
            guard enabled else {
                DispatchQueue.main.async { Self.showAlert(title: title, message: body) }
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
