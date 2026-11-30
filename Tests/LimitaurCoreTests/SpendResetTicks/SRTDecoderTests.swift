import Foundation
import Testing
@testable import LimitaurCore

// Acceptance 1-3. All three producers must record the start of the current window.
@Suite struct SRTDecoderTests {
    // MARK: Cursor (acceptance 1)

    @Test("[new] Cursor spend metric carries the billing cycle start", arguments: [
        (srtUTC(2026, 11, 1), srtUTC(2026, 12, 1)),     // 30 days
        (srtUTC(2026, 10, 1), srtUTC(2026, 11, 1)),     // 31 days
        (srtUTC(2026, 2, 1), srtUTC(2026, 3, 1))])      // 28 days
    func cursorStartAndReset(start: Date, end: Date) throws {
        let snapshot = try srtDecodeCursor(start: start, end: end, now: start.addingTimeInterval(86_400))
        let metric = try #require(snapshot.metrics.first { $0.id == "spend" })
        #expect(srtStart(metric) == start)
        #expect(metric.resetsAt == end)
        #expect(windowCode(for: metric) == "$")
        #expect(metric.windowDuration == nil)
    }

    @Test("[new] Cursor cycle that is not month-aligned keeps its own start")
    func cursorUnalignedCycle() throws {
        let start = srtUTC(2026, 11, 17, 8, 30), end = srtUTC(2026, 12, 17, 8, 30)
        let metric = try #require(try srtDecodeCursor(start: start, end: end, now: start).metrics.first { $0.id == "spend" })
        #expect(srtStart(metric) == start && metric.resetsAt == end)
    }

    @Test("[reproduces] decoded Cursor spend metric yields an elapsed fraction", arguments: [(16, 0.5), (30, 29.0 / 30)])
    func cursorDecodedMetricHasATick(day: Int, expected: Double) throws {
        let start = srtUTC(2026, 11, 1), end = srtUTC(2026, 12, 1), now = srtUTC(2026, 11, day)
        let metric = try #require(try srtDecodeCursor(start: start, end: end, now: now).metrics.first { $0.id == "spend" })
        let fraction = try #require(resetElapsedFraction(srtRanked(metric), now: now))
        #expect(abs(fraction - expected) < 1e-9)
    }

    @Test("[preserves] invalid Cursor cycle still fails to decode")
    func cursorInvalidCycleStillRejected() {
        let start = srtUTC(2026, 11, 1)
        #expect(throws: (any Error).self) { try srtDecodeCursor(start: start, end: start, now: start) }
        #expect(throws: (any Error).self) { try srtDecodeCursor(start: start, end: start.addingTimeInterval(63 * 86_400), now: start) }
    }

    // MARK: Claude monthly spend (acceptance 2)

    @Test("[new] Claude spend start is the configured reset before the computed reset", arguments: [
        (MonthlyResetDay.day(1), srtUTC(2026, 11, 29, 12), srtUTC(2026, 11, 1), srtUTC(2026, 12, 1)),
        (.day(15), srtUTC(2026, 11, 10), srtUTC(2026, 10, 15), srtUTC(2026, 11, 15)),
        (.day(15), srtUTC(2026, 11, 20), srtUTC(2026, 11, 15), srtUTC(2026, 12, 15)),
        (.day(28), srtUTC(2026, 2, 28), srtUTC(2026, 2, 28), srtUTC(2026, 3, 28)),
        (.lastDay, srtUTC(2026, 3, 5), srtUTC(2026, 2, 28), srtUTC(2026, 3, 31)),
        (.lastDay, srtUTC(2024, 3, 5), srtUTC(2024, 2, 29), srtUTC(2024, 3, 31)),     // leap-year February
        (.lastDay, srtUTC(2026, 2, 10), srtUTC(2026, 1, 31), srtUTC(2026, 2, 28)),    // the reset itself is the last day of February
        (.day(1), srtUTC(2026, 1, 15), srtUTC(2026, 1, 1), srtUTC(2026, 2, 1))])
    func claudeSpendStart(day: MonthlyResetDay, now: Date, start: Date, reset: Date) throws {
        let snapshot = try srtDecodeClaude(day: day, now: now)
        let metric = try #require(snapshot.metrics.first { $0.id == "spend" })
        #expect(srtStart(metric) == start, "\(day) \(now)")
        #expect(metric.resetsAt == reset, "\(day) \(now)")
        #expect(windowCode(for: metric) == "$" && metric.windowDuration == nil)
    }

    @Test("[new] Claude spend decoded across the year end", arguments: [MonthlyResetDay.day(1), .day(15), .lastDay])
    func claudeYearBoundary(day: MonthlyResetDay) throws {
        let now = srtUTC(2026, 12, 31, 23, 59, 59)
        let metric = try #require(try srtDecodeClaude(day: day, now: now).metrics.first { $0.id == "spend" })
        let reset = try #require(metric.resetsAt), start = try #require(srtStart(metric))
        #expect(start <= now && now < reset)
        #expect(day.periodStart(containing: reset.addingTimeInterval(-1)) == start)
    }

