import Foundation
import Testing
@testable import LimitaurCore

private let spNow = Date(timeIntervalSince1970: 1_800_000_000)
private func spRow(_ provider: ProviderID, _ health: Health, _ percents: [Double], generation: Int = 1,
                   fetched: Double = 100, deadline: Double = 190, resets: Double? = nil) -> ProfileDisplay {
    let metrics = percents.enumerated().map {
        UsageMetric(id: "m\($0.offset)", label: "Window", usedPercent: $0.element, resetsAt: resets.map { spNow.addingTimeInterval($0) })
    }
    return ProfileDisplay(profile: AccountProfile(id: provider.rawValue, providerID: provider, label: "A", source: .codexFile("/synthetic")),
                          snapshot: UsageSnapshot(providerID: provider, accountID: "a", accountLabel: "A", fetchedAt: spNow, metrics: metrics),
                          health: health, message: nil, fetchedAge: 0, freshnessDeadline: deadline,
                          snapshotGeneration: generation, fetchedInstant: fetched)
}
private func spProject(_ rows: [ProfileDisplay], at mono: Double, wall: Double = 0, count: Int = 3,
                       candidates: [PresentationCandidate] = []) -> PresentationState {
    var seen: [Int: SnapshotExpirations] = [:]
    return projectDisplay(MonitorDisplay(profiles: rows, candidates: candidates, revision: 1, nextDisplayDeadline: nil),
                          count: count, wallNow: spNow.addingTimeInterval(wall), monotonicNow: mono, observations: &seen)
}

@Test(arguments: [Health.throttled, .unavailable, .failed, .stale, .healthy])
func StalePlatesOldValuesStayInTheBars(health: Health) {
    let result = spProject([spRow("claude", health, [40, 20])], at: 10_100)
    #expect(result.selected.map(\.metric.usedPercent) == [40, 20])
    #expect(result.staleSelected == [true, true] && result.nextTransition == nil)
    #expect(result.accessibilitySummary.contains("cached") && result.statusTooltip.contains("(cached)"))
}
@Test func StalePlatesAgeBoundaryIncludesRetainedThrottle() {
    // The deadline past the mark age stands for a slot still inside a retention.
    let rows = [spRow("claude", .throttled, [40], deadline: 460)]
    let before = spProject(rows, at: 299.999), after = spProject(rows, at: 300)
    #expect(before.staleSelected == [false] && before.nextTransition == 300)
    #expect(after.staleSelected == [true] && after.nextTransition == nil)
}
@Test func StalePlatesStaleSlotInsideRetentionReadsCached() {
    let rows = [spRow("claude", .throttled, [40], deadline: 460)]
    let before = spProject(rows, at: 299.999), after = spProject(rows, at: 300)
    #expect(before.accessibilitySummary.contains("fresh") && !before.statusTooltip.contains("(cached)"))
    #expect(!after.accessibilitySummary.contains("fresh") && after.accessibilitySummary.contains("cached"))
    #expect(after.statusTooltip.contains("(cached)"))
}
@Test func StalePlatesResetAndSignInRemoveMetrics() {
    let rows = [spRow("claude", .throttled, [40], resets: 50)]
    let before = spProject(rows, at: 250)
    #expect(before.selected.count == 1 && before.nextTransition == 300)
    let late = spProject(rows, at: 310, wall: 40)
    #expect(late.selected.count == 1 && late.nextTransition == 320)
    #expect(spProject(rows, at: 320, wall: 50).selected.isEmpty)
    let signIn = spProject([spRow("claude", .unauthenticated, [40])], at: 300)
    #expect(signIn.selected.isEmpty && signIn.signInProviders == ["claude"])
}
@Test func StalePlatesRankTogetherWithoutDuplicates() {
    let rows = [spRow("claude", .throttled, [90, 10]), spRow("codex", .healthy, [50], generation: 2, fetched: 395, deadline: 490)]
    let fresh = PresentationCandidate(metric: RankedMetric(snapshot: rows[1].snapshot!, metric: rows[1].snapshot!.metrics[0]),
                                      freshnessDeadline: 490, snapshotGeneration: 2)
    let result = spProject(rows, at: 400, candidates: [fresh])
    #expect(result.selected.map(\.metric.usedPercent) == [90, 50, 10])
    #expect(result.staleSelected == [true, false, true] && result.resetElapsedFractions.count == 3)
    #expect(result.profiles.map(\.health) == [.throttled, .healthy] && result.unavailableProviders == ["claude"])
    #expect(spProject(rows, at: 400, count: 1, candidates: [fresh]).staleSelected == [true])
}
