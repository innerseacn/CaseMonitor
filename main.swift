import SwiftUI
import AppKit
import Carbon
import LocalAuthentication

// MARK: - App State

class AppState {
    var isReadable: Bool
    let folderPath = "/Users/you/case"

    init() {
        isReadable = FileManager.default.isReadableFile(atPath: folderPath)
    }

    func refresh() {
        isReadable = FileManager.default.isReadableFile(atPath: folderPath)
    }

    func toggle(completion: (() -> Void)? = nil) {
        if isReadable {
            lock()
            completion?()
        } else {
            unlock(completion: completion)
        }
    }

    private func lock() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/chmod")
        p.arguments = ["000", folderPath]
        try? p.run()
        p.waitUntilExit()
        refresh()
    }

    private func unlock(completion: (() -> Void)?) {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return }
        ctx.evaluatePolicy(.deviceOwnerAuthentication,
                           localizedReason: "解锁 Case 文件夹需要授权") { ok, _ in
            guard ok else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/chmod")
            p.arguments = ["700", self.folderPath]
            try? p.run()
            p.waitUntilExit()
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

        let statusItem = NSMenuItem(title: "case：\(state.isReadable ? "可读" : "不可读")",
                                    action: nil, keyEquivalent: "")
        statusItem.image = NSImage(systemSymbolName: state.isReadable ? "checkmark.circle" : "xmark.circle",
                                   accessibilityDescription: nil)
        menu.addItem(statusItem)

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
            let old = self.state.isReadable
            self.state.refresh()
            if old != self.state.isReadable {
                self.rebuildMenu()
                self.updateStatusBarIcon()
            }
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
