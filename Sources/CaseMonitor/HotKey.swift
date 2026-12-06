import Carbon
import Foundation

/// 全局热键模块：注册、派发、注销全在这里。
///
/// 调用方只说「哪个键、按下去做什么」，不用碰 EventHotKeyRef / EventTypeSpec /
/// EventHandlerUPP / Unmanaged 这套 Carbon 生命周期，也不用记得回调要切回主线程。
final class HotKey {
    private struct Binding {
        let id: UInt32
        let onPress: () -> Void
    }

    private let signature: OSType
    private var bindings: [Binding] = []
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var handlerRef: EventHandlerRef?

    /// - Parameter signature: 这套热键的四字符标签（OSType），只用于在系统里区分归属。
    init(signature: OSType) {
        self.signature = signature
    }

    /// 注册一个全局热键。系统拒绝就返回 false，模块不会留下半截状态。
    /// 按下时 `onPress` 一定在主线程上执行。
    @discardableResult
    func register(_ virtualKey: UInt32, modifiers: UInt32 = 0, onPress: @escaping () -> Void) -> Bool {
        installHandlerIfNeeded()

        let id = UInt32(bindings.count + 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(virtualKey, modifiers,
                                         EventHotKeyID(signature: signature, id: id),
                                         GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }

        hotKeyRefs.append(ref)
        bindings.append(Binding(id: id, onPress: onPress))
        return true
    }

    // MARK: Carbon 生命周期

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        var ref: EventHandlerRef?

        // EventHandlerUPP 是不能捕获上下文的 C 函数指针，所以把 self 走 userData 绕回来。
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return noErr }
            let owner = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            owner.handle(id: pressed.id)
            return noErr
        }

        let status = InstallEventHandler(GetEventDispatcherTarget(), callback, 1, &spec,
                                         Unmanaged.passUnretained(self).toOpaque(), &ref)
        if status == noErr {
            handlerRef = ref
        }
    }

    private func handle(id: UInt32) {
        guard let binding = bindings.first(where: { $0.id == id }) else { return }
        DispatchQueue.main.async { binding.onPress() }
    }

    deinit {
        hotKeyRefs.forEach { UnregisterEventHotKey($0) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
