# GLOSSARY

CaseMonitor 的领域词汇。代码里的名字就按这套走；架构词汇（module / interface /
depth / seam / adapter / leverage / locality）见 `/codebase-design`，不在这里重述。

## 状态

| 术语 | 代码 | 含义 |
|------|------|------|
| 目标态 target | `LockTarget` (`.locked` / `.unlocked`) | 用户想要的世界。只有按 F12 才会翻。 |
| 观测 observation | `FolderEntry` 的 `exists` / `mode` | 刚从盘上读到的样子，不带判断。 |
| 记录 | `FolderEntry`（观测 + `error` / `permissionDenied`） | 观测合上失败记账之后的当前认识；只有一个类型，别拆。 |
| 可读 readable | `LockPolicy.isReadable` | `(mode & 0o500) == 0o500`。界面说「可读」就是它。 |
| 到位 matches | `LockPolicy.matches(_:_:)` | 观测与目标态一致（存在 且 可读性 == 目标）。 |
| 需要动手 needsWrite | `LockPolicy.needsWrite(_:_:)` | 低三位权限与目标态要求的权限不完全相等。 |
| 汇总态 aggregate | `AggregateState` (`.locked` / `.unlocked` / `.degraded`) | 所有文件夹合成出来的一个状态；菜单栏图标看它。 |

**两口径**：`matches` / `isReadable` 回答「现在能不能读」（显示用），
`needsWrite` 回答「权限位是否完全等于目标」（动手用）。两者故意不同 ——
`0o600` 显示为已锁定，但仍要被补成 `0o000`。理由见 ADR-0001。

## 动作

| 术语 | 代码 | 含义 |
|------|------|------|
| 收敛 converge | `FolderLock.converge(to:)` | 把盘上的东西挪到目标态。幂等：到位的目录不产生动作。 |
| 探测 probe | `FolderLock.probe()` | 只 stat，不改。 |
| 结果 outcome | `LockOutcome` (`.written` / `.refused(errno)` / `.failed(errno)`) | 一次 chmod 的下场。`refused` = 系统拒绝（EPERM，缺完全磁盘访问权限）。 |
| 写入记录 write | `FolderWrite` (path, target, outcome) | 结果带上路牌，回到状态里记账。 |
| 事件 event | `LockEvent` (`.failed` / `.restored` / `.wifiBlocked`) | 值得告诉用户的变化：改不动，或被外部改动。状态只返回它，不自己弹窗。 |
| 漂移 drift | `reloadFromDisk(reportingDrift:)` 记进 `error` 的原因 | 观测与目标态不符，而且不是我们自己动的手。两条口径都要问（ADR-0001）：显示口径不符 —— 两个方向都提；权限位不是目标值 —— `0o600` 那种菜单仍说「已锁定」也算。启动那两次不提：`init` 与第一次 `sync()`。 |
| 提醒 notice | `Notices.deliver(_:)`（壳里） | 把事件变成系统通知或 NSAlert。 |
| 去重 | `AppState.setError(at:to:)` | 唯一一条规则：原因没变就不提醒，原因变了就再提醒，清了就是 `.restored`。按原因去重，不按次数。失败与漂移共用这一条，不另开第二条。 |
| 节拍 sync | `AppState.sync()` | 读盘 → 自动收敛 → 发事件。定时器、Wi-Fi、启动都只调这一个。 |

## 闸门

| 术语 | 代码 | 含义 |
|------|------|------|
| 解锁闸门 unlock gate | `UnlockGate.request(reason:completion:)` | 想解锁先过它。 |
| 判定 decision | `UnlockDecision` (`.granted` / `.wifiOn` / `.notAuthenticated` / `.busy`) | 闸门的话。「Wi-Fi 开着就不给解锁」是策略，不是实现细节。 |
| 忙碌 busy | `.busy` | 认证弹窗还开着；不排队、不叠加。 |

## 呈现

| 术语 | 代码 | 含义 |
|------|------|------|
| 菜单方案 plan | `MenuPlan` / `MenuRow`（title + SF Symbol） | 措辞和图标只在这里出现一次。状态相同 ⇒ 方案相同 ⇒ 不重建菜单。 |
| 申请行 grant row | `MenuPlan.grantRow` | 只在被系统拒绝过（`LockPolicy.needsPermissionGrant`）之后出现。 |

## Seam 一览（谁是 adapter）

| 模块（interface） | 生产 adapter | 替身（测试里） |
|------|------|------|
| `FolderLock`（probe / converge） | `POSIXFolderLock`：stat + chmod | `FakeLock`：内存 mode 表 + refusing / failing 集合 |
| `WiFiStatus` | `SystemWiFiStatus`：CWWiFiClient | `FakeWiFi` |
| `DeviceAuthentication` | `SystemAuthentication`：LAContext | `FakeAuthentication` |
| 呈现 | `MenuPresentation`（纯函数，Core 内） | 直接调 `plan(...)` |
| 提醒 | `Notices`（壳内） | 断言返回的 `[LockEvent]`，不打到系统 |
| 热键 | `HotKey`：Carbon 生命周期 | 无（单 adapter，只有 locality 收益） |

`AppState(lock:wifi:authentication:)` 是 Core 的入口；壳
（`Sources/CaseMonitor/AppShell.swift`）是 composition root，Core 里没有任何默认 adapter。
