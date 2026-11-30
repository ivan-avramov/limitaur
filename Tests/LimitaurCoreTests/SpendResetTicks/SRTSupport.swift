import Foundation
import Testing
@testable import LimitaurCore

// Helpers for the spend-reset-tick tests. They reach `UsageMetric.windowStart` only through its Codable
// representation, so every file except SRTWindowStartAPITests.swift compiles on the baseline (where the
// property does not exist) and fails at run time instead of breaking the whole test target.

func srtUTC(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
}

/// The metric's `windowStart`, read from its encoded form; nil when absent (or when the property does not exist).
func srtStart(_ metric: UsageMetric) -> Date? {
    guard let data = try? JSONEncoder().encode(metric),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let seconds = object["windowStart"] as? Double else { return nil }
    return Date(timeIntervalSinceReferenceDate: seconds)
}

/// A metric built by decoding, so `windowStart` is set where the property exists and silently dropped where it does not.
func srtMetric(id: String = "spend", percent: Double? = 40, reset: Date?, start: Date?, duration: TimeInterval? = nil,
               conflict: Bool = false) -> UsageMetric {
    var object: [String: Any] = ["id": id, "label": "Monthly spend"]
    if let percent { object["usedPercent"] = percent }
    if let reset { object["resetsAt"] = reset.timeIntervalSinceReferenceDate }
    if let start { object["windowStart"] = start.timeIntervalSinceReferenceDate }
    if let duration { object["windowDuration"] = duration }
    if conflict {
        object["conflictingObservations"] = [["usedPercent": 90.0, "resetsAt": (reset ?? Date()).timeIntervalSinceReferenceDate]]
    }
    return try! JSONDecoder().decode(UsageMetric.self, from: JSONSerialization.data(withJSONObject: object))
}

func srtRanked(_ metric: UsageMetric, provider: ProviderID = "cursor") -> RankedMetric {
    RankedMetric(snapshot: UsageSnapshot(providerID: provider, accountID: "acct", accountLabel: "Lab",
                                         fetchedAt: Date(timeIntervalSince1970: 0), metrics: [metric]),
                 metric: metric)
}

func srtClaudeBody(extraOnly: Bool = false) -> Data {
    let spendJSON = #""spend":{"enabled":true,"percent":15,"severity":"normal","used":{"amount_minor":41000,"currency":"USD","exponent":2},"limit":{"amount_minor":500000,"currency":"USD","exponent":2},"cap":{"money":null,"credits":{"amount_minor":500000,"exponent":2}},"balance":null,"auto_reload":null,"disabled_reason":null}"#
    let extraJSON = #""extra_usage":{"is_enabled":true,"monthly_limit":500000,"used_credits":41000.0,"utilization":8.2,"currency":"USD","decimal_places":2}"#
    let parts = extraOnly ? [extraJSON] : [spendJSON, extraJSON]
    return Data(("{\"limits\":[]," + parts.joined(separator: ",") + "}").utf8)
}

func srtDecodeClaude(day: MonthlyResetDay, now: Date, extraOnly: Bool = false) throws -> UsageSnapshot {
    try UsageDecoder.decode(provider: "claude", data: srtClaudeBody(extraOnly: extraOnly), accountID: "acct", accountLabel: "Lab",
                            now: now, spendResetDay: day)
}

func srtMillis(_ date: Date) -> String { String(Int64(date.timeIntervalSince1970 * 1000)) }

func srtDecodeCursor(start: Date, end: Date, now: Date) throws -> UsageSnapshot {
    let cycle = "{\"startDateEpochMillis\":\"\(srtMillis(start))\",\"endDateEpochMillis\":\"\(srtMillis(end))\"}"
    let spend = "{\"dailySpend\":[{\"day\":\"\(srtMillis(start))\",\"category\":\"model-a\",\"spendCents\":1200,\"totalTokens\":\"34000\"}],\"categories\":[\"model-a\"],\"effectiveLimitCents\":500000}"
    let body = "{\"billingCycle\":\(cycle),\"dailySpendByCategory\":\(spend)}"
    return try UsageDecoder.decode(provider: "cursor", data: Data(body.utf8), now: now)
}
