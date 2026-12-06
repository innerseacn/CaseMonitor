import Foundation
import Testing

@testable import CaseMonitorCore

/// 只靠假端口组装出来的 AppState：不碰文件系统、不抓通知中心、不弹认证框
private final class Harness {
    let lock: FakeLock
    let wifi: FakeWiFi
    let auth: FakeAuthentication
    let state: AppState
    private(set) var changes = 0
    /// toggle 一路发出来的事件，测试照实断言
    private(set) var events: [LockEvent] = []

    init(wifiOn: Bool = false,
         modes: [String: mode_t] = ["/fake/case": 0o000, "/fake/wps": 0o000],
         refusing: Set<String> = []) {
        lock = FakeLock(specs: twoSpecs, modes: modes, refusing: refusing)
        wifi = FakeWiFi(isOn: wifiOn)
        auth = FakeAuthentication()
        state = AppState(lock: lock, wifi: wifi, authentication: auth)
        state.didChange = { [weak self] events in
            self?.changes += 1
            self?.events.append(contentsOf: events)
        }
    }
}

@Suite("Unlock Gate")
struct UnlockGateTests {
    @Test("门槛的答案带原因：Wi-Fi 开着就不问认证")
    func wifiRejectsBeforeAnyPrompt() {
        let gate = UnlockGate(wifi: FakeWiFi(isOn: true), authentication: FakeAuthentication())
        var decision: UnlockDecision?
        gate.request(reason: "解锁文件夹需要授权") { decision = $0 }

        #expect(decision == .wifiOn)
    }

    @Test("Wi-Fi 开着时不弹认证框，也不解任何目录")
    func wifiBlocksUnlockWithoutAuth() {
        let h = Harness(wifiOn: true)

        h.state.toggle()

        #expect(h.auth.requests.isEmpty)
        #expect(h.state.target == .locked)
        #expect(h.events == [.wifiBlocked])
        #expect(h.lock.attempts.filter { $0.target == .unlocked }.isEmpty, "被拒时只补锁，不解锁")
        #expect(MenuPresentation.plan(for: h.state).toggle.title == "解锁")
    }

    @Test("过了门槛才推 .unlocked，而且只问一次认证")
    func grantedUnlocksOnceAsked() {
        let h = Harness()

        h.state.toggle()

        #expect(h.auth.requests == ["解锁文件夹需要授权"])
        #expect(h.state.target == .unlocked)
        #expect(h.lock.modes["/fake/case"] == 0o700)
        #expect(MenuPresentation.statusText(for: h.state.folders[0], target: h.state.target) == "case：可读")
    }

    @Test("认证期间 Wi-Fi 刚开：过期的 yes 不算数")
    func staleGrantIsRefused() {
        let h = Harness()
        h.auth.answer = {
            h.wifi.isOn = true
            return true
        }

        h.state.toggle()

        #expect(h.state.target == .locked)
        #expect(h.lock.attempts.filter { $0.target == .unlocked }.isEmpty)
        #expect(h.events == [.wifiBlocked])
    }

    @Test("认证失败：目标态不动，一次 chmod 都不做")
    func denialDoesNothing() {
        let h = Harness()
        h.auth.answer = { false }

        h.state.toggle()

        #expect(h.state.target == .locked)
        #expect(h.lock.attempts.isEmpty)
        #expect(h.events.isEmpty)
        #expect(h.changes == 2, "预收敛和认证失败各刷新一次")
    }

    @Test("一次只跑一个请求，不排队")
    func requestsDoNotQueue() {
        let h = Harness()
        h.auth.autoAnswers = false

        h.state.toggle()
        h.state.toggle()

        #expect(h.auth.requests.count == 1)
        #expect(h.state.target == .locked)

        h.auth.answerPending()
        #expect(h.state.target == .unlocked)
    }

    @Test("授权通过但一个目录都没读开：目标态退回锁定")
    func targetRollsBackWhenNothingReadable() {
        let h = Harness(refusing: ["/fake/case", "/fake/wps"])

        h.state.toggle()

        #expect(h.state.target == .locked)
        #expect(h.state.needsPermissionGrant)
        #expect(h.state.folders[0].error == "系统拒绝修改，需要「完全磁盘访问权限」")
        #expect(MenuPresentation.plan(for: h.state).toggle.title == "解锁")
    }

    @Test("锁定方向不问门槛：按下就锁")
    func lockingSkipsTheGate() {
        let h = Harness(modes: ["/fake/case": 0o700, "/fake/wps": 0o700])

        h.state.toggle()
        #expect(h.state.target == .unlocked)

        h.state.toggle()

        #expect(h.state.target == .locked)
        #expect(h.lock.modes["/fake/case"] == 0o000)
        #expect(h.auth.requests.count == 1, "第二次是锁，不该再问认证")
    }

    @Test("Wi-Fi 一开：目标态自动转锁定；关掉不会自动解锁")
    func wifiOnlyLocks() {
        let h = Harness()

        h.state.toggle()
        #expect(h.state.target == .unlocked)

        h.wifi.isOn = true
        h.state.convergeAutomatically()

        #expect(h.state.target == .locked)
        #expect(h.lock.modes["/fake/case"] == 0o000)

        h.wifi.isOn = false
        h.state.convergeAutomatically()
        #expect(h.state.target == .locked, "只锁不解锁")
    }
}
