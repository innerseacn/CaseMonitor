import CaseMonitorCore
import Foundation
import Testing

/// 构造一个「观测」：只填 LockPolicy 关心的字段，不碰磁盘
private func observation(_ mode: mode_t, exists: Bool = true, error: String? = nil) -> FolderEntry {
    var entry = FolderEntry(path: "/reserved-for-tests", label: "case")
    entry.exists = exists
    entry.mode = mode
    entry.error = error
    return entry
}

@Suite struct LockPolicyTests {
    @Test func accessMaskDecidesReadability() {
        #expect(LockPolicy.isReadable(observation(0o040500)), "r+x 就够，WPS 那种 0o500 也算可读")
        #expect(!LockPolicy.isReadable(observation(0o040600)), "缺执行位 cd 不进去，算锁住")
        #expect(!LockPolicy.isReadable(observation(0o040000)))
    }

    @Test func statModeKeepsFileTypeBitsOutOfTheComparison() {
        // stat() 给的是 0o040700 这种带 S_IFDIR 的值，直接和 0o700 比会永远不相等
        #expect(LockPolicy.permissions(of: observation(0o040700)) == LockPolicy.unlockedPermissions)
        #expect(!LockPolicy.needsWrite(observation(0o040700), .unlocked), "已经到位就不要再 chmod 一次")
    }

    @Test func missingFolderNeedsNoAction() {
        let gone = observation(0o040700, exists: false)
        #expect(!LockPolicy.isReadable(gone))
        #expect(!LockPolicy.matches(gone, .locked))
        #expect(!LockPolicy.matches(gone, .unlocked))
        #expect(!LockPolicy.needsWrite(gone, .locked))
    }

    @Test func displayAndActionAskDifferentQuestions() {
        let weird = observation(0o040600)
        #expect(LockPolicy.matches(weird, .locked), "显示上已经算锁住")
        #expect(LockPolicy.needsWrite(weird, .locked), "但权限位不是 0o000，要补一次写把它收成规范值")
        #expect(!LockPolicy.matches(weird, .unlocked))
    }

    @Test func unlockActionRepairsDriftedPermissions() {
        #expect(LockPolicy.needsWrite(observation(0o040500), .unlocked), "只读没有写位，解锁要补成 0o700")
        #expect(!LockPolicy.needsWrite(observation(0o040000), .locked))
    }

    @Test func aggregateCollapsesObservationsIntoOneState() {
        #expect(LockPolicy.aggregate([]) == .degraded, "没有目录就没法说它是锁着的")
        #expect(LockPolicy.aggregate([observation(0o040000), observation(0o040600)]) == .locked)
        #expect(LockPolicy.aggregate([observation(0o040700), observation(0o040500)]) == .unlocked)
        #expect(LockPolicy.aggregate([observation(0o040700), observation(0o040000)]) == .degraded)
        #expect(LockPolicy.aggregate([observation(0o040000), observation(0o040700, error: "chmod 失败")]) == .degraded,
                "失败过的目录不能算成已锁定")
        #expect(LockPolicy.aggregate([observation(0o040700, exists: false), observation(0o040000)]) == .locked,
                "不存在的目录不参与汇总")
    }
}
