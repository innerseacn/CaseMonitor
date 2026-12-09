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
```swift
// ❌ 错误：toggle() 返回后 isReadable 还没变
state.toggle()
rebuildMenu()

// ✅ 正确：状态自己把变化发出来，壳在回调里刷新
state.didChange = { [weak self] events in
    self?.updateUI()
    events.forEach(Notices.deliver)
}
state.toggle()
```

认证本身也不在 `AppState` 里：`UnlockGate` 收 `WiFiStatus` 与
`DeviceAuthentication` 两个 adapter（`SystemAuthentication` 用 `LAContext`，
completion 切回主线程）。Wi-Fi 开着就不发认证弹窗，认证回来后还会再查一次 Wi-Fi。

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
这套 Carbon 生命周期（注册、`EventTypeSpec`、取 `EventHotKeyID`、注销）现在只存在于
`Sources/CaseMonitor/HotKey.swift`；调用方只写
`hotKeys.register(UInt32(kVK_F12)) { state.toggle() }`，`onPress` 由模块保证在主线程。
上面那条 F12 菜单标注的结论跟它无关 —— 菜单项还是 `keyEquivalent = "\u{F70F}"`（见第一条）。

---

## 构建与测试入口

- `./build.sh`：`swift build -c release` → 把 `.build/release/CaseMonitor` 拷进
  `CaseMonitor.app/Contents/MacOS/` → 拷 `Info.plist` → 整包 `codesign`
  （默认身份「CaseMonitor Signing」，缺失退回 ad-hoc 并告警）→ `codesign --verify --strict`。
  **`Info.plist` 必须在签名之前拷进去**，否则身份等于没签。
- **别自动启动或重启这个 app，也别跑它的副本**（`open`、直接跑二进制都算）：新实例的 target 是
  「锁定」，一起来就 `chmod 000` 那三个目录，`~/case/.ocpi` 里的办案沙盒当场不可读，环境废掉。
  `./build.sh` 只编译和签名，不启动，安全；运行效果由用户自己手动切换。
- 版本号只有 `Info.plist` 一处：`CFBundleShortVersionString`（给人看的 1.1.0）+
  `CFBundleVersion`（递增的构建号）。发版：改这两处 → `./build.sh` → 打 tag `vX.Y.Z`。
  `CaseMonitor.app/` 在 `.gitignore` 里，仓库不带二进制，别人 clone 后自己 build。
- `Info.plist` 里必须有 `CFBundleExecutable`。缺它时 LaunchServices 只能靠缓存记录解析可执行文件，
  下面那种污染就会致命（2026-12-09 就是这么把用户的启动搞坏的）。
- **原型 / 探针 bundle 绝不能复用生产 bundle id（`com.user.casemonitor`）**。LS 按 bundle id 记记录：
  /tmp 里一个同 id 的空壳就能把 `com.user.casemonitor` 解析到 `/private/tmp/…/probe-a.app`，
  真 app 反而起不来 —— 现象是双击「启动失败」、`open` 报
  `The application cannot be opened because its executable is missing.`，launchd 里连一次 spawn 都没有。
  探针要换 id；修回来用
  `/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister`
  的 `-u <坏 bundle>` + `-f /Applications/CaseMonitor.app`（`-dump` 看现状，不启动进程）。
- `./test.sh`：`swift test`，见下条坑；Core 的测试不需要启动 App，也不需要任何系统权限。
- target 划分：`CaseMonitorCore`（库：口径、收敛、闸门、菜单方案）/ `CaseMonitor`
  （可执行：壳 + composition root，需要框架或系统权限的 adapter 都在这：通知、
  Wi-Fi、认证、热键）。依赖方向只有 壳 → Core，Core 不 import AppKit/CoreWLAN/Carbon。
  唯一的例外是 `POSIXFolderLock`（`stat`/`chmod`，只要 Darwin）：它跟 `FolderLock`
  这个 seam 和 `FolderEntry`/`LockTarget` 这些领域类型贴在一起才划算。
- 框架链接由 SwiftPM 的 target 自动处理，不再手写 `-framework`；
  新增系统框架时在壳那个 target 里 `import` 就行。
- 本机只有 Command Line Tools，没有 Xcode：XCTest 不可用，测试用 swift-testing
  （`@Suite` / `@Test` / `#expect`）。`swift test` 偶发
  `plugin for module 'TestingMacros' not found`（增量编译几乎必中），
  `rm -rf .build` 重跑即可 —— `./test.sh` 已经重试到 3 次。细节见 ADR-0003。

## App Data 保护（WPS 备份目录）

`~/Library/Containers/<App>/Data/...` 受 TCC `SystemPolicyAppData` 保护：`stat` 可读，`chmod` 返回 `EPERM`。锁定这类目录必须给本 App「完全磁盘访问权限」，改权限位无效。

