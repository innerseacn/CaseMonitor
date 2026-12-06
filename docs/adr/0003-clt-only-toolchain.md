# ADR-0003：只有 Command Line Tools 的工具链，测试走 swift-testing

日期：2026-12-06
状态：已接受

## 背景

开发机上没有 Xcode.app，只有 `/Library/Developer/CommandLineTools`：

- `xcrun --find xctest` → `unable to find utility "xctest"`；`swift test` 报
  `unable to resolve module dependency: 'XCTest'`。XCTest 不可用。
- swift-testing 可用：`Testing.framework` 在
  `/Library/Developer/CommandLineTools/Library/Developer/Frameworks`，宏插件在
  `/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib`。
- 但插件加载偶发失败：`external macro implementation type
  'TestingMacros.TestDeclarationMacro' could not be found for macro 'Test';
  plugin for module 'TestingMacros' not found`。增量编译几乎必中；全新编译也会
  偶发（同一条命令连跑两次，一次中一次不中）—— 是插件加载竞态，不是代码问题。
- `platforms: [.macOS(.v13)]` 会撞链接告警
  （`building for macOS-13.0, but linking with dylib
  '@rpath/Testing.framework/Versions/A/Testing' which was built for newer version 14.0`）。
- 另外签名不能动：TCC 把「完全磁盘访问权限」钉在签名身份上，ad-hoc 每次重编都失效
  （见 AGENTS.md「App Data 保护」）。SwiftPM 产物本身不带身份，必须整包 `codesign`。

## 决策

- 用 SwiftPM 多 target：`CaseMonitorCore`（库，纯逻辑 + seam）、`CaseMonitor`
  （可执行，壳 / composition root）、`CaseMonitorCoreTests`。
  `swiftLanguageModes: [.v5]` —— Carbon 的 C 回调 + `Unmanaged` 在 Swift 6 严格
  并发下噪音很大，收益不划算。`Package.swift` 里 `targets:` 必须写在
  `swiftLanguageModes:` 之前，否则报
  `argument 'targets' must precede argument 'swiftLanguageModes'`。
- `platforms: [.macOS(.v14)]`。
- 测试一律 swift-testing（`import Testing` / `@Suite` / `@Test` / `#expect`），
  不引 XCTest。
- `./test.sh` 负责重试：最多 3 次，每次失败且输出含
  `plugin for module 'TestingMacros' not found` 就 `rm -rf .build` 再跑
  （只重试一次不够，实测第二次也可能中招）。
- `./build.sh` 保留原样的发布步骤：`swift build -c release` → 拷可执行进
  `.app` → 拷 `Info.plist` → 整包 `codesign --sign "CaseMonitor Signing"
  --identifier com.user.casemonitor`（证书不在就退回 ad-hoc 并告警）→
  `codesign --verify --strict`。`Info.plist` 必须在签名之前拷进去。

## 后果

- 「Core 能在不启动 App、不要任何系统权限的情况下测」是这次重构的前提：
  29 例全部走替身（`FakeLock` / `FakeWiFi` / `FakeAuthentication`）。
- 启动冒烟测试只能证明「起来了没崩」：从 shell 直接跑
  `CaseMonitor.app/Contents/MacOS/CaseMonitor` 不会走到
  `applicationDidFinishLaunching`（没有 WindowServer 会话，日志里什么都没有）。
  收敛行为必须靠 Core 的测试或手测。
- 不要在用户机器上随手多开一个实例：它起步 `target == .locked`，
  一次 `converge` 就会真的 chmod 用户那些目录。
- `security find-identity -v -p codesigning` 显示 0 个有效身份，但按名字签名仍然
  成功（证书在 `login.keychain-db`）—— 别因为这个以为身份丢了。
