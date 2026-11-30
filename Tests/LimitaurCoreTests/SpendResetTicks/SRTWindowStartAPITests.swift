import Foundation
import Testing
@testable import LimitaurCore

// The only file that names `UsageMetric.windowStart` directly. On baseline bec875c the property and the
// init parameter do not exist, so this file fails to compile (and, being one module, takes the whole
// LimitaurCoreTests target with it). Every other file in this directory compiles on baseline.
@Suite struct SRTWindowStartAPITests {
    @Test("[new] windowStart defaults to nil and existing call sites compile unchanged")
    func defaultsToNil() {
        let metric = UsageMetric(id: "spend", label: "Monthly spend", usedPercent: 10, resetsAt: srtUTC(2026, 12, 1), windowDuration: 5)
        #expect(metric.windowStart == nil)
        #expect(metric == UsageMetric(id: "spend", label: "Monthly spend", usedPercent: 10, resetsAt: srtUTC(2026, 12, 1), windowDuration: 5))
    }

    @Test("[new] the init takes windowStart after windowDuration and before scopeLabel")
    func initParameterOrder() {
        let start = srtUTC(2026, 11, 1)
        var metric = UsageMetric(id: "spend", label: "m", usedPercent: 1, resetsAt: srtUTC(2026, 12, 1), windowDuration: 7,
                                 windowStart: start, scopeLabel: "scope")
        #expect(metric.windowStart == start && metric.windowDuration == 7 && metric.scopeLabel == "scope")
        metric.windowStart = nil
        #expect(metric.windowStart == nil)
    }

    @Test("[new] windowStart takes part in equality and survives Codable")
    func equalityAndCodable() throws {
        let a = UsageMetric(id: "spend", label: "m", usedPercent: 1, resetsAt: srtUTC(2026, 12, 1), windowStart: srtUTC(2026, 11, 1))
        let b = UsageMetric(id: "spend", label: "m", usedPercent: 1, resetsAt: srtUTC(2026, 12, 1), windowStart: srtUTC(2026, 11, 2))
        #expect(a != b)
        #expect(try JSONDecoder().decode(UsageMetric.self, from: JSONEncoder().encode(a)) == a)
        #expect(srtStart(a) == srtUTC(2026, 11, 1))
    }

    @Test("[new] metrics built with the init parameter resolve like decoded ones")
    func directInitFraction() throws {
        let metric = UsageMetric(id: "spend", label: "m", usedPercent: 40, resetsAt: srtUTC(2026, 12, 1), windowStart: srtUTC(2026, 11, 1))
        let value = try #require(resetElapsedFraction(srtRanked(metric), now: srtUTC(2026, 11, 16)))
        #expect(abs(value - 0.5) < 1e-9)
        #expect(windowCode(for: metric) == "$")
    }
}