TCC 会把授权钉在签名身份上：ad-hoc 签名每次重编都会变，授权随之失效。`build.sh` 默认使用登录钥匙串里的本地自签名证书「CaseMonitor Signing」（DR = `certificate leaf`，跨重编稳定）；证书不存在时回退 ad-hoc 并提示。换机器需要重新生成这张证书，或在系统设置里重新授权。

---

## 菜单栏 App 架构选型

| 方式 | 编译 | 菜单外观控制 | 适用场景 |
|------|------|-------------|----------|
| SwiftUI MenuBarExtra | 快（需 `-parse-as-library`） | 弱，无法精确控制 | 简单菜单栏，无需快捷键标注 |
| AppKit NSStatusItem + NSMenu | 快 | 强，完全原生 | 需要 Fn 键、复杂布局时 |
| SwiftUI `@main` + 空 `Settings { }` 场景当入口 | 快 | 强（菜单仍是 AppKit） | ❌ 别用：启动后屏幕上停一个空窗口，要手动关（2026-12-09 macOS 27.2 现场遇到） |

本项目现在用 **纯 AppKit 入口**：`Sources/CaseMonitor/main.swift` 里
`NSApplication.shared` + `delegate` + `setActivationPolicy(.accessory)` + `run()`，SwiftUI 完全不参与。
`Info.plist` 的 `LSUIElement` 保留（LaunchServices 那侧）；`.accessory` 是运行期那侧，两处都要有。
复现提示：在 /tmp 造一个同构的 `Settings { }` 壳起不来回窗口（`NSApplication.shared.windows`
在 t0/t2 都是 0，`open`、裸二进制、缺 `CFBundleExecutable` 的 plist 都试了），所以这个空窗口
没法在原型里复现；判据换静态的——产物不链 `SwiftUI.framework`、没有 `$s7SwiftUI3AppP` 符号，
启动路径上开窗代码归零（唯一还能开窗的是 `Notices.showAlert` 的 NSAlert 兜底，只在有事件时跑）。

---

## 架构入口（2026-12 重构后）

词汇表在 `GLOSSARY.md`，决策记录在 `docs/adr/`（0001 两口径、0002 事件不是副作用、
0003 只有 CLT 的工具链）。改锁逻辑前先读这两处，别在调用处再写一遍谓词。

| 位置 | 是什么 | 别在外面重述 |
|------|--------|-------------|
| `Sources/CaseMonitorCore/LockPolicy.swift` | 权限口径：`isReadable` / `matches` / `needsWrite` / `aggregate` / `needsPermissionGrant` | 任何 `0o500`、`0o700` 的字面量比较 |
| `Sources/CaseMonitorCore/FolderLock.swift` | seam：`probe()` / `converge(to:)`；生产 adapter `POSIXFolderLock`（stat + chmod） | 第二处 `stat` 或 `chmod` |
| `Sources/CaseMonitorCore/UnlockGate.swift` | seam：解锁闸门，返回 `UnlockDecision`；Wi-Fi 与认证是注入的 | 在状态里直接写 `LAContext` / `CWWiFiClient` |
| `Sources/CaseMonitorCore/MenuPresentation.swift` | 纯函数：状态 → `MenuPlan`（文案 + SF Symbol）；`MenuPlan` 相等就不重建菜单 | 菜单文案、图标名、`uiSignature` 式的比较 |
| `Sources/CaseMonitorCore/Model.swift` | `AppState`：目标态 + 记录 + 记账；动作返回 `[LockEvent]`；唯一节拍 `sync()` | 自己弹通知、自己排「读盘→收敛→刷新」的顺序 |
| `Sources/CaseMonitor/main.swift` | 入口：`NSApplication` + `.accessory`，没有任何 SwiftUI 场景 | 别再加 `@main` 或任何 Scene —— 场景就是那个空窗口的来源 |
| `Sources/CaseMonitor/AppShell.swift` | 壳 / composition root：状态栏、菜单、计时器、Wi-Fi 事件、四个触发点一律 `state.sync()` | — |
| `Sources/CaseMonitor/{Notices,SystemPorts,HotKey}.swift` | 系统侧 adapter：通知、Wi-Fi/LAContext、Carbon 热键 | — |

四条改动守则：

1. 「显示」与「动手」是两个问题，各自一处定义（ADR-0001）。
2. 状态动作返回 `LockEvent`，提醒只在壳里发生；去重按原因不按次数（ADR-0002）。
3. 新触发点（快捷键、通知、外部回调）只调 `state.sync()`，不要自己拼中间步骤。
4. 新系统 API 一律放进壳的 adapter，Core 保持可以不起 App 就测（ADR-0003）。