    @Test("[new] at exactly a reset instant the window has just begun", arguments: [
        (MonthlyResetDay.day(1), srtUTC(2026, 12, 1), srtUTC(2027, 1, 1)),
        (.day(15), srtUTC(2026, 11, 15), srtUTC(2026, 12, 15)),
        (.lastDay, srtUTC(2026, 3, 31), srtUTC(2026, 4, 30))])
    func claudeAtExactReset(day: MonthlyResetDay, instant: Date, next: Date) throws {
        let metric = try #require(try srtDecodeClaude(day: day, now: instant).metrics.first { $0.id == "spend" })
        #expect(srtStart(metric) == instant)
        #expect(metric.resetsAt == next)
        // One second earlier the previous window is still open.
        let before = try #require(try srtDecodeClaude(day: day, now: instant.addingTimeInterval(-1)).metrics.first { $0.id == "spend" })
        #expect(before.resetsAt == instant && srtStart(before) != instant)
    }

    @Test("[reproduces] Claude spend metric from the decoder has an elapsed fraction mid-period")
    func claudeDecodedMetricHasATick() throws {
        let now = srtUTC(2026, 11, 16)
        let metric = try #require(try srtDecodeClaude(day: .day(1), now: now).metrics.first { $0.id == "spend" })
        let fraction = try #require(resetElapsedFraction(srtRanked(metric, provider: "claude"), now: now))
        #expect(abs(fraction - 0.5) < 1e-9)
    }

    @Test("[preserves] extra_usage has no window start, no reset and no tick")
    func extraUsageUnchanged() throws {
        let now = srtUTC(2026, 11, 16)
        let snapshot = try srtDecodeClaude(day: .day(1), now: now, extraOnly: true)
        let metric = try #require(snapshot.metrics.first { $0.id == "extra_usage" })
        #expect(srtStart(metric) == nil && metric.resetsAt == nil && metric.windowDuration == nil)
        #expect(!snapshot.metrics.contains { $0.id == "spend" })
        #expect(resetElapsedFraction(srtRanked(metric, provider: "claude"), now: now) == nil)
    }

    @Test("[preserves] Claude quota windows gain no window start")
    func claudeQuotaWindowsUnchanged() throws {
        let body = #"{"five_hour":{"utilization":42,"resets_at":"2026-11-16T15:00:00.000+00:00"},"seven_day":{"utilization":10,"resets_at":"2026-11-20T00:00:00.000+00:00"}}"#
        let snapshot = try UsageDecoder.decode(provider: "claude", data: Data(body.utf8), now: srtUTC(2026, 11, 16, 12))
        #expect(!snapshot.metrics.isEmpty)
        for metric in snapshot.metrics { #expect(srtStart(metric) == nil, "\(metric.id)") }
    }

    // MARK: Shared budget (acceptance 3)

    private func budgetMetric(_ day: MonthlyResetDay, resetsAt: Date, wall: Date) throws -> UsageMetric {
        let config = SharedBudgetConfig(enabled: true, amount: 5000, currency: "USD", members: ["claude", "cursor"], resetDay: day)
        let state = SharedBudgetState(config: config, members: [], total: 451, usedPercent: 9.02, resetsAt: resetsAt,
                                      freshnessDeadline: 190, warning: nil)
        let candidate = try #require(budgetCandidate(state, candidates: [], wallNow: wall, monotonicNow: 100))
        return candidate.metric.metric
    }

    @Test("[new] shared-budget metric starts at the configured reset before the budget reset", arguments: [
        (MonthlyResetDay.day(1), srtUTC(2026, 12, 1), srtUTC(2026, 11, 1)),
        (.day(15), srtUTC(2026, 11, 15), srtUTC(2026, 10, 15)),
        (.day(28), srtUTC(2026, 3, 28), srtUTC(2026, 2, 28)),
        (.lastDay, srtUTC(2026, 3, 31), srtUTC(2026, 2, 28)),
        (.lastDay, srtUTC(2024, 3, 31), srtUTC(2024, 2, 29)),
        (.lastDay, srtUTC(2026, 2, 28), srtUTC(2026, 1, 31)),
        (.day(1), srtUTC(2027, 1, 1), srtUTC(2026, 12, 1))])
    func budgetStart(day: MonthlyResetDay, reset: Date, start: Date) throws {
        let metric = try budgetMetric(day, resetsAt: reset, wall: reset.addingTimeInterval(-10 * 86_400))
        #expect(srtStart(metric) == start, "\(day) \(reset)")
        #expect(metric.resetsAt == reset)
        #expect(metric.id == "spend:shared" && windowCode(for: metric) == "$" && metric.windowDuration == nil)
    }

    @Test("[reproduces] shared budget metric yields an elapsed fraction")
    func budgetHasATick() throws {
        let reset = srtUTC(2026, 12, 1), now = srtUTC(2026, 11, 16)
        let metric = try budgetMetric(.day(1), resetsAt: reset, wall: now)
        let fraction = try #require(resetElapsedFraction(srtRanked(metric, provider: "budget"), now: now))
        #expect(abs(fraction - 0.5) < 1e-9)
    }

    @Test("[preserves] budget candidate still leaves at its reset")
    func budgetCandidateStillExpires() {
        let reset = srtUTC(2026, 12, 1)
        let config = SharedBudgetConfig(enabled: true, amount: 5000, currency: "USD", members: ["claude"], resetDay: .day(1))
        let state = SharedBudgetState(config: config, members: [], total: 1, usedPercent: 1, resetsAt: reset, freshnessDeadline: 190, warning: nil)
        #expect(budgetCandidate(state, candidates: [], wallNow: reset, monotonicNow: 100) == nil)
    }
}
