import CaseMonitorCore
import CoreWLAN
import Foundation
import LocalAuthentication

/// 系统 Wi-Fi 状态（AppKit 壳提供，Core 只认 WiFiStatus 端口）
struct SystemWiFiStatus: WiFiStatus {
    var isOn: Bool {
        CWWiFiClient.shared().interface()?.powerOn() ?? false
    }
}

/// 本机认证。线程与 LAContext 的生命周期是这张端口的实现细节：
/// completion 一律回到主队列，Core 因此不必自己跳线程。
final class SystemAuthentication: DeviceAuthentication {
    /// 认证期间要留住这个 context，否则系统会取消请求
    private var context: LAContext?

    func request(reason: String, completion: @escaping (_ granted: Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            completion(false)
            return
        }
        self.context = context
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { granted, _ in
            DispatchQueue.main.async {
                self.context = nil
                completion(granted)
            }
        }
    }
}
