import Foundation

public struct ProviderID: Hashable, Codable, Sendable, Comparable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.init(value) }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct AccountID: Hashable, Codable, Sendable, Comparable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.init(value) }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public enum KnownState: String, Codable, Sendable { case known, unknown, unavailable, inapplicable }

public struct QuotaObservation: Codable, Sendable, Equatable {
    public var usedPercent: Double
    public var resetsAt: Date?
    public init(usedPercent: Double, resetsAt: Date?) {
        self.usedPercent = usedPercent; self.resetsAt = resetsAt
    }
}

public struct UsageMetric: Codable, Sendable, Equatable {
    public var id: String
    public var label: String
    public var usedPercent: Double?
    public var resetsAt: Date?
    public var windowDuration: TimeInterval?
    public var windowStart: Date?
    public var scopeLabel: String?
    public var conflictingObservations: [QuotaObservation]?
    public init(id: String, label: String, usedPercent: Double?, resetsAt: Date? = nil,
                windowDuration: TimeInterval? = nil, windowStart: Date? = nil, scopeLabel: String? = nil,
                conflictingObservations: [QuotaObservation]? = nil) {
        self.id = id; self.label = label; self.usedPercent = validatedPercent(usedPercent)
        self.resetsAt = resetsAt; self.windowDuration = windowDuration; self.windowStart = windowStart
        self.scopeLabel = scopeLabel; self.conflictingObservations = conflictingObservations
    }
}

public struct CreditBalance: Codable, Sendable, Equatable {
    public var label: String
    public var remaining: Decimal?
    public var currency: String?
    public var expiresAt: Date?
    public var unlimited: Bool
    public var state: KnownState
    public init(label: String, remaining: Decimal?, currency: String? = nil, expiresAt: Date? = nil,
                unlimited: Bool = false, state: KnownState = .known) {
        self.label = label; self.remaining = remaining; self.currency = currency
        self.expiresAt = expiresAt; self.unlimited = unlimited; self.state = state
    }
}

public struct InformationalAmount: Codable, Sendable, Equatable {
    public var label: String
    public var amount: Decimal
    public var currency: String
    public init(label: String, amount: Decimal, currency: String) {
        self.label = label; self.amount = amount; self.currency = currency
    }
}

public struct ResetCredit: Codable, Sendable, Equatable {
    public var id: String
    public var label: String
    public var expiresAt: Date?
    public init(id: String, label: String, expiresAt: Date?) {
        self.id = id; self.label = label; self.expiresAt = expiresAt
    }
}

public struct ResetCreditSummary: Codable, Sendable, Equatable {
    public var availableCount: Int?
    public var applicableCount: Int?
    public var details: [ResetCredit]?
    public init(availableCount: Int?, applicableCount: Int?, details: [ResetCredit]?) {
        self.availableCount = availableCount; self.applicableCount = applicableCount; self.details = details
    }
}

/// Reported spend for the provider's current monthly period, in one currency. `limit` is nil when
/// unreported or in another currency; `periodEnd` is the period's end as decoded.
public struct SpendSummary: Codable, Sendable, Equatable {
    public var spent: Decimal; public var limit: Decimal?; public var currency: String; public var periodEnd: Date?
    public init(spent: Decimal, limit: Decimal?, currency: String, periodEnd: Date?) {
        self.spent = spent; self.limit = limit; self.currency = currency; self.periodEnd = periodEnd
    }
}

