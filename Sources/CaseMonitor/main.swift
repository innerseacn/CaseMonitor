import AppKit

// 入口只有 AppKit，没有 SwiftUI 场景。
//
// 之前这里是 `@main struct CaseMonitorApp: App { Settings { } }`：拿一个空的 Settings
// 场景当壳，好让 `@NSApplicationDelegateAdaptor` 有个宿主。代价是启动时会多出一个
// 空窗口停在屏幕上，得手动关——状态栏 App 一个窗口都不该有。
// 现在手动把 NSApplication 起来：没有场景，就没有任何代码能在启动时开窗。
//
// `.accessory` = 不进 Dock、不占 Cmd-Tab；Info.plist 里的 LSUIElement 是 LaunchServices
// 那侧的另一半，两处都要有（直接跑二进制时只有这一行管用）。
let application = NSApplication.shared
// 顶层 let：进程活多久它就活多久（NSApplication.delegate 是 weak）。
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()
