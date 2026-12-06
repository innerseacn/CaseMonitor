import CaseMonitorCore
import Testing

struct SmokeTests {
    @Test func readMaskDefinesUnlocked() {
        var entry = FolderEntry(path: "/tmp/does-not-matter", label: "case")
        entry.exists = true
        entry.mode = 0o500
        #expect(entry.isUnlocked, "r+x 足够算可读")
        entry.mode = 0o600
        #expect(entry.isLocked, "缺执行位不可进入，算锁住")
        entry.exists = false
        #expect(!entry.isLocked)
    }
}