public struct UsageSnapshot: Codable, Sendable, Equatable {
    public var providerID: ProviderID
    public var accountID: AccountID
    public var accountLabel: String
    public var fetchedAt: Date
    public var metrics: [UsageMetric]
    public var balances: [CreditBalance]
    public var informationalAmounts: [InformationalAmount]
    public var resetCredits: ResetCreditSummary?
    public var capabilities: [String]
    public var partial: Bool
    public var warnings: [String]
    public var spend: SpendSummary?
    public init(providerID: ProviderID, accountID: AccountID, accountLabel: String, fetchedAt: Date,
                metrics: [UsageMetric], balances: [CreditBalance] = [], informationalAmounts: [InformationalAmount] = [], resetCredits: ResetCreditSummary? = nil,
                capabilities: [String] = [], partial: Bool = false, warnings: [String] = [], spend: SpendSummary? = nil) {
        self.providerID = providerID; self.accountID = accountID; self.accountLabel = accountLabel
        self.fetchedAt = fetchedAt; self.metrics = metrics; self.balances = balances
        self.informationalAmounts = informationalAmounts
        self.resetCredits = resetCredits; self.capabilities = capabilities
        self.partial = partial; self.warnings = warnings; self.spend = spend
    }
}

public enum Severity: String, Codable, Sendable { case normal, warning, critical, unknown }
public func validatedPercent(_ value: Double?) -> Double? {
    guard let value, value.isFinite, value >= 0 else { return nil }
    return value
}
public func severity(_ value: Double?) -> Severity {
    guard let value = validatedPercent(value) else { return .unknown }
    if value > 95 { return .critical }
    if value > 80 { return .warning }
    return .normal
}
public func ringFill(_ value: Double?) -> Double? { validatedPercent(value).map { min($0 / 100, 1) } }

/// DateFormatter's supported calendar range is years 1 through 9999. Keep
/// provider-supplied timestamps outside that range out of both countdowns and
/// localized absolute-date formatting.
public func displayableResetDate(_ date: Date) -> Date? {
    let timestamp = date.timeIntervalSince1970
    guard timestamp.isFinite, timestamp >= -62_135_596_800,
          timestamp <= 253_402_300_799 else { return nil }
    return date
}

public func resetCountdownText(resetAt date: Date, now: Date) -> String {
    resetCountdownText(resetAt: date, now: now, minutePrecision: false)
}

private func resetCountdownText(resetAt date: Date, now: Date, minutePrecision: Bool) -> String {
    guard displayableResetDate(date) != nil, now.timeIntervalSince1970.isFinite else {
        return "reset time unavailable"
    }
    let seconds = date.timeIntervalSince(now)
    guard seconds.isFinite else { return "reset time unavailable" }
    if seconds <= 0 { return "reset due" }
    if seconds < 3600 { return "in \(Int(ceil(seconds / 60)))m" }
    if minutePrecision, seconds < 86_400 {
        let minutes = Int(ceil(seconds / 60))
        if minutes == 1440 { return "in 1d" }
        let hours = "in \(minutes / 60)h", rest = minutes % 60
        return rest == 0 ? hours : hours + " \(rest)m"
    }
    guard seconds / 3600 < Double(Int.max) else { return "reset time unavailable" }
    let hours = Int(ceil(seconds / 3600))
    if hours < 24 { return "in \(hours)h" }
    let days = hours / 24, rest = hours % 24
    return rest == 0 ? "in \(days)d" : "in \(days)d \(rest)h"
}

public func resetLabel(_ metric: UsageMetric, expired: Bool, now: Date, minutePrecision: Bool = false) -> String {
    if expired { return "reset due" }
    guard let reset = metric.resetsAt else { return "reset unknown" }
    let text = resetCountdownText(resetAt: reset, now: now, minutePrecision: minutePrecision)
    return text == "reset due" || text == "reset time unavailable" ? text : "resets " + text
}

func resetElapsedFraction(_ ranked: RankedMetric, now: Date) -> Double? {
    let metric = ranked.metric
    guard metric.conflictingObservations == nil, validatedPercent(metric.usedPercent) != nil,
          let reset = metric.resetsAt.flatMap(displayableResetDate) else { return nil }
    let duration: TimeInterval? = metric.windowDuration ?? claudeWindowDuration(ranked) ??
        (metric.windowStart.flatMap { $0 < reset ? reset.timeIntervalSince($0) : nil })
    guard let duration, duration.isFinite, duration > 0 else { return nil }
    let remaining = reset.timeIntervalSince(now)
    guard remaining > 0, remaining <= duration else { return nil }
    return 1 - remaining / duration
}

