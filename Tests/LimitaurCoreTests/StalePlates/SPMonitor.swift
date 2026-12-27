import Foundation
import Testing
import LimitaurCore

@Suite struct SPMonitor {
    @Test func SPMissingProof() {
        let wall = TFClock.wallOrigin
        let metrics = [UsageMetric(id: "gone", label: "Gone", usedPercent: 80, resetsAt: wall),
                       UsageMetric(id: "valid", label: "Valid", usedPercent: 10)]
        let snapshot = UsageSnapshot(providerID: "codex", accountID: "a", accountLabel: "A", fetchedAt: wall, metrics: metrics)
        for generation in [nil, 1] as [Int?] {
            let row = ProfileDisplay(profile: tfProfile(), snapshot: snapshot, health: .partial, message: nil,
                                     fetchedAge: 500, freshnessDeadline: 90, snapshotGeneration: generation)
            let display = MonitorDisplay(profiles: [row], candidates: [], revision: 3, nextDisplayDeadline: nil)
            var seen: [Int: SnapshotExpirations] = [:]
            let state = projectDisplay(display, count: 2, wallNow: wall, monotonicNow: 500, observations: &seen)
            #expect(state.selected.map(\.metric.id) == ["valid"])
            #expect(state.staleSelected == [false] && state.nextTransition == nil)
        }
    }
    @Test func SPFailureMatrix() async throws {
        for status in [0, 503, 401, 429, 200] {
            let rig = TFRig()
            try await rig.start()
            let original = await rig.monitor.display()
            if status != 200 {
                try await rig.reply(at: 45, status == 0 ? nil : tfResponse(status, retry: "3600"))
            }
            var seen: [Int: SnapshotExpirations] = [:]
            let early = await rig.display(at: 89)
            let live = await rig.display(at: 200)
            let state = rig.project(live, at: 200, observations: &seen)
            let expected: [Int: Health] = [0: .failed, 503: .unavailable, 401: .unauthenticated, 429: .throttled, 200: .stale]
            #expect(state.profiles.first?.health == expected[status])
            #expect(state.profiles.first?.message == live.profiles.first?.message)
            #expect(state.revision == live.revision && state.count == 3 && state.providerWarning)
            #expect(state.unavailableProviders == ["codex"])
            #expect(live.candidates.count == (status == 429 ? 1 : 0))
            #expect(state.staleSelected == (status == 401 ? [] : [true]))
            #expect(state.signInProviders.isEmpty == (status != 401))
            if status == 401 {
                #expect(rig.project(early, at: 89, observations: &seen).selected == original.selected)
            } else {
                #expect(state.selected == original.selected)
                #expect(state.statusTooltip.contains("(cached)"))
            }
            let late = await rig.display(at: 10_000)
            #expect(late.candidates.isEmpty)
            let old = rig.project(late, at: 10_000, observations: &seen)
            #expect(old.selected == (status == 401 ? [] : original.selected))
            #expect(old.staleSelected == state.staleSelected)
            if status == 200 {
                #expect(rig.project(original, at: 10_000, observations: &seen).selected == old.selected)
            }
            await rig.close()
        }
    }

    @Test func SPAliasesAndRecovery() async throws {
        let rig = TFRig()
        try await rig.start([tfProfile("a"), tfProfile("b")])
        try await rig.reply(at: 45, tfResponse(429, retry: "3600"))
        var seen: [Int: SnapshotExpirations] = [:]
        let live = await rig.display(at: 361)
        #expect(live.profiles.filter { $0.aliasOf != nil }.count == 1)
        let old = rig.project(live, at: 361, observations: &seen)
        #expect(old.staleSelected == [true] && old.selected.count == 1)
        try await rig.reply(at: 3650, index: 2, tfSuccess(14))
        let new = rig.project(await rig.monitor.display(), at: 3650, observations: &seen)
        #expect(new.selected.map(\.metric.usedPercent) == [14])
        #expect(new.staleSelected == [false] && new.nextTransition == TFClock.origin + 3850)
        await rig.close()
    }

    @Test func SPTwoAccounts() async throws {
        let second = String(decoding: tfToken("two"), as: UTF8.self).replacingOccurrences(of: "shared", with: "other")
        let rig = TFRig(sources: ["/tf/one": tfToken(), "/tf/two": Data(second.utf8)])
        await rig.monitor.setProfiles([tfProfile(), tfProfile("two", path: "/tf/two")])
        try #require(await rig.transport.wait(2))
        await rig.transport.answer(0, tfSuccess(95))
        await rig.transport.answer(1, tfSuccess(45))
        try #require(await rig.monitor.settle())
        let live = await rig.display(at: 201)
        var seen: [Int: SnapshotExpirations] = [:]
        let result = rig.project(live, at: 201, observations: &seen)
        #expect(Set(result.selected.map(\.accountID)).count == 2)
        #expect(result.staleSelected == [true, true])
        #expect(result.unavailableProviders == ["codex"])
        await rig.close()
    }

    @Test func SPResetLatchAndBudget() {
        let wall = TFClock.wallOrigin
        let metrics = [UsageMetric(id: "week", label: "Week", usedPercent: 90, resetsAt: wall.addingTimeInterval(220), windowDuration: 400),
                       UsageMetric(id: "zero", label: "Zero", usedPercent: 0),
                       UsageMetric(id: "unknown", label: "Unknown", usedPercent: nil)]
        let snapshot = UsageSnapshot(providerID: "codex", accountID: "a", accountLabel: "A", fetchedAt: wall, metrics: metrics)
        let row = ProfileDisplay(profile: tfProfile(), snapshot: snapshot, health: .failed, message: nil,
                                 fetchedAge: 0, freshnessDeadline: 90, snapshotGeneration: 1, fetchedInstant: 0)
        let value = MonitorDisplay(profiles: [row], candidates: [], revision: 1, nextDisplayDeadline: nil)
        let config = SharedBudgetConfig(enabled: true, amount: 100, currency: "USD", members: ["claude"], resetDay: .day(1))
        let budget = SharedBudgetState(config: config, members: [], total: 50, usedPercent: 50,
                                       resetsAt: wall.addingTimeInterval(215), freshnessDeadline: 300, warning: nil)
        var seen: [Int: SnapshotExpirations] = [:]
        func state(_ age: Double, _ offset: Double) -> PresentationState {
            projectDisplay(value, count: 3, wallNow: wall.addingTimeInterval(offset), monotonicNow: age,
                           observations: &seen, budget: budget)
        }
        let first = state(210, 210)
        #expect(first.selected.map(\.metric.usedPercent) == [90, 50, 0])
        #expect(first.staleSelected == [true, false, true])
        #expect(first.resetElapsedFractions == [0.975, 1 - 5.0 / budget.resetsAt.timeIntervalSince(config.resetDay.periodStart(containing: wall)), nil])
        #expect(first.nextTransition == 215)
        #expect(state(215, 215).nextTransition == 220)
        #expect(state(220, 220).selected.map(\.metric.id) == ["zero"])
        #expect(state(301, 0).selected.map(\.metric.id) == ["zero"])
    }
}
