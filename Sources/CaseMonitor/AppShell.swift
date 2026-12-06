import AppKit
import Carbon
import CaseMonitorCore
import CoreWLAN
import SwiftUI
import UserNotifications

// MARK: - App Delegate

class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, CWEventDelegate {
    private let state = AppState(lock: POSIXFolderLock(specs: AppState.defaultSpecs),
                                 wifi: SystemWiFiStatus(),
                                 authentication: SystemAuthentication())
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var wifiClient: CWWiFiClient?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var uiSignature = ""

    func applicationDidFinishLaunching(_: Notification) {
        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.delegate = self
        notificationCenter.requestAuthorization(options: [.alert, .sound]) { _, _ in }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        state.didChange = { [weak self] events in
            self?.updateUI()
            events.forEach(Notices.deliver)
        }
        registerF12()
        startWiFiMonitoring()
        syncNow()
        startTimer()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // MARK: Menu

    private func updateUI() {
        let signature = state.uiSignature
        guard signature != uiSignature else { return }
        uiSignature = signature
        rebuildMenu()
        updateStatusBarIcon()
    }

    /// 读盘 + 收敛 + 刷新，计时器与 Wi-Fi 事件共用
    private func syncNow() {
        let events = state.reloadFromDisk() + state.convergeAutomatically()
        updateUI()
        events.forEach(Notices.deliver)
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let toggleItem = NSMenuItem(title: state.toggleTitle,
                                    action: #selector(toggleAction),
                                    keyEquivalent: "")
        toggleItem.image = NSImage(systemSymbolName: state.toggleIconName, accessibilityDescription: nil)
        toggleItem.keyEquivalent = "\u{F70F}"
        toggleItem.keyEquivalentModifierMask = []
        menu.addItem(toggleItem)

        for folder in state.folders {
            let item = NSMenuItem(title: state.statusText(for: folder),
                                  action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: state.statusIconName(for: folder),
                                 accessibilityDescription: nil)
            menu.addItem(item)
        }

        if state.needsPermissionGrant {
            let grantItem = NSMenuItem(title: "打开「完全磁盘访问权限」设置…",
                                       action: #selector(openPrivacySettings),
                                       keyEquivalent: "")
            grantItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
            menu.addItem(grantItem)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func updateStatusBarIcon() {
        statusItem.button?.image = NSImage(systemSymbolName: state.statusIconName,
                                           accessibilityDescription: "Case Monitor")
    }

    @objc private func toggleAction() {
        state.toggle()
    }

    @objc private func openPrivacySettings() {
        let modern = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!
        if !NSWorkspace.shared.open(modern) {
            let legacy = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
            NSWorkspace.shared.open(legacy)
        }
    }

    @objc private func quitAction() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: Timer

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.syncNow()
        }
    }

    // MARK: Wi-Fi Events

    private func startWiFiMonitoring() {
        let client = CWWiFiClient.shared()
        client.delegate = self
        try? client.startMonitoringEvent(with: .powerDidChange)
        wifiClient = client
    }

    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) {
        DispatchQueue.main.async { [weak self] in self?.syncNow() }
    }

    func clientConnectionInterrupted() {
        DispatchQueue.main.async { [weak self] in self?.syncNow() }
    }

    // MARK: F12 HotKey

    private func registerF12() {
        var ref: EventHotKeyRef?
        guard RegisterEventHotKey(UInt32(kVK_F12), 0,
                                  EventHotKeyID(signature: 0x43415345, id: 1),
                                  GetEventDispatcherTarget(), 0, &ref) == noErr
        else { return }
        hotKeyRef = ref

        var handlerRef: EventHandlerRef?
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))

        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData else { return noErr }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            var hkID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            if hkID.id == 1 {
                DispatchQueue.main.async {
                    delegate.state.toggle()
                }
            }
            return noErr
        }

        InstallEventHandler(GetEventDispatcherTarget(), callback, 1, &eventSpec,
                            Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        eventHandlerRef = handlerRef
    }

    deinit {
        if let ref = hotKeyRef { UnregisterEventHotKey(ref) }
        if let ref = eventHandlerRef { RemoveEventHandler(ref) }
        timer?.invalidate()
    }
}

// MARK: - SwiftUI App Entry Point

@main
struct CaseMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings { }
    }
}
