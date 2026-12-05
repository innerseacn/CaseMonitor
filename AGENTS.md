# CaseMonitor 项目经验教训

## F12 快捷键显示

| 方式 | 结果 |
|------|------|
| `keyEquivalent = "\u{F70F}"` (NSF12FunctionKey) | ✅ 原生右对齐，但字形偏小 |
| SwiftUI `.keyboardShortcut()` | ❌ 功能键字体偏小 |
| attributedTitle + tabStop | ❌ 菜单撑宽且不对齐 |
| 自定义 NSView | ❌ 手动布局无法完美匹配系统菜单 |

**结论：** 只能用 `keyEquivalent = "\u{F70F}"` + `keyEquivalentModifierMask = []`，这是系统唯一原生支持 F12 右对齐的方式。不接受 "字体偏小" 的替代方案只会更差。

---

## LAContext 异步回调

`LAContext.evaluatePolicy(.deviceOwnerAuthentication)` 是异步的，必须在 completion handler 中更新 UI：

```swift
// ❌ 错误：toggle() 返回后 isReadable 还没变
state.toggle()
rebuildMenu()

// ✅ 正确：在异步回调完成后再刷新
state.toggle { rebuildMenu(); updateStatusBarIcon() }
```

---

## 文件权限不需要管理员

文件夹属于当前用户时，`chmod 700` 无需 `osascript with administrator privileges` — owner 可以随时改回权限。

---

## 高亮处理（自定义 View）

自定义 NSMenuItem view 需要手动处理高亮：

- KVO 监听 `enclosingMenuItem.isHighlighted`
- 或在 `updateTrackingAreas` 中设置 `NSTrackingArea` + `mouseEntered/mouseExited`

---

## Carbon 全局热键

```swift
RegisterEventHotKey(UInt32(kVK_F12), 0, EventHotKeyID(...), ...)
```

回调是 C 函数指针，通过 `userData` 传 `Unmanaged` 引用回 Swift 对象。

---

## 编译依赖

统一走 `./build.sh`：它已包含 `-framework SwiftUI AppKit Carbon LocalAuthentication CoreWLAN UserNotifications`，先拷 `Info.plist` 再整包 `codesign`。手写 swiftc 时不要漏 `CoreWLAN` 和 `UserNotifications`。

## App Data 保护（WPS 备份目录）

`~/Library/Containers/<App>/Data/...` 受 TCC `SystemPolicyAppData` 保护：`stat` 可读，`chmod` 返回 `EPERM`。锁定这类目录必须给本 App「完全磁盘访问权限」，改权限位无效。

TCC 会把授权钉在签名身份上：ad-hoc 签名每次重编都会变，授权随之失效。`build.sh` 默认使用登录钥匙串里的本地自签名证书「CaseMonitor Signing」（DR = `certificate leaf`，跨重编稳定）；证书不存在时回退 ad-hoc 并提示。换机器需要重新生成这张证书，或在系统设置里重新授权。

---

## 菜单栏 App 架构选型

| 方式 | 编译 | 菜单外观控制 | 适用场景 |
|------|------|-------------|----------|
| SwiftUI MenuBarExtra | 快（需 `-parse-as-library`） | 弱，无法精确控制 | 简单菜单栏，无需快捷键标注 |
| AppKit NSStatusItem + NSMenu | 快 | 强，完全原生 | 需要 Fn 键、复杂布局时 |

本项目最终选用 **SwiftUI @main + AppKit NSMenu** 混合模式：SwiftUI 提供 App 入口 + LSUIElement（无 Dock 图标），AppKit 管理状态栏菜单。
