// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "CaseMonitor",
    platforms: [.macOS(.v14)],
    // Carbon 的 C 回调 + Unmanaged 在 Swift 6 严格并发下噪音很大，先锁在 5 模式
    targets: [
        .target(name: "CaseMonitorCore"),
        .executableTarget(name: "CaseMonitor", dependencies: ["CaseMonitorCore"]),
        .testTarget(name: "CaseMonitorCoreTests", dependencies: ["CaseMonitorCore"]),
    ],
    // Carbon 的 C 回调 + Unmanaged 在 Swift 6 严格并发下噪音很大，先锁在 5 模式
    swiftLanguageModes: [.v5]
)
