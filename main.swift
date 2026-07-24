import SwiftUI
import AppKit
import Carbon
import LocalAuthentication
import CoreWLAN

// MARK: - App State

class AppState {
    let folderPaths: [String]
    var folderStates: [Bool]

    var isReadable: Bool { folderStates.allSatisfy { $0 } }

    var isWiFiOn: Bool {
        CWWiFiClient.shared().interface()?.powerOn() ?? false
    }

    init() {
        let paths = [
            "/Users/you/case",
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Containers/com.kingsoft.wpsoffice.mac.global/Data/.kingsoft/office6/data/backup")
                .path
        ]
        folderPaths = paths
        folderStates = paths.map { FileManager.default.isReadableFile(atPath: $0) }
    }

    func refresh() {
        folderStates = folderPaths.map { FileManager.default.isReadableFile(atPath: $0) }
    }

    func toggle(completion: (() -> Void)? = nil) {
        if isReadable {
            lock()
            completion?()
        } else {
            guard !isWiFiOn else {
                notifyWiFiBlocked()
                return
            }
            unlock(completion: completion)
        }
    }

    func enforceLockIfWiFiOn() {
        guard isWiFiOn, isReadable else { return }
        lock()
    }

    private func notifyWiFiBlocked() {
        let n = NSUserNotification()
        n.title = "CaseMonitor"
        n.informativeText = "WiFi 已开启，请先关闭 WiFi 再解锁文件夹"
        NSUserNotificationCenter.default.deliver(n)
    }

    private func lock() {
        for path in folderPaths {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/chmod")
            p.arguments = ["000", path]
            try? p.run()
            p.waitUntilExit()
        }
        refresh()
    }

    private func unlock(completion: (() -> Void)?) {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return }
        ctx.evaluatePolicy(.deviceOwnerAuthentication,
                           localizedReason: "解锁文件夹需要授权") { ok, _ in
            guard ok else { return }
            for path in self.folderPaths {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/chmod")
                p.arguments = ["700", path]
                try? p.run()
                p.waitUntilExit()
            }
            DispatchQueue.main.async {
                self.refresh()
                completion?()
            }
        }
    }
}

// MARK: - App Delegate

class AppDelegate: NSObject, NSApplicationDelegate {
    private let state = AppState()
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    func applicationDidFinishLaunching(_: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusBarIcon()
        rebuildMenu()
        registerF12()
        startTimer()
    }

    // MARK: Menu

    private func rebuildMenu() {
        let menu = NSMenu()
        let icon = state.isReadable ? "lock" : "lock.open"

        let toggleItem = NSMenuItem(title: state.isReadable ? "锁定" : "解锁",
                                    action: #selector(toggleAction),
                                    keyEquivalent: "")
        toggleItem.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        toggleItem.keyEquivalent = "\u{F70F}"
        toggleItem.keyEquivalentModifierMask = []
        menu.addItem(toggleItem)

        for (i, path) in state.folderPaths.enumerated() {
            let readable = state.folderStates[i]
            let label: String = {
                if path.hasSuffix("/case") { return "case" }
                if path.hasSuffix("/backup") { return "WPS 备份" }
                return (path as NSString).lastPathComponent
            }()
            let item = NSMenuItem(title: "\(label)：\(readable ? "可读" : "不可读")",
                                  action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: readable ? "checkmark.circle" : "xmark.circle",
                                 accessibilityDescription: nil)
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        menu.addItem(quitItem)

        self.statusItem.menu = menu
    }

    private func updateStatusBarIcon() {
        statusItem.button?.image = NSImage(systemSymbolName: state.isReadable ? "folder" : "folder.badge.questionmark",
                                           accessibilityDescription: "Case Monitor")
    }

    @objc private func toggleAction() {
        state.toggle { self.rebuildMenu(); self.updateStatusBarIcon() }
    }

    @objc private func quitAction() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: Timer

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            self.state.refresh()
            self.state.enforceLockIfWiFiOn()
            self.rebuildMenu()
            self.updateStatusBarIcon()
        }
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
                    delegate.state.toggle {
                        delegate.rebuildMenu()
                        delegate.updateStatusBarIcon()
                    }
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
