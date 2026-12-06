import Foundation

// MARK: - 可渲染结构

/// 菜单里的一行：文案 + SF Symbol 名，壳只管渲染
public struct MenuRow: Equatable {
    public let title: String
    public let symbol: String

    public init(title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }
}

/// 状态栏图标 + 整张菜单的内容：领域状态一次翻成可渲染的东西。
/// 两个 MenuPlan 相等就等于界面不用动 —— 这就是过去那串 uiSignature 字符串。
public struct MenuPlan: Equatable {
    /// 状态栏图标
    public let statusSymbol: String
    /// 「解锁 / 锁定」那一行
    public let toggle: MenuRow
    /// 每个目录一行，顺序即菜单顺序
    public let folders: [MenuRow]
    /// 「打开完全磁盘访问权限设置」那一行；不需要授权时没有这行
    public let grantRow: MenuRow?

    public init(statusSymbol: String, toggle: MenuRow, folders: [MenuRow], grantRow: MenuRow?) {
        self.statusSymbol = statusSymbol
        self.toggle = toggle
        self.folders = folders
        self.grantRow = grantRow
    }
}

/// 菜单呈现（Menu Presentation）：领域状态 → 可渲染结构。
/// 措辞与图标只有这里知道，改文案不用碰状态，也不用碰 AppKit。
public enum MenuPresentation {
    public static func plan(for state: AppState) -> MenuPlan {
        plan(target: state.target, folders: state.folders, aggregate: state.aggregate)
    }

    public static func plan(target: LockTarget,
                            folders: [FolderEntry],
                            aggregate: AggregateState) -> MenuPlan {
        let toggle = MenuRow(title: target == .locked ? "解锁" : "锁定",
                             symbol: target == .locked ? "lock.open" : "lock")
        let rows = folders.map {
            MenuRow(title: statusText(for: $0, target: target), symbol: symbol(for: $0))
        }
        let grant = LockPolicy.needsPermissionGrant(folders)
            ? MenuRow(title: "打开「完全磁盘访问权限」设置…", symbol: "gearshape")
            : nil
        return MenuPlan(statusSymbol: symbol(for: aggregate), toggle: toggle, folders: rows, grantRow: grant)
    }

    /// 状态栏图标：一眼看出整体有没有落在目标态上
    public static func symbol(for aggregate: AggregateState) -> String {
        switch aggregate {
        case .locked: return "lock.fill"
        case .unlocked: return "lock.open"
        case .degraded: return "lock.badge.xmark"
        }
    }

    /// 目录那一行的文案：说清「期望 vs 现实」，四种错位各有说法
    public static func statusText(for entry: FolderEntry, target: LockTarget) -> String {
        guard entry.exists else { return "\(entry.label)：目录不存在" }
        if let error = entry.error { return "\(entry.label)：\(error)" }
        let readable = LockPolicy.isReadable(entry)
        switch (target, readable) {
        case (.locked, false): return "\(entry.label)：已锁定"
        case (.locked, true): return "\(entry.label)：可读（待锁定）"
        case (.unlocked, false): return "\(entry.label)：已锁定（外部改动）"
        case (.unlocked, true): return "\(entry.label)：可读"
        }
    }

    /// 目录那一行的图标：出过问题的目录用三角警示，其余按能不能读
    public static func symbol(for entry: FolderEntry) -> String {
        guard entry.exists, entry.error == nil else { return "exclamationmark.triangle" }
        return LockPolicy.isReadable(entry) ? "lock.open" : "lock.fill"
    }
}
