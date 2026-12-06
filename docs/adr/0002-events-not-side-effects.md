# ADR-0002：状态只返回事件，提醒是壳里的事

日期：2026-12-06
状态：已接受

## 背景

原来 `AppState` 自己弹通知：`changeMode` 里直接 `notify(title:body:)`，
`UNUserNotificationCenter.current()` 在 Core 里自建，失败还会退回 `NSAlert`。
后果：

- 测失败路径（EPERM）就得让测试进程拿到通知中心、甚至弹一个模态框；
- 去重规则有两条且互相看不见：`changeMode` 的 `isFirstFailure`（只提第一次）、
  `reloadFromDisk` 里「恢复正常」的再判一次；
- 谁触发谁收不到：定时器与 Wi-Fi 事件走的那条路（旧的 `syncNow`）自己没调提醒，
  于是同一次 EPERM 在按 F12 时报、在定时器轮询时不报。

## 决策

- Core 里的状态动作返回 `[LockEvent]`（`.failed(label:reason:)` /
  `.restored(label:)` / `.wifiBlocked`），不产生任何 UI 副作用；
  `AppState.didChange: (([LockEvent]) -> Void)?` 是唯一出口。
- 去重只有一条规则，落在写错误的那一处：
  `setError(at:to:)` —— 原因不变 ⇒ 不发事件；原因变了 ⇒ 再发一次；
  清掉 ⇒ `.restored`。**按原因去重，不按次数。**
- 提醒的实现（系统通知 / NSAlert 回退）搬到壳：`Sources/CaseMonitor/Notices.swift`。
  Core 里不再有 `NoticeDelivery` 之类的接口 —— 目前只有壳这一个消费者，
  不值得为它开 seam（一个 adapter 只是假想的 seam）。

## 后果

- 「换了个失败方式就要再提醒一次」是有意改变旧行为：以前 `isFirstFailure`
  会把后续不同类型的失败一起咽掉。
- 提醒要不要发，由「谁触发」决定不了：`sync()` 把事件一路带出来，
  定时器、Wi-Fi、启动、F12 都同样能报。
- 测试断言返回值即可：`#expect(emitted == [.failed(label: "case", reason: "系统拒绝修改，需要「完全磁盘访问权限」")])`。
- 如果将来出现第二个消费者（比如菜单栏里内嵌一条提示），那时再把 `LockEvent`
  的分发做成 seam，而不是现在。
