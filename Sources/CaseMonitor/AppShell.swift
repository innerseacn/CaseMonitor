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
    /// 上一次渲染出去的可渲染结构；相等就不重建菜单
    private var renderedPlan: MenuPlan?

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
        let plan = MenuPresentation.plan(for: state)
        guard plan != renderedPlan else { return }
        renderedPlan = plan
        rebuildMenu(plan)
        updateStatusBarIcon(plan)
    }

    /// 读盘 + 收敛 + 刷新，计时器与 Wi-Fi 事件共用
    private func syncNow() {
        let events = state.reloadFromDisk() + state.convergeAutomatically()
        updateUI()
        events.forEach(Notices.deliver)
    }

    private func rebuildMenu(_ plan: MenuPlan) {
        let menu = NSMenu()

        let toggleItem = NSMenuItem(title: plan.toggle.title,
                                    action: #selector(toggleAction),
                                    keyEquivalent: "")
        toggleItem.image = NSImage(systemSymbolName: plan.toggle.symbol, accessibilityDescription: nil)
        toggleItem.keyEquivalent = "\u{F70F}"
        toggleItem.keyEquivalentModifierMask = []
        menu.addItem(toggleItem)

        for row in plan.folders {
            let item = NSMenuItem(title: row.title, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: row.symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }

        if let grant = plan.grantRow {
            let grantItem = NSMenuItem(title: grant.title,
                                       action: #selector(openPrivacySettings),
                                       keyEquivalent: "")
            grantItem.image = NSImage(systemSymbolName: grant.symbol, accessibilityDescription: nil)
            menu.addItem(grantItem)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func updateStatusBarIcon(_ plan: MenuPlan) {
        statusItem.button?.image = NSImage(systemSymbolName: plan.statusSymbol,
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
