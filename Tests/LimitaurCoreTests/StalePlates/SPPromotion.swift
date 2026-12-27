import Foundation
import Testing
import LimitaurCore

@Test func SPPromotion() {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let blockers = (0..<8).map { UsageMetric(id: "top\($0)", label: "Top", usedPercent: 99, resetsAt: start.addingTimeInterval(199)) }
    let ninth = UsageMetric(id: "week", label: "Week", usedPercent: 40)
    let snapshot = UsageSnapshot(providerID: "codex", accountID: "a", accountLabel: "A", fetchedAt: start, metrics: blockers + [ninth])
    let row = ProfileDisplay(profile: tfProfile(), snapshot: snapshot, health: .throttled, message: nil,
                             fetchedAge: 100, freshnessDeadline: 360, snapshotGeneration: 1, fetchedInstant: 0)
    let candidates = blockers.map {
        PresentationCandidate(metric: RankedMetric(snapshot: snapshot, metric: $0), freshnessDeadline: 360,
                              snapshotGeneration: 1, nominalDeadline: 90)
    }
    let display = MonitorDisplay(profiles: [row], candidates: candidates, revision: 1, nextDisplayDeadline: nil)
    var seen: [Int: SnapshotExpirations] = [:]
    func state(_ age: Double) -> PresentationState {
        projectDisplay(display, count: 1, wallNow: start.addingTimeInterval(age), monotonicNow: age, observations: &seen)
    }
    #expect(state(198).selected.first?.metric.label == "Top")
    #expect(state(199).accessibilitySummary.contains("fresh"))
    let old = state(200)
    #expect(old.selected.map(\.metric.id) == ["week"] && old.staleSelected == [true])
    #expect(old.accessibilitySummary.contains("cached") && !old.accessibilitySummary.contains("fresh"))
    #expect(old.statusTooltip.contains("(cached)"))
}
