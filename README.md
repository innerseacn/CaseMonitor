<div align="center">
  <img src="docs/banner.svg" alt="CaseMonitor — 按一下 F12，锁住你的私人文件夹" width="100%">

  <p>
    <a href="#-功能">功能</a> ·
    <a href="#-快速开始">快速开始</a> ·
    <a href="#-使用">使用</a> ·
    <a href="#-工作原理">工作原理</a> ·
    <a href="#-项目结构">项目结构</a> ·
    <a href="#-开发">开发</a>
  </p>

  [![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](#)
  [![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](#)
  [![Tests](https://img.shields.io/badge/tests-32%20passed-2EA043)](#-开发)
  [![Dependencies](https://img.shields.io/badge/dependencies-0-2EA043)](#)
  [![UI](https://img.shields.io/badge/UI-AppKit%20%2B%20SwiftUI-8B5CF6)](#)
</div>

> **CaseMonitor 是一个 macOS 菜单栏小工具：把几个私人文件夹在「锁死」和「可读」之间切换。**
> 离开座位前按一下 **F12**，文件夹权限变成 `000`；回来后关闭 Wi-Fi、通过 Touch ID，再按一下 F12 打开。

它不加密文件，只做一件事：**让文件夹在你不想被读的时候真的读不了。** 适合放日记、证件扫描件、还没发出去的项目、备份目录——那些「不需要一直可读」的东西。

---

## ✨ 功能

| | |
|---|---|
| 🔒 **一键锁目录** | 在 `chmod 000` 与 `chmod 700` 之间切换。锁定后连 `cd` 都进不去。 |
| ⌨️ **F12 全局热键** | Carbon 注册的系统级热键，任何 App 前台都能按。菜单里也原生标注 F12。 |
| 📶 **Wi-Fi 门禁** | Wi-Fi 开着时拒绝解锁；一旦 Wi-Fi 打开，已经解锁的目录会自动重新锁上。 |
| 🪪 **本机认证** | 解锁必须通过 Touch ID / 登录密码（`LAContext.deviceOwnerAuthentication`），认证请求不排队、不叠加。 |
| 🗂 **完全磁盘访问权限引导** | 被 macOS 的 App Data 保护拒绝（`EPERM`）时，菜单里直接出现「打开设置」入口。 |
| 🔔 **按原因去重的通知** | 同一个失败原因只提醒一次；原因变了会再提醒；恢复正常会告诉你。 |
| 📊 **状态一眼可见** | 状态栏图标汇总所有目录：`lock.fill` / `lock.open` / `lock.badge.xmark`。 |
| 🧪 **核心逻辑零权限测试** | 29 个测试全部走替身，不启动 App、不需要任何系统权限。 |
| 📦 **零第三方依赖** | 只有 SwiftPM、AppKit、CoreWLAN、LocalAuthentication、Carbon。 |

## 🚀 快速开始

**要求：** macOS 14+、Command Line Tools（不需要 Xcode）。

```bash
git clone https://github.com/innerseacn/CaseMonitor.git
cd CaseMonitor
./build.sh
open CaseMonitor.app
```

`build.sh` 会编译 release、组装 `CaseMonitor.app`、整包签名（默认使用本地证书 `CaseMonitor Signing`，找不到时回退 ad-hoc 并告警），最后用 `codesign --verify` 校验。

首次运行做两件事：

1. **改你要盯的目录。** 默认盯 `~/case`、WPS 备份目录，和 `~/Pictures`（菜单里叫「照片」），在
   [`Sources/CaseMonitorCore/Model.swift`](Sources/CaseMonitorCore/Model.swift) 的 `defaultSpecs` 里增删：

   ```swift
   public static let defaultSpecs: [FolderSpec] = [
       FolderSpec(path: "/Users/you/private", label: "private"),
   ]
   ```

2. **需要的话授予「完全磁盘访问权限」。** 像 WPS 备份这种
   `~/Library/Containers/...` 目录受 TCC 的 App Data 保护，只改权限位会被 `EPERM` 拒绝。
   到 **系统设置 → 隐私与安全性 → 完全磁盘访问权限** 里添加 `CaseMonitor.app`；
   用稳定的签名身份可以避免每次重编都要重新授权。

完成。它会安静地待在你的菜单栏里。

## 🎛 使用

| 操作 | 结果 |
|---|---|
| 按 **F12** 或点菜单「解锁」 | 先检查 Wi-Fi，再请求 Touch ID / 登录密码，通过后把所有目录改成 `700` |
| 按 **F12** 或点菜单「锁定」 | 立刻把所有目录改成 `000`，不问认证 |
| 打开 Wi-Fi | 已解锁的目录自动重新锁定，目标态回到「锁定」 |
| Wi-Fi 开着时按解锁 | 不弹认证框，直接通知「请先关闭 Wi-Fi」 |
| 目录被系统拒绝 | 菜单出现「打开『完全磁盘访问权限』设置…」 |
| 目录被外部改动 | 5 秒轮询 + Wi-Fi 事件会重新收敛；菜单显示「权限被外部改动（现在可读／不可读／权限位 0600）」并发一条通知，补锁成功后再发「已恢复正常」。`0o600` 这种显示上「已锁定」、owner 却能读写的也算被改动。启动时本来就开着的目录不提（`init` 与第一次 `sync()` 都不提） |

菜单长这样：

```text
🔓 解锁                                    F12
🔒 case：已锁定
🔒 WPS 备份：已锁定
🔒 照片：已锁定
─────────────────────────────────────────────
✖  退出                                    ⌘Q
```

> [!NOTE]
> 「Wi-Fi 开着不给解锁」是刻意的策略，不是实现细节：避免在投屏、远程桌面、视频会议共享屏幕时，
> 当着别人的面把私人文件夹打开。

## ⚙️ 工作原理

CaseMonitor 把「**用户想要的世界**」（`target`）和「**磁盘上实际是什么**」（`probe`）分开：

- 每次 `sync()` 都是同一套节拍：**读盘 → 自动收敛到目标态 → 发出事件**。
  定时器、Wi-Fi 变化、启动、F12 都只调这一个入口。
- 自动收敛**只会锁、不会解锁**。解锁必须经过 `UnlockGate`：Wi-Fi 检查 + 本机认证。
- 状态动作只返回 `[LockEvent]`（`.failed` / `.restored` / `.wifiBlocked`），
  Core 不弹通知；提醒是壳里的事。

```mermaid
flowchart LR
    T["5 秒定时器"] --> S["AppState.sync()"]
    W["Wi-Fi 开关变化"] --> S
    A["启动"] --> S

    S --> P["probe()<br/>stat 读权限"]
    P --> C["converge(.locked)<br/>chmod 000"]
    C --> E["[LockEvent]"]

    F["F12 / 菜单"] -->|想解锁| G{"UnlockGate"}
    G -->|Wi-Fi 开着| B["wifiBlocked"]
    G -->|Touch ID / 密码通过| U["converge(.unlocked)<br/>chmod 700"]
    U --> E

    E --> M["菜单栏刷新"]
    E --> N["系统通知"]
```

### 两套口径，故意不一样

| 问题 | 谓词 | 用途 |
|---|---|---|
| 现在能不能读？ | `isReadable` / `matches`：`(mode & 0o500) == 0o500` | 界面显示 |
| 权限位是否正好是目标态？ | `needsWrite`：`mode & 0o777 != target` | 决定是否 `chmod` |

于是 `0o600` 的目录会显示「已锁定」，但仍然会被补成 `0o000`：没有执行位就 `cd` 不进去，
可读性上算锁住；可权限位并不干净，所以还要动手。这个差异是有意设计，理由见
[ADR-0001](docs/adr/0001-lock-policy-two-questions.md)。

### 值得一读的设计决定

| ADR | 一句话 |
|---|---|
| [0001：显示与动手是两个问题](docs/adr/0001-lock-policy-two-questions.md) | 一个谓词同时回答「能不能读」和「要不要 chmod」，必然有一边错 |
| [0002：状态只返回事件](docs/adr/0002-events-not-side-effects.md) | 提醒只在壳里发生；去重按原因，不按次数 |
| [0003：只有 CLT 的工具链](docs/adr/0003-clt-only-toolchain.md) | 没有 Xcode 也能开发，测试用 swift-testing |

词汇表见 [`GLOSSARY.md`](GLOSSARY.md)，架构约束见 [`AGENTS.md`](AGENTS.md)。

## 📁 项目结构

```text
.
├── Sources/
│   ├── CaseMonitorCore/            # 纯逻辑，不 import AppKit / CoreWLAN / Carbon
│   │   ├── Model.swift             #   AppState：目标态、记录、事件、唯一节拍 sync()
│   │   ├── LockPolicy.swift        #   两套口径：显示可读性 vs 动手权限位
│   │   ├── FolderLock.swift        #   seam：probe / converge + POSIXFolderLock
│   │   ├── UnlockGate.swift        #   解锁闸门：Wi-Fi + 本机认证
│   │   └── MenuPresentation.swift  #   纯函数：状态 → MenuPlan（文案 + SF Symbol）
│   └── CaseMonitor/                # 壳 / composition root
│       ├── AppShell.swift          #   状态栏、菜单、定时器、Wi-Fi 事件
│       ├── HotKey.swift            #   Carbon 全局热键的完整生命周期
│       ├── Notices.swift           #   LockEvent → 系统通知 / NSAlert
│       └── SystemPorts.swift       #   CWWiFiClient、LAContext 适配器
├── Tests/CaseMonitorCoreTests/     # 29 个测试，5 个 suite，全走替身
├── docs/
│   ├── adr/                        # 架构决策记录
│   └── banner.svg
├── build.sh                        # 编译 + 打包 .app + 签名 + 校验
├── test.sh                         # swift test，自带 TestingMacros 重试
├── GLOSSARY.md
└── AGENTS.md
```

依赖方向只有 **壳 → Core**。Core 里没有任何默认 adapter，所以换掉 `stat/chmod`、Wi-Fi、
认证实现时，状态机不用改一行。

## 🛠 开发

```bash
./test.sh    # 跑 Core 测试（不启动 App，不需要系统权限）
./build.sh   # 生成签名好的 CaseMonitor.app
```

测试使用 **swift-testing**（`@Suite` / `@Test` / `#expect`），不依赖 XCTest。本机只有
Command Line Tools 时，`swift test` 偶发报
`plugin for module 'TestingMacros' not found`；`test.sh` 会自动清 `.build` 重试最多 3 次。

想新增一个受管目录、接入新的系统事件、或改动锁策略，先读
[`GLOSSARY.md`](GLOSSARY.md) 和三条 ADR，再动代码。

## ⚠️ 注意事项

- **这不是加密。** 它只改 POSIX 权限位；`root`、以及被授予「完全磁盘访问权限」的进程仍然能读。
  它防的是误触、随手翻看和普通 App，不是有针对性的攻击。
- **启动即锁定。** App 一启动就会向目标态收敛；不要在同一台机器上同时开多个副本。
- **路径是写死的默认值。** 默认盯 `~/case`、WPS 备份、`~/Pictures`；不同的人有自己的「私人文件夹」，请先改 `defaultSpecs`。
- **TCC 认签名身份。** ad-hoc 签名每次重编都变，完全磁盘访问权限需要重新授予；建议保留稳定的本地签名证书。
- **仅供 macOS。** 用到 `chmod`、`CWWiFiClient`、`LAContext`、Carbon 热键，没有跨平台计划。

---

<div align="center">
  <sub>按一下 F12，世界安静了。</sub>
  <br><br>
  如果这个项目对你有用，点个 ⭐️ 吧。
</div>
