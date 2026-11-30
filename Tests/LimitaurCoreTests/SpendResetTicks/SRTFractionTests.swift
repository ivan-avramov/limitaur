import Foundation
import Testing
@testable import LimitaurCore

private let start = srtUTC(2026, 11, 1), reset = srtUTC(2026, 12, 1)

private func fraction(_ metric: UsageMetric, provider: ProviderID = "cursor", at now: Date) -> Double? {
    resetElapsedFraction(srtRanked(metric, provider: provider), now: now)
}

private let derivedCases: [(Date, Double)] = [
    (srtUTC(2026, 11, 16), 0.5), (srtUTC(2026, 11, 30), 29.0 / 30), (srtUTC(2026, 11, 1), 0.0),
    (srtUTC(2026, 11, 1, 12), 0.5 / 30), (srtUTC(2026, 11, 30, 23, 59, 59), 1.0 - 1.0 / (30.0 * 86_400.0))]

// Acceptance 4: resetElapsedFraction and the monitor projection.
@Suite struct SRTFractionTests {
    @Test("[reproduces] a spend window with start and reset has an elapsed fraction", arguments: derivedCases)
    func derivedFromBoundaries(_ now: Date, _ expected: Double) throws {
        let value = try #require(fraction(srtMetric(reset: reset, start: start), at: now))
        #expect(abs(value - expected) < 1e-9)
    }

    @Test("[reproduces] about 0.9667 on 30 November")
    func nearTheEnd() throws {
        let value = try #require(fraction(srtMetric(reset: reset, start: start), at: srtUTC(2026, 11, 30)))
        #expect(abs(value - 0.9667) < 0.0001)
    }

    @Test("[new] the same fraction for every provider that supplies a start", arguments: ["cursor", "claude", "budget", "codex"] as [ProviderID])
    func providerIndependent(provider: ProviderID) throws {
        let value = try #require(fraction(srtMetric(reset: reset, start: start), provider: provider, at: srtUTC(2026, 11, 16)))
        #expect(abs(value - 0.5) < 1e-9)
    }

