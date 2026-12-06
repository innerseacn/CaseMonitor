import CoreWLAN
import Foundation
import LocalAuthentication

/// 解锁前的门槛只有一个问题：现在能不能解锁。答案带原因，UI 照原因说话。
public enum UnlockDecision: Equatable {
    case granted
    case wifiOn
    case notAuthenticated
    /// 已经有一次认证在跑，请求不排队
    case busy
}

/// Wi-Fi 状态（只读端口）
public protocol WiFiStatus {
    var isOn: Bool { get }
}

public struct SystemWiFiStatus: WiFiStatus {
    public init() {}

    public var isOn: Bool {
        CWWiFiClient.shared().interface()?.powerOn() ?? false
    }
}

/// 本机认证（动作端口）：线程与 LAContext 的生命周期由 adapter 自己管
public protocol DeviceAuthentication {
    func request(reason: String, completion: @escaping (_ granted: Bool) -> Void)
}

public final class SystemAuthentication: DeviceAuthentication {
    /// 认证期间要留住这个 context，否则系统会取消请求
    private var context: LAContext?

    public init() {}

    public func request(reason: String, completion: @escaping (_ granted: Bool) -> Void) {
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

/// 解锁门槛（Unlock Gate）：Wi-Fi 与本机认证只在这里问一次，问完不再问
public final class UnlockGate {
    private let wifi: WiFiStatus
    private let authentication: DeviceAuthentication
    private var requesting = false

    public init(wifi: WiFiStatus = SystemWiFiStatus(),
                authentication: DeviceAuthentication = SystemAuthentication()) {
        self.wifi = wifi
        self.authentication = authentication
    }

    public var isRequesting: Bool { requesting }

    public func request(reason: String, completion: @escaping (UnlockDecision) -> Void) {
        if requesting {
            completion(.busy)
            return
        }
        guard !wifi.isOn else {
            completion(.wifiOn)
            return
        }
        requesting = true
        authentication.request(reason: reason) { [weak self] granted in
            guard let self else { return }
            self.requesting = false
            // 认证期间 Wi-Fi 可能刚开：过期的 yes 在这里挡掉
            if granted, self.wifi.isOn {
                completion(.wifiOn)
                return
            }
            completion(granted ? .granted : .notAuthenticated)
        }
    }
}