private func claudeWindowDuration(_ ranked: RankedMetric) -> TimeInterval? {
    guard ranked.providerID == "claude" else { return nil }
    let kind = ranked.metric.id.prefix { $0 != ":" }
    if ["weekly", "weekly_all", "weekly_scoped", "seven_day"].contains(kind) ||
        (kind.hasPrefix("seven_day_") && kind.count > "seven_day_".count) { return 7 * 86_400 }
    if kind == "five_hour" || (kind.hasPrefix("five_hour_") && kind.count > "five_hour_".count) { return 5 * 3600 }
    return nil
}

/// Nominal UI cadence: 45 s plus bounded jitter, above the scheduler's 30-second
/// per-entity minimum. Raised from 30 s on 2026-10-22 after the Claude usage
/// endpoint answered a 30 s poll with HTTP 429 and multi-minute Retry-After.
public let nominalPollInterval: TimeInterval = 45
public let cadenceTolerance: TimeInterval = 1
public func pollInterval(jitter: Double) -> TimeInterval {
    guard jitter.isFinite else { return nominalPollInterval }
    return nominalPollInterval + min(1.5, max(0, jitter))
}
public let retentionSlack: TimeInterval = pollInterval(jitter: 1.5) + cadenceTolerance + 1
/// Longest a rate-limited account's last usage counts as fresh after its fetch (not how long it is shown): two polls at the slowest learned interval.
public let retentionCap: TimeInterval = 2 * PollingPolicy.ceiling
/// Age from which the bars mark data as old: past the slowest poll, so a healthy account does not normally flash the mark.
public let staleMarkAge: TimeInterval = PollingPolicy.ceiling + 20

public struct RankedMetric: Sendable, Equatable {
    public var providerID: ProviderID
    public var accountID: AccountID
    public var accountLabel: String
    public var metric: UsageMetric
    public var fetchedAt: Date
    public init(snapshot: UsageSnapshot, metric: UsageMetric) {
        providerID = snapshot.providerID; accountID = snapshot.accountID
        accountLabel = snapshot.accountLabel; self.metric = metric; fetchedAt = snapshot.fetchedAt
    }
}

public enum Health: String, Codable, Sendable { case healthy, partial, unauthenticated, unavailable, throttled, failed, stale }

public func indicatorCount(_ value: Int?) -> Int {
    guard let value, (1...8).contains(value) else { return 3 }
    return value
}

public func rankMetrics(_ snapshots: [UsageSnapshot], wallNow: Date,
                        elapsedAges: [String: TimeInterval] = [:], health: [String: Health] = [:],
                        maximumCount: Int = 3) -> [RankedMetric] {
    var seen = Set<String>()
    var all: [RankedMetric] = []
    for snapshot in snapshots {
        let key = snapshot.providerID.rawValue + "\u{1f}" + snapshot.accountID.rawValue
        let age = elapsedAges[key] ?? max(0, wallNow.timeIntervalSince(snapshot.fetchedAt))
        guard age >= 0, age < 90, health[key] != .stale else { continue }
        for metric in snapshot.metrics {
            guard validatedPercent(metric.usedPercent) != nil,
                  metric.resetsAt.map({ wallNow < $0 }) ?? true else { continue }
            let identity = key + "\u{1f}" + metric.id
            if seen.insert(identity).inserted { all.append(RankedMetric(snapshot: snapshot, metric: metric)) }
        }
    }
    return Array(all.sorted(by: ranksBefore).prefix(indicatorCount(maximumCount)))
}

/// The ranking order: percent descending, then provider, account and metric ID.
func ranksBefore(_ x: RankedMetric, _ y: RankedMetric) -> Bool {
    let left = x.metric.usedPercent ?? 0, right = y.metric.usedPercent ?? 0
    if left != right { return left > right }
    let a = [x.providerID.rawValue, x.accountID.rawValue, x.metric.id]
    let b = [y.providerID.rawValue, y.accountID.rawValue, y.metric.id]
    return a.lexicographicallyPrecedes(b)
}