    @Test("[new] clock passage moves the fraction while usage stays constant")
    func clockPassage() {
        let metric = srtMetric(reset: reset, start: start)
        let samples = (1...29).compactMap { fraction(metric, at: srtUTC(2026, 11, $0, 6)) }
        #expect(samples.count == 29)
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 < $1 })
        #expect(metric.usedPercent == 40)
    }

    @Test("[preserves] no fraction before the start (clock reversed)", arguments: [
        srtUTC(2026, 10, 20), srtUTC(2026, 10, 31, 23, 59, 59), srtUTC(2026, 1, 1)])
    func clockBeforeStart(now: Date) {
        #expect(fraction(srtMetric(reset: reset, start: start), at: now) == nil)
    }

    @Test("[preserves] no fraction at or after the reset", arguments: [
        srtUTC(2026, 12, 1), srtUTC(2026, 12, 1, 0, 0, 1), srtUTC(2027, 1, 5)])
    func atOrAfterReset(now: Date) {
        #expect(fraction(srtMetric(reset: reset, start: start), at: now) == nil)
    }

    @Test("[preserves] no fraction when the start is not before the reset", arguments: [
        srtUTC(2026, 12, 1), srtUTC(2026, 12, 15), srtUTC(2027, 6, 1)])
    func startNotBeforeReset(badStart: Date) {
        #expect(fraction(srtMetric(reset: reset, start: badStart), at: srtUTC(2026, 11, 16)) == nil)
        #expect(fraction(srtMetric(reset: reset, start: badStart), at: srtUTC(2026, 12, 2)) == nil)
    }

    @Test("[reproduces] a start one second before the reset is a legal one-second window")
    func oneSecondWindow() {
        let metric = srtMetric(reset: reset, start: reset.addingTimeInterval(-1))
        #expect(fraction(metric, at: reset.addingTimeInterval(-0.5)).map { abs($0 - 0.5) < 1e-6 } == true)
        #expect(fraction(metric, at: reset) == nil)
    }

    @Test("[preserves] existing guards still apply with a start")
    func guards() {
        let now = srtUTC(2026, 11, 16)
        #expect(fraction(srtMetric(percent: nil, reset: reset, start: start), at: now) == nil)
        #expect(fraction(srtMetric(reset: reset, start: start, conflict: true), at: now) == nil)
        #expect(fraction(srtMetric(reset: nil, start: start), at: now) == nil)
    }

    @Test("[preserves] a spend metric without a start has no fraction (extra_usage and legacy producers)")
    func noStartNoTick() {
        let now = srtUTC(2026, 11, 16)
        #expect(fraction(srtMetric(reset: reset, start: nil), at: now) == nil)
        #expect(fraction(srtMetric(id: "extra_usage", reset: nil, start: nil), provider: "claude", at: now) == nil)
    }

    @Test("[preserves] windowDuration takes precedence over windowStart")
    func durationPrecedence() throws {
        let now = srtUTC(2026, 11, 28)             // 3 days before the reset
        let both = try #require(fraction(srtMetric(reset: reset, start: start, duration: 10 * 86_400), at: now))
        #expect(abs(both - 0.7) < 1e-9)            // the start alone would give 27/30 = 0.9
        // A duration shorter than the remaining time rejects the metric even though the start would accept it.
        #expect(fraction(srtMetric(reset: reset, start: start, duration: 86_400), at: now) == nil)
    }

    @Test("[preserves] windowDuration decides even when the start is invalid")
    func durationWinsOverInvalidStart() throws {
        let value = try #require(fraction(srtMetric(reset: reset, start: reset.addingTimeInterval(86_400), duration: 10 * 86_400),
                                          at: srtUTC(2026, 11, 28)))
        #expect(abs(value - 0.7) < 1e-9)
    }

    @Test("[preserves] Claude quota-window duration takes precedence over windowStart")
    func claudeKindPrecedence() throws {
        let now = srtUTC(2026, 11, 28)
        let weekly = try #require(fraction(srtMetric(id: "weekly", reset: reset, start: start), provider: "claude", at: now))
        #expect(abs(weekly - (1 - 3.0 / 7)) < 1e-9)                    // start would say 0.9
        let five = srtMetric(id: "five_hour", reset: now.addingTimeInterval(3600), start: now.addingTimeInterval(-30 * 86_400))
        let hours = try #require(fraction(five, provider: "claude", at: now))
        #expect(abs(hours - 0.8) < 1e-9)
    }

    @Test("[preserves] quota windows and start-less spend are unchanged")
    func quotaWindowsUnchanged() throws {
        let now = srtUTC(2026, 11, 28)
        let weekly = try #require(fraction(srtMetric(id: "weekly", reset: now.addingTimeInterval(3.5 * 86_400), start: nil), provider: "claude", at: now))
        #expect(abs(weekly - 0.5) < 1e-9)
        #expect(fraction(srtMetric(id: "weekly", reset: now.addingTimeInterval(8 * 86_400), start: nil), provider: "claude", at: now) == nil)
        #expect(fraction(srtMetric(id: "spend", reset: reset, start: nil), provider: "codex", at: now) == nil)
    }

    // MARK: Projection

    private func projected(_ metric: UsageMetric, provider: ProviderID, now: Date, budget: SharedBudgetState? = nil) -> PresentationState {
        let snapshot = UsageSnapshot(providerID: provider, accountID: AccountID("acct-" + provider.rawValue), accountLabel: "Default",
                                     fetchedAt: now, metrics: [metric])
        let row = ProfileDisplay(profile: AccountProfile(id: provider.rawValue + "-default", providerID: provider, label: "Default",
                                                         source: provider == "cursor" ? .cursorDefaultDiscovery : .claudeDefaultDiscovery),
                                 snapshot: snapshot, health: .healthy, message: nil, fetchedAge: 0,
                                 freshnessDeadline: 190, snapshotGeneration: 1)
        let candidate = PresentationCandidate(metric: RankedMetric(snapshot: snapshot, metric: metric), freshnessDeadline: 190,
                                              snapshotGeneration: 1)
        let display = MonitorDisplay(profiles: [row], candidates: [candidate], revision: 1, nextDisplayDeadline: nil)
        var observations: [Int: SnapshotExpirations] = [:]
        return projectDisplay(display, count: 2, wallNow: now, monotonicNow: 100, observations: &observations, budget: budget)
    }

    @Test("[reproduces] projection holds the elapsed fraction for a Cursor spend slot")
    func projectionCursor() throws {
        let state = projected(srtMetric(reset: reset, start: start), provider: "cursor", now: srtUTC(2026, 11, 16))
        let slot = try #require(state.selected.firstIndex { $0.providerID == "cursor" })
        let value = try #require(state.resetElapsedFractions[slot])
        #expect(abs(value - 0.5) < 1e-9)
        #expect(windowCode(for: state.selected[slot].metric) == "$")
    }

    @Test("[preserves] projection has no fraction for the same slot without a start")
    func projectionWithoutStart() {
        let state = projected(srtMetric(reset: reset, start: nil), provider: "cursor", now: srtUTC(2026, 11, 16))
        #expect(state.selected.count == 1 && state.resetElapsedFractions == [nil])
    }

    @Test("[reproduces] projection holds the elapsed fraction for the shared-budget slot")
    func projectionBudget() throws {
        let now = srtUTC(2026, 11, 16)
        let config = SharedBudgetConfig(enabled: true, amount: 5000, currency: "USD", members: ["cursor"], resetDay: .day(1))
        let budget = SharedBudgetState(config: config, members: [], total: 100, usedPercent: 2, resetsAt: reset, freshnessDeadline: 190, warning: nil)
        let state = projected(srtMetric(reset: reset, start: nil), provider: "cursor", now: now, budget: budget)
        let slot = try #require(state.selected.firstIndex { $0.providerID == "budget" })
        let value = try #require(state.resetElapsedFractions[slot])
        #expect(abs(value - 0.5) < 1e-9)
    }

    @Test("[new] projection fraction advances with the wall clock and disappears before the start")
    func projectionClock() throws {
        let metric = srtMetric(reset: reset, start: start)
        var previous = -1.0
        for day in [3, 10, 20, 29] {
            let state = projected(metric, provider: "cursor", now: srtUTC(2026, 11, day))
            let value = try #require(state.resetElapsedFractions.first.flatMap { $0 })
            #expect(value > previous); previous = value
        }
        #expect(projected(metric, provider: "cursor", now: srtUTC(2026, 10, 20)).resetElapsedFractions.allSatisfy { $0 == nil })
    }
}
