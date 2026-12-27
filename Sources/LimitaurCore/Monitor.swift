import Foundation
import Darwin

public protocol MonitorClock: Sendable {
    func wallNow() -> Date
    func monotonicNow() -> TimeInterval
}
public struct SystemMonitorClock: MonitorClock {
    public init() {}
    public func wallNow() -> Date { Date() }
    public func monotonicNow() -> TimeInterval {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(mach_continuous_time()) * Double(info.numer) / Double(info.denom) / 1_000_000_000
    }
}

enum DisplayWaitPolicy {
    // A single one-shot wait may be re-evaluated after this interval. The
    // provider's absolute expiry and every throttle deadline remain unchanged.
    static let maximumInterval: TimeInterval = 30 * 24 * 60 * 60

    static func interval(deadline: TimeInterval, now: TimeInterval) -> TimeInterval? {
        guard deadline.isFinite, now.isFinite, deadline > now else { return nil }
        let remaining = deadline - now
        guard !remaining.isNaN else { return nil }
        return min(max(0.001, remaining), maximumInterval)
    }
}

func absoluteDisplayDeadline(_ date: Date, wallNow: Date,
                             monotonicNow: TimeInterval) -> TimeInterval? {
    guard date > wallNow, monotonicNow.isFinite else { return nil }
    let remaining = date.timeIntervalSince(wallNow)
    guard remaining > 0, !remaining.isNaN else { return nil }
    let converted = monotonicNow + remaining
    if !converted.isFinite { return .greatestFiniteMagnitude }
    return max(converted, monotonicNow.nextUp)
}

public struct ProfileDisplay: Sendable {
    public let profile: AccountProfile
    public let snapshot: UsageSnapshot?
    public let health: Health
    public let message: String?
    public let fetchedAge: TimeInterval?
    public let freshnessDeadline: TimeInterval?
    public let snapshotGeneration: Int?
    public let expirations: SnapshotExpirations
    public let fetchedInstant: TimeInterval?
    /// The owning profile's id when this row is an alias of it.
    public let aliasOf: String?
    public init(profile: AccountProfile, snapshot: UsageSnapshot?, health: Health, message: String?, fetchedAge: TimeInterval?,
                freshnessDeadline: TimeInterval? = nil, snapshotGeneration: Int? = nil,
                expirations: SnapshotExpirations = SnapshotExpirations(), fetchedInstant: TimeInterval? = nil,
                aliasOf: String? = nil) {
        self.profile = profile; self.snapshot = snapshot; self.health = health; self.message = message; self.fetchedAge = fetchedAge
        self.freshnessDeadline = freshnessDeadline; self.snapshotGeneration = snapshotGeneration
        self.expirations = expirations; self.fetchedInstant = fetchedInstant; self.aliasOf = aliasOf
    }
}

/// Account state as Settings and the dropdown show it; `.off` appears in Settings only.
public enum AccountStatus: Equatable, Sendable {
    case healthy, partial, throttled, stale, unavailable, failed, signIn, off, connecting
    public init(_ health: Health) {
        switch health {
        case .healthy: self = .healthy
        case .partial: self = .partial
        case .throttled: self = .throttled
        case .stale: self = .stale
        case .unavailable: self = .unavailable
        case .failed: self = .failed
        case .unauthenticated: self = .signIn
        }
    }
    /// The monitor reports a not-yet-fetched account as unavailable with this message.
    public init(row: ProfileDisplay) {
        self = row.health == .unavailable && row.message == "Connecting account" ? .connecting : AccountStatus(row.health)
    }
    public var label: String {
        switch self {
        case .healthy: "Healthy"
        case .partial: "Partial data"
        case .throttled: "Rate limited"
        case .stale: "Stale"
        case .unavailable: "Unavailable"
        case .failed: "Connection failed"
        case .signIn: "Needs sign-in"
        case .off: "Off"
        case .connecting: "Connecting…"
        }
    }
}

public struct SnapshotExpirations: Sendable, Equatable {
    public var metrics: Set<String> = []
    public var balances: Set<Int> = []
    public var credits: Set<Int> = []
    public init() {}
    public mutating func formUnion(_ other: Self) {
        metrics.formUnion(other.metrics); balances.formUnion(other.balances); credits.formUnion(other.credits)
    }
}

public struct PresentationCandidate: Sendable {
    public let metric: RankedMetric
    public let freshnessDeadline: TimeInterval?
    public let snapshotGeneration: Int?
    public let nominalDeadline: TimeInterval?
    public init(metric: RankedMetric, freshnessDeadline: TimeInterval?, snapshotGeneration: Int?,
                nominalDeadline: TimeInterval? = nil) {
        self.metric = metric; self.freshnessDeadline = freshnessDeadline; self.snapshotGeneration = snapshotGeneration
        self.nominalDeadline = nominalDeadline
    }
}

public struct MonitorDisplay: Sendable {
    public let profiles: [ProfileDisplay]
    public let selected: [RankedMetric]
    public let candidates: [PresentationCandidate]
    public let revision: UInt64
    public let nextDisplayDeadline: TimeInterval?
    public let polling: [String: PollingPolicy]
    public let nudgeAttempts: [String: Date]
    public init(profiles: [ProfileDisplay], candidates: [PresentationCandidate], revision: UInt64,
                nextDisplayDeadline: TimeInterval?, polling: [String: PollingPolicy] = [:], nudgeAttempts: [String: Date] = [:]) {
        let bounded = Array(candidates.prefix(8))
        self.profiles = profiles
        self.candidates = bounded
        self.selected = Array(bounded.prefix(3)).map(\.metric)
        self.revision = revision
        self.nextDisplayDeadline = nextDisplayDeadline; self.polling = polling
        self.nudgeAttempts = nudgeAttempts
    }
    /// Compatibility for synthetic callers. These candidates have no clock proof and
    /// are deliberately unavailable to the live presentation projector.
    public init(profiles: [ProfileDisplay], selected: [RankedMetric], nextDisplayDeadline: TimeInterval?) {
        self.init(profiles: profiles, candidates: selected.prefix(8).map {
            PresentationCandidate(metric: $0, freshnessDeadline: nil, snapshotGeneration: nil)
        }, revision: 0, nextDisplayDeadline: nextDisplayDeadline)
    }
}

public struct PresentationState: Sendable {
    public let revision: UInt64
    public let count: Int
    public let profiles: [ProfileDisplay]
    public let selected: [RankedMetric]
    public let providerWarning: Bool
    /// Providers with at least one profile that is not healthy, in row order, unique.
    public let unavailableProviders: [ProviderID]
    /// The subset of `unavailableProviders` with a projected row that is unauthenticated.
    public let signInProviders: Set<ProviderID>
    public let accessibilitySummary: String
    public let statusTooltip: String
    /// Reset positions in displayed order, with nil for a window without duration evidence.
    public let resetElapsedFractions: [Double?]
    /// One element per `selected`: the slot's data is at least `staleMarkAge` old.
    public let staleSelected: [Bool]
    /// The next monotonic instant at which a selected slot turns stale or reaches its reset.
    public let nextTransition: TimeInterval?
}

/// All visible state is derived from one wall/continuous-clock sample. The caller
/// retains observations immediately while the actor receives their local-only handoff.
public func projectDisplay(_ display: MonitorDisplay, count requestedCount: Int, wallNow: Date,
                           monotonicNow: TimeInterval,
                           observations: inout [Int: SnapshotExpirations],
                           budget: SharedBudgetState? = nil) -> PresentationState {
    let count = indicatorCount(requestedCount)
    let active = Set(display.profiles.compactMap(\.snapshotGeneration))
    observations = observations.filter { active.contains($0.key) }
    var rows: [ProfileDisplay] = []
    for row in display.profiles {
        var expired = row.expirations
        if let snapshot = row.snapshot, let generation = row.snapshotGeneration {
            expired.formUnion(observations[generation] ?? SnapshotExpirations())
            for metric in snapshot.metrics where metric.resetsAt.map({ wallNow >= $0 }) == true {
                expired.metrics.insert(metric.id)
            }
            for (index, balance) in snapshot.balances.enumerated() where balance.expiresAt.map({ wallNow >= $0 }) == true {
                expired.balances.insert(index)
            }
            for (index, credit) in (snapshot.resetCredits?.details ?? []).enumerated() where credit.expiresAt.map({ wallNow >= $0 }) == true {
                expired.credits.insert(index)
            }
            observations[generation] = expired
        }
        let stale = row.freshnessDeadline.map { monotonicNow >= $0 } ?? (row.snapshot != nil)
        let health: Health = stale && (row.health == .healthy || row.health == .partial) ? .stale : row.health
        var message = row.message
        if stale && !(message?.contains("Cached usage stale") ?? false) {
            message = [message, "Cached usage stale"].compactMap { $0 }.joined(separator: "; ")
        }
        let age = row.fetchedInstant.map { max(0, monotonicNow - $0) }
            ?? row.freshnessDeadline.map { max(0, monotonicNow - ($0 - 90)) } ?? row.fetchedAge
        rows.append(ProfileDisplay(profile: row.profile, snapshot: row.snapshot, health: health,
                                   message: message, fetchedAge: age,
                                   freshnessDeadline: row.freshnessDeadline,
                                   snapshotGeneration: row.snapshotGeneration, expirations: expired,
                                   fetchedInstant: row.fetchedInstant, aliasOf: row.aliasOf))
    }
    var eligible = display.candidates.compactMap { candidate -> PresentationCandidate? in
        guard let deadline = candidate.freshnessDeadline, monotonicNow < deadline,
              let generation = candidate.snapshotGeneration,
              !((observations[generation] ?? SnapshotExpirations()).metrics.contains(candidate.metric.metric.id)),
              candidate.metric.metric.resetsAt.map({ wallNow < $0 }) ?? true else { return nil }
        return candidate
    }
    if let shared = budgetCandidate(budget, candidates: display.candidates, wallNow: wallNow, monotonicNow: monotonicNow) {
        eligible.insert(shared, at: eligible.firstIndex { ranksBefore(shared.metric, $0.metric) } ?? eligible.endIndex)
    }
    // Old data stays in the bars: only a passed reset or a required sign-in removes a metric.
    var retained: [PresentationCandidate] = []
    for row in rows where row.health != .unauthenticated {
        guard let snapshot = row.snapshot else { continue }
        for metric in snapshot.metrics where validatedPercent(metric.usedPercent) != nil
            && !row.expirations.metrics.contains(metric.id) && metric.resetsAt.map({ wallNow < $0 }) ?? true {
            let ranked = RankedMetric(snapshot: snapshot, metric: metric)
            guard !(eligible + retained).contains(where: {
                $0.metric.providerID == ranked.providerID && $0.metric.accountID == ranked.accountID && $0.metric.metric.id == metric.id
            }) else { continue }
            retained.append(PresentationCandidate(metric: ranked, freshnessDeadline: row.freshnessDeadline,
                                                  snapshotGeneration: row.snapshotGeneration, nominalDeadline: row.freshnessDeadline))
        }
    }
    let selectedCandidates = (eligible + retained).sorted { ranksBefore($0.metric, $1.metric) }.prefix(count)
    let chosen = selectedCandidates.map(\.metric)
    let warning = rows.contains { $0.health != .healthy }
    var unavailable: [ProviderID] = []
    for row in rows where row.health != .healthy && !unavailable.contains(row.profile.providerID) {
        unavailable.append(row.profile.providerID)
    }
    let staleInstants = selectedCandidates.map { candidate -> TimeInterval? in
        guard let generation = candidate.snapshotGeneration else { return nil }
        return rows.first { $0.snapshotGeneration == generation && $0.fetchedInstant != nil }?.fetchedInstant.map { $0 + staleMarkAge }
    }
    let staleSelected = staleInstants.map { $0.map { monotonicNow >= $0 } ?? false }
    let cachedSelected = zip(selectedCandidates, staleSelected).map { $1 || ($0.nominalDeadline.map { monotonicNow >= $0 } ?? false) }
    var labels = zip(selectedCandidates, cachedSelected).map { candidate, cached -> String in
        let row = candidate.metric
        let percent = row.metric.usedPercent.map { String(format: "%.2f percent", $0) } ?? "unknown"
        let reset = row.metric.resetsAt.flatMap(displayableResetDate).map {
            "reset " + DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short)
        } ?? "reset unknown"
        return "\(row.providerID.rawValue), \(row.accountLabel), \(row.metric.label), \(percent), \(reset), \(cached ? "cached" : "fresh")"
    }
    labels += Array(repeating: "unavailable slot", count: max(0, count - chosen.count))
    if rows.contains(where: { !$0.expirations.metrics.isEmpty }) { labels.append("cached quota reset due") }
    if rows.contains(where: { !$0.expirations.balances.isEmpty || !$0.expirations.credits.isEmpty }) {
        labels.append("cached credit or balance expired")
    }
    for row in rows where row.health != .healthy {
        labels.append("\(row.profile.providerID.rawValue), \(row.profile.label), \(row.health.rawValue)")
    }
    let summary = labels.joined(separator: "; ")
    func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
    let accounts = Dictionary(grouping: rows.filter { $0.profile.enabled }, by: { $0.profile.providerID })
    let hover = zip(selectedCandidates, cachedSelected).map { candidate, cached in
        let row = candidate.metric
        let label = row.metric.label
        let weeklyLabels = ["7d window", "week", "weekly", "weekly_all", "weekly_scoped", "seven_day"]
        let title = weeklyLabels.contains(label.lowercased()) ? "Weekly" : label
        let scope = row.metric.scopeLabel.map { " · " + $0 } ?? ""
        let percent = row.metric.usedPercent.map {
            let fixed = String(format: "%.2f", $0)
            if fixed.hasSuffix(".00") { return fixed.dropLast(3) + "%" }
            if fixed.hasSuffix("0") { return fixed.dropLast() + "%" }
            return fixed + "%"
        } ?? "usage unknown"
        let providerAccounts = accounts[row.providerID] ?? []
        let accountNames = providerAccounts.map { singleLine($0.profile.label) }
        var account = singleLine(row.accountLabel)
        if Set(accountNames).count < accountNames.count, let index = providerAccounts.firstIndex(where: {
            $0.snapshot?.accountID == row.accountID && $0.snapshotGeneration == candidate.snapshotGeneration
        }) {
            account = "[\(index + 1)] " + account
        }
        let accountPart = account == "Default" && providerAccounts.count == 1 ? "" : " · " + account
        let name = row.providerID == "budget" ? "Shared budget · This month" :
            providerName(row.providerID) + accountPart + " · " + title + scope
        let reset = resetLabel(row.metric, expired: false, now: wallNow, minutePrecision: true)
        let line = "\(percent)　\(name)\(cached ? " (cached)" : "") — \(reset)"
        return singleLine(line)
    }
    let notices = labels.dropFirst(chosen.count).joined(separator: "; ")
    let tooltip = (notices.isEmpty ? hover : hover + [notices]).joined(separator: "\n")
    let transitions = staleInstants.compactMap { $0 } + chosen.compactMap {
        $0.metric.resetsAt.flatMap { absoluteDisplayDeadline($0, wallNow: wallNow, monotonicNow: monotonicNow) }
    }
    return PresentationState(revision: display.revision, count: count, profiles: rows,
                             selected: chosen, providerWarning: warning, unavailableProviders: unavailable,
                             signInProviders: Set(unavailable.filter { id in rows.contains { $0.profile.providerID == id && $0.health == .unauthenticated } }),
                             accessibilitySummary: summary, statusTooltip: tooltip,
                             resetElapsedFractions: chosen.map { resetElapsedFraction($0, now: wallNow) },
                             staleSelected: staleSelected,
                             nextTransition: transitions.filter { $0 > monotonicNow }.min())
}

private actor LookupCapacity {
    private var active = 0
    private var waiting: [(UUID, CheckedContinuation<Bool, Never>)] = []
    func acquire() async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler(operation: {
            await self.enqueue(id)
        }, onCancel: {
            Task { await self.cancel(id) }
        })
    }
    private func enqueue(_ id: UUID) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            if Task<Never, Never>.isCancelled {
                continuation.resume(returning: false)
            } else if active < 8 {
                active += 1
                continuation.resume(returning: true)
            } else {
                waiting.append((id, continuation))
            }
        }
    }
    private func cancel(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.0 == id }) else { return }
        let waiter = waiting.remove(at: index).1
        waiter.resume(returning: false)
    }
    func release() {
        if waiting.isEmpty {
            active -= 1
        } else {
            let waiter = waiting.removeFirst().1
            waiter.resume(returning: true)
        }
    }
}

public enum RefreshDriver: Sendable { case cycle, dropdown, wake, manual, `internal` }
private enum LoadOrigin: Sendable {
    case explicit, recheck, wakeRecheck
    var isRecheck: Bool { self != .explicit }
}
private enum PauseCause: Sendable { case http401, expired, loadFailed }

private struct Binding: Sendable {
    var profile: AccountProfile
    var credential: Credential
    var entityKey: String
    var generation: Int
    var authPaused: Bool = false
    var pauseCause: PauseCause?
    var message: String?
}
private struct Entity {
    var key: String
    var provider: ProviderID
    var selectedAccountID: AccountID?
    var subscribers: Set<String> = []
    var epoch = 0
    var task: Task<Void, Never>?
    var snapshot: UsageSnapshot?
    var snapshotGeneration: Int?
    var expirations = SnapshotExpirations()
    var successfulInstant: TimeInterval?
    var retryAfterUntil: TimeInterval?
    var retention: TimeInterval?
    var health: Health = .unavailable
    var message: String?
    var throttleUntil: TimeInterval = 0
    var retryDate: Date?
    var failures = 0
    var lastAttempt: TimeInterval = -.infinity
    var alternateUsed = false
    var dispatchInterval: TimeInterval?
    var freshnessHorizon: TimeInterval = 90
    var pendingThrottle: PendingThrottle?
}

/// A 429 awaiting classification; the wall time feeds the policy, the monotonic time ages the receipt.
private typealias PendingThrottle = (receivedWall: Date, receivedMono: TimeInterval, retryAfter: TimeInterval?, fingerprint: String, id: Int)

/// Deadline after which the stored snapshot is no longer fresh (the bars keep it as old data): 90 s after the fetch, or
/// longer (never past `retentionCap`, 360 s) while a provider-declared Retry-After holds the account, unless every
/// subscriber is paused by an authentication failure: then retention is ignored.
private func freshnessDeadline(_ entity: Entity, _ bindings: [String: Binding]) -> TimeInterval? {
    guard let success = entity.successfulInstant else { return nil }
    let nominal = success + entity.freshnessHorizon, cap = success + retentionCap
    if !entity.subscribers.isEmpty, entity.subscribers.allSatisfy({ bindings[$0].map { $0.authPaused && $0.pauseCause != nil } ?? false }) { return nominal }
    guard let retention = entity.retention, retention > nominal else { return nominal }
    let held = min(retention, cap)
    if entity.task != nil, !entity.alternateUsed, let retry = entity.retryAfterUntil, entity.lastAttempt >= retry, entity.lastAttempt < held { return cap }
    return held
}

/// Extends retention only while the snapshot is still shown; a latch ending inside the nominal window is ignored by the helper.
private func latchRetention(_ entity: inout Entity, shown: Bool, interval: TimeInterval? = nil) {
    guard shown, entity.snapshot != nil, let success = entity.successfulInstant, let retry = entity.retryAfterUntil else { return }
    let latch = interval.map { max(retry, entity.lastAttempt + max(30, $0) - 1.5) + 13.5 } ?? retry + retentionSlack
    entity.retention = min(max(entity.retention ?? 0, latch), success + retentionCap)
}

/// Noncredential state for verifying that a presentation action leaves request
/// ownership, cached data, authentication and throttling untouched.
struct PresentationActionState: Equatable {
    let bindingGeneration: Int
    let entityEpoch: Int
    let snapshotGeneration: Int?
    let hasCachedSnapshot: Bool
    let hasInFlightRequest: Bool
    let authPaused: Bool
    let throttleUntil: TimeInterval
    let health: Health
}

public actor Monitor {
    private let clock: any MonitorClock
    private let credentials: CredentialStore
    private let transport: any HTTPTransport
    private let registry: ProviderRegistry
    private let lookupCapacity = LookupCapacity()
    private var bindings: [String: Binding] = [:]
    private var entities: [String: Entity] = [:]
    private var profileFailures: [String: (Health, String)] = [:]
    private var loading: [String: (Int, AccountProfile, Task<Void, Never>, Bool, LoadOrigin)] = [:]
    private var lastLoad: [String: TimeInterval] = [:]
    private var rejectedFingerprint: [String: (fingerprint: String, account: AccountID?, serverRejected: Bool)] = [:]
    private let recheckInterval: TimeInterval
    private var sleepRevalidation: [String: (AccountProfile, Bool)] = [:]
    private var loadGeneration = 0
    private var epochCounter = 0
    private func freshEpoch() -> Int { epochCounter += 1; return epochCounter }
    private var configuredProfiles: [String: AccountProfile] = [:]
    private var generation = 0
    private var snapshotGeneration = 0
    private var displayRevision: UInt64 = 0
    private var awake = true
    private var outcomeCounts: [String: [String: Int]] = [:]
    private var eligibilityCounts: [String: Int] = [:]
    private var wasEligible = false
    private var changeContinuations: [UUID: AsyncStream<MonitorDisplay>.Continuation] = [:]
    private var tickTask: Task<Void, Never>?
    private var crossedDeadlineQueued = false
    private let beforeDisplayArm: (@Sendable () -> Void)?
    private let reactiveRecheck: Bool
    private let terminateChildren: (@Sendable () -> Void)?
    private var recheckDue = Set<String>()
    /// Explicit or launch loads that met a busy read, with their `clearPause`; re-issued once the 30 s spacing has passed.
    private var busyRetry: [String: Bool] = [:]
    /// Receipts of replaced sole-subscriber profiles awaiting their replacement load; receipt fields only.
    private var replacedThrottle: [String: (pending: PendingThrottle, provider: ProviderID)] = [:]
    /// Receipts left on a surviving alias's entity when its profile was replaced: old fingerprint and receipt id, wherever the receipt moves.
    private var aliasReplaced: [String: (fingerprint: String, receipt: Int)] = [:]
    private var stopped = false
    private var policies: [String: PollingPolicy] = [:]
    private let nudger: (any SessionNudging)?, attemptStore: (@Sendable ([String: Date]) -> Void)?
    private var nudgeEnabled = false, nudgeRunning: String?
    private var spendResetDays: [ProviderID: MonthlyResetDay] = [:]
    private var lastNudgeWall: [String: Date] = [:], lastNudgeMono: [String: TimeInterval] = [:]
    public init(clock: any MonitorClock = SystemMonitorClock(), credentials: CredentialStore = CredentialStore(),
                transport: any HTTPTransport = NativeHTTPTransport(), registry: ProviderRegistry = ProviderRegistry(),
                beforeDisplayArm: (@Sendable () -> Void)? = nil, recheckInterval: TimeInterval = 300,
                reactiveRecheck: Bool = false, terminateChildren: (@Sendable () -> Void)? = nil,
                nudger: (any SessionNudging)? = nil, attemptStore: (@Sendable ([String: Date]) -> Void)? = nil) {
        self.nudger = nudger; self.attemptStore = attemptStore
        self.reactiveRecheck = reactiveRecheck; self.terminateChildren = terminateChildren
        self.recheckInterval = recheckInterval.isFinite && recheckInterval >= 30 ? recheckInterval : 300
        self.clock = clock; self.credentials = credentials; self.transport = transport; self.registry = registry
        self.beforeDisplayArm = beforeDisplayArm
    }

    public func setNudgeEnabled(_ enabled: Bool) { nudgeEnabled = enabled }
    /// Applies from the provider's next successful fetch.
    public func setSpendResetDay(_ day: MonthlyResetDay, for provider: ProviderID) { spendResetDays[provider] = day }
    func isNudgeEnabled() -> Bool { nudgeEnabled }
    /// Applies persisted attempts only while none is held in memory; a future date counts as now.
    public func restoreNudgeAttempts(_ attempts: [String: Date]) {
        guard lastNudgeWall.isEmpty else { return }
        let wall = clock.wallNow(), mono = clock.monotonicNow()
        for (source, date) in attempts { lastNudgeWall[source] = min(date, wall); lastNudgeMono[source] = mono - max(0, wall.timeIntervalSince(date)) }
        if attempts.contains(where: { $0.value > wall }) { attemptStore?(lastNudgeWall) }
    }
    /// Activates learned polling for providers not yet present; an existing entry is never overwritten.
    public func setPolling(_ initial: [String: PollingPolicy]) { policies.merge(initial) { old, _ in old } }
    private func recordThrottle(_ pending: PendingThrottle, _ provider: ProviderID) {
        _ = policies[provider.rawValue]?.recordThrottle(now: pending.receivedWall, retryAfter: pending.retryAfter)
    }
    /// Resolves the receipt held for a replaced profile once its load ends: discarded when a different token is bound.
    private func settleReplaced(_ id: String) -> Bool {
        guard let held = replacedThrottle.removeValue(forKey: id) else { return false }
        if let bound = bindings[id], bound.credential.fingerprint != held.pending.fingerprint { return false }
        recordThrottle(held.pending, held.provider)
        return true
    }
    /// Resolves one entity's pending receipt if it belongs to `fingerprint` (any receipt when nil); true when it was recorded.
    @discardableResult
    private func settleThrottle(_ key: String, fingerprint: String?, record: Bool) -> Bool {
        guard let pending = entities[key]?.pendingThrottle, fingerprint == nil || pending.fingerprint == fingerprint,
              let provider = entities[key]?.provider else { return false }
        if record { recordThrottle(pending, provider) }
        entities[key]?.pendingThrottle = nil
        return record
    }

    /// Settles an alias-replacement receipt wherever it now sits (an entity or a sole-replacement hold); nothing when already consumed.
    private func settleReplacedAlias(_ receipt: Int, record: Bool) {
        if let key = entities.first(where: { $0.value.pendingThrottle?.id == receipt })?.key {
            settleThrottle(key, fingerprint: nil, record: record)
        } else if let hold = replacedThrottle.first(where: { $0.value.pending.id == receipt }) {
            if record { recordThrottle(hold.value.pending, hold.value.provider) }
            replacedThrottle[hold.key] = nil
        }
    }

    public func changes() -> AsyncStream<MonitorDisplay> {
        let id = UUID()
        var receiver: AsyncStream<MonitorDisplay>.Continuation?
        let stream = AsyncStream<MonitorDisplay>(bufferingPolicy: .bufferingNewest(1)) { receiver = $0 }
        guard let receiver else { return stream }
        changeContinuations[id] = receiver
        receiver.yield(display())
        receiver.onTermination = { @Sendable _ in Task { await self.removeContinuation(id) } }
        return stream
    }
    private func removeContinuation(_ id: UUID) { changeContinuations[id] = nil }
    private func publish() {
        updateEligibility(wall: clock.wallNow(), mono: clock.monotonicNow())
        let value = display()
        for continuation in changeContinuations.values { continuation.yield(value) }
        armTick(value.nextDisplayDeadline)
    }

    public func setProfiles(_ profiles: [AccountProfile]) async {
        let profiles = normalizedProfiles(profiles)
        let next = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
        if next != configuredProfiles { eligibilityCounts["configurationChanges", default: 0] += 1 }
        for (id, old) in configuredProfiles {
            if let replacement = next[id], replacement.source != old.source {
                eligibilityCounts["sourceChanges", default: 0] += 1
            }
            if old.enabled && next[id]?.enabled != true {
                eligibilityCounts["profileDisables", default: 0] += 1
            }
        }
        for (id, old) in configuredProfiles {
            if let new = next[id], new.enabled, credentialEquivalent(new, old) { continue }
            lastLoad[id] = nil; rejectedFingerprint[id] = nil
        }
        configuredProfiles = next
        let newIDs = Set(profiles.filter(\.enabled).map(\.id))
        for id in Array(bindings.keys) where !newIDs.contains(id) { detach(id, rejecting: false) }
        for id in Array(loading.keys) where !newIDs.contains(id) {
            loading[id]?.2.cancel()
            loading[id] = nil
        }
        var replay: [String: (AccountProfile, Bool)] = [:]
        for (id, entry) in sleepRevalidation {
            if let current = next[id], credentialEquivalent(current, entry.0) { replay[id] = (current, entry.1) }
        }
        sleepRevalidation = replay
        profileFailures = profileFailures.filter { newIDs.contains($0.key) }
        aliasReplaced = aliasReplaced.filter { newIDs.contains($0.key) }
        recheckDue = recheckDue.intersection(newIDs)
        busyRetry = busyRetry.filter { newIDs.contains($0.key) }
        for profile in profiles where profile.enabled {
            if var old = bindings[profile.id], old.profile.providerID == profile.providerID,
               old.profile.source == profile.source, old.profile.expectedAccountID == profile.expectedAccountID {
                old.profile = profile
                bindings[profile.id] = old
                loading[profile.id]?.1 = profile
                continue
            }
            if let old = bindings[profile.id], let entity = entities[old.entityKey], entity.subscribers == [profile.id],
               let pending = entity.pendingThrottle {
                replacedThrottle[profile.id] = (pending, entity.provider)
                entities[old.entityKey]?.pendingThrottle = nil
            }
            let oldBinding = bindings[profile.id]
            detach(profile.id, rejecting: false)
            if let old = oldBinding, let pending = entities[old.entityKey]?.pendingThrottle,
               pending.fingerprint == old.credential.fingerprint {
                aliasReplaced[profile.id] = (pending.fingerprint, pending.id)
            }
            if let pending = loading[profile.id] {
                if credentialEquivalent(pending.1, profile) { loading[profile.id]?.1 = profile; continue }
                pending.2.cancel()
                loading[profile.id] = nil
            }
            if sleepRevalidation[profile.id] != nil { continue }
            beginLoad(profile, interactive: false, clearPause: false)
        }
        publish()
        await refresh(force: true, minimumSuccessAge: 10, driver: .internal)
    }

    @discardableResult
    private func beginLoad(_ profile: AccountProfile, interactive: Bool, clearPause: Bool,
                           origin: LoadOrigin = .explicit) -> Bool {
        guard awake else {
            if !origin.isRecheck { sleepRevalidation[profile.id] = (profile, clearPause) }
            return false
        }
        guard sourceMatches(profile), registry.adapter(for: profile.providerID) != nil else {
            if !origin.isRecheck { profileFailures[profile.id] = (.unavailable, "Credential source unavailable") }
            return false
        }
        lastLoad[profile.id] = clock.monotonicNow()
        if !origin.isRecheck { busyRetry[profile.id] = nil }
        loadGeneration += 1
        let epoch = loadGeneration
        let store = credentials
        let capacity = lookupCapacity
        let now = clock.wallNow()
        if origin.isRecheck {
            // A re-check is silent: it changes no binding, message or failure state.
        } else if var binding = bindings[profile.id] {
            if clearPause { generation += 1; binding.generation = generation }
            binding.authPaused = true
            binding.message = "Connecting account"
            bindings[profile.id] = binding
            profileFailures[profile.id] = nil
        } else {
            profileFailures[profile.id] = (.unavailable, "Connecting account")
        }
        let task = Task.detached { [weak self] in
            guard await capacity.acquire() else { return }
            guard !Task.isCancelled else { await capacity.release(); return }
            let load: (result: Result<Credential, CredentialFailure>, viaKeychain: Bool, suspended: Bool, busy: Bool) =
                await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .utility).async {
                        continuation.resume(returning: store.loadDetailed(profile.source, now: now, interactive: interactive))
                    }
                }
            await capacity.release()
            guard !Task.isCancelled else { return }
            await self?.loaded(profile: profile, epoch: epoch, clearPause: clearPause, origin: origin,
                                 result: load.result, viaKeychain: load.viaKeychain, suspended: load.suspended,
                                 busy: load.busy)
        }
        loading[profile.id] = (epoch, profile, task, clearPause, origin)
        return true
    }

    private func credentialEquivalent(_ a: AccountProfile, _ b: AccountProfile) -> Bool {
        a.id == b.id && a.providerID == b.providerID && a.source == b.source && a.expectedAccountID == b.expectedAccountID && a.enabled == b.enabled
    }

    /// A re-check may only move a still-paused account's message between the pause and denied wordings.
    /// With `reactiveRecheck`, a suspended read sets the suspended wording whatever the current message.
    private func recheckMessage(_ id: String, denied: Bool, wake: Bool, suspended: Bool = false) -> Bool {
        let current = bindings[id]?.message ?? profileFailures[id]?.1
        let next: String?
        if denied && suspended && reactiveRecheck {
            guard current != suspendedMessage else { return false }
            next = suspendedMessage
            eligibilityCounts["keychainSuspensions", default: 0] += 1
        } else if denied {
            guard !wake, let current, pausedFamily.contains(current) else { return false }
            next = deniedMessage
        } else {
            guard current == deniedMessage || current == suspendedMessage else { return false }
            next = bindings[id].map { $0.authPaused ? pausedMessage : nil } ?? pausedMessage
        }
        if bindings[id] != nil { bindings[id]?.message = next }
        else if let failure = profileFailures[id] { profileFailures[id] = (failure.0, next ?? pausedMessage) }
        else if next == suspendedMessage { profileFailures[id] = (.unauthenticated, suspendedMessage) }
        return true
    }

    private func loaded(profile started: AccountProfile, epoch: Int, clearPause: Bool, origin: LoadOrigin,
                        result loadResult: Result<Credential, CredentialFailure>, viaKeychain: Bool, suspended: Bool, busy: Bool) async {
        guard let profile = configuredProfiles[started.id], profile.enabled,
              credentialEquivalent(profile, started), loading[profile.id]?.0 == epoch else { return }
        loading[profile.id] = nil
        if busy && reactiveRecheck {
            if origin.isRecheck { recheckDue.insert(profile.id) } else { busyRetry[profile.id] = clearPause }
            return
        }
        let before = bindings[profile.id]?.credential.fingerprint, beforeKey = bindings[profile.id]?.entityKey
        defer {
            if settleReplaced(profile.id) { publish() }
            if origin.isRecheck, let before, let beforeKey, bindings[profile.id]?.credential.fingerprint == before,
               settleThrottle(beforeKey, fingerprint: before, record: true) { publish() }
        }
        var result = loadResult
        if case .success(let credential) = result, let expiry = credential.expiresAt, expiry <= clock.wallNow() {
            result = .failure(.expired)
        }
        let id = profile.id
        switch result {
        case .failure(let error):
            if origin.isRecheck {
                var denied = false
                if case CredentialFailure.keychainDenied = error { denied = true }
                if recheckMessage(id, denied: denied, wake: origin == .wakeRecheck, suspended: suspended) { publish() }
                if origin == .recheck, viaKeychain, case CredentialFailure.expired = error { startNudge(profile) }
                return
            }
            eligibilityCounts["credentialFailures", default: 0] += 1
            let text = suspended && reactiveRecheck ? suspendedMessage : credentialMessage(error)
            if suspended, reactiveRecheck, (bindings[id]?.message ?? profileFailures[id]?.1) != suspendedMessage {
                eligibilityCounts["keychainSuspensions", default: 0] += 1
            }
            if var binding = bindings[id] {
                binding.authPaused = true
                if binding.pauseCause != .http401 {
                    if case CredentialFailure.expired = error { binding.pauseCause = .expired } else { binding.pauseCause = .loadFailed }
                }
                binding.message = text
                bindings[id] = binding
            } else {
                profileFailures[id] = (.unauthenticated, text)
            }
        case .success(let credential):
            if let expected = profile.expectedAccountID, credential.selectedAccountID != expected {
                if origin.isRecheck { if recheckMessage(id, denied: false, wake: false) { publish() }; return }
                detach(id)
                profileFailures[id] = (.unauthenticated, credentialMessage(CredentialFailure.accountMismatch))
                break
            }
            if origin.isRecheck || !clearPause, let rejected = rejectedFingerprint[id],
               rejected.fingerprint == credential.fingerprint, rejected.serverRejected || rejected.account == credential.selectedAccountID {
                if origin.isRecheck {
                    if recheckMessage(id, denied: false, wake: false) { publish() }
                } else {
                    if bindings[id] == nil {
                        profileFailures[id] = (.unauthenticated, rejected.serverRejected ? pausedMessage
                                               : credentialMessage(CredentialFailure.accountMismatch))
                    }
                    publish()
                }
                return
            }
            if let prior = bindings[id], prior.credential.fingerprint == credential.fingerprint,
               (origin.isRecheck && prior.pauseCause == .http401) ||
                prior.credential.selectedAccountID == credential.selectedAccountID {
                var binding = prior
                if origin.isRecheck {
                    guard binding.authPaused, binding.pauseCause != .http401 else {
                        if recheckMessage(id, denied: false, wake: false) { publish() }
                        return
                    }
                    binding.credential = credential
                    binding.authPaused = false; binding.pauseCause = nil; binding.message = nil
                    bindings[id] = binding
                    clearNudge(profile)
                    publish()
                    return
                }
                if clearPause {
                    binding.credential = credential
                    binding.authPaused = false; binding.pauseCause = nil; binding.message = nil
                }
                bindings[id] = binding
                rejectedFingerprint[id] = nil
                clearNudge(profile)
            } else {
                if !clearPause, bindings.values.contains(where: {
                    $0.profile.providerID == profile.providerID && $0.pauseCause == .http401 &&
                    $0.credential.fingerprint == credential.fingerprint }) ||
                    (!clearPause && rejectedFingerprint.contains(where: {
                        $0.value.serverRejected && $0.value.fingerprint == credential.fingerprint &&
                        configuredProfiles[$0.key]?.providerID == profile.providerID })) {
                    if origin.isRecheck {
                        if recheckMessage(id, denied: false, wake: false) { publish() }
                    } else {
                        if bindings[id] != nil { bindings[id]?.message = pausedMessage }
                        else { profileFailures[id] = (.unauthenticated, pausedMessage) }
                        publish()
                    }
                    return
                }
                let selector = credential.selectedAccountID?.rawValue ?? "source:" + profile.source.stableID
                let initialKey = profile.providerID.rawValue + "|" + credential.fingerprint + "|" + selector
                let key = bindings.values.first(where: {
                    $0.profile.providerID == profile.providerID &&
                    $0.credential.fingerprint == credential.fingerprint &&
                    $0.credential.selectedAccountID == credential.selectedAccountID &&
                    entities[$0.entityKey] != nil
                })?.entityKey ?? initialKey
                pruneEntities()
                var freed = 0
                if let previous = bindings[id], let old = entities[previous.entityKey],
                   old.subscribers == [id], old.throttleUntil <= clock.monotonicNow() { freed = 1 }
                let full = entities[key] == nil && entities.count - freed >= 256
                if full && origin.isRecheck {
                    if recheckMessage(id, denied: false, wake: false) { publish() }
                    return
                }
                let carried = bindings[id].flatMap { entities[$0.entityKey] }
                let rotation = bindings[id].map { !$0.authPaused } ?? false
                let oldThrottle = carried?.throttleUntil ?? 0
                if let old = bindings[id] {
                    settleThrottle(old.entityKey, fingerprint: old.credential.fingerprint,
                                   record: full || old.credential.fingerprint == credential.fingerprint)
                }
                detach(id)
                if full {
                    profileFailures[id] = (.unavailable, "Account capacity reached; retry after throttles expire")
                    break
                }
                generation += 1
                bindings[id] = Binding(profile: profile, credential: credential, entityKey: key, generation: generation)
                if entities[key] == nil {
                    var entity = Entity(key: key, provider: profile.providerID,
                                        selectedAccountID: credential.selectedAccountID)
                    entity.epoch = freshEpoch()
                    entity.throttleUntil = oldThrottle
                    if oldThrottle > 0 { entity.retryDate = carried?.retryDate }
                    if profile.providerID.rawValue == "codex", let selected = credential.selectedAccountID {
                        let verifiedKey = profile.providerID.rawValue + "|verified|" + selected.rawValue
                        for other in entities.values where other.provider == profile.providerID &&
                            (other.selectedAccountID == selected || other.key == verifiedKey) &&
                            other.throttleUntil > entity.throttleUntil {
                            entity.throttleUntil = other.throttleUntil
                            entity.retryDate = other.retryDate
                        }
                    }
                    entities[key] = entity
                } else if let carried, carried.throttleUntil > entities[key]?.throttleUntil ?? 0 {
                    entities[key]?.throttleUntil = carried.throttleUntil
                    entities[key]?.retryDate = carried.retryDate
                }
                entities[key]?.subscribers.insert(id)
                rejectedFingerprint[id] = nil
                if origin.isRecheck { eligibilityCounts[rotation ? "credentialRotations" : "credentialResumes", default: 0] += 1 }
                clearNudge(profile)
            }
            if let bound = bindings[id] {
                settleThrottle(bound.entityKey, fingerprint: bound.credential.fingerprint, record: true)
                if let held = aliasReplaced.removeValue(forKey: id) {
                    settleReplacedAlias(held.receipt, record: bound.credential.fingerprint == held.fingerprint)
                }
            }
            profileFailures[id] = nil
        }
        _ = settleReplaced(id)
        publish()
        if let key = bindings[id]?.entityKey {
            await refreshEntities(force: true, minimumSuccessAge: clearPause ? nil : 10, onlyKey: key, driver: .internal)
        }
    }

    private func clearNudge(_ profile: AccountProfile) {
        let source = profile.source.stableID
        lastNudgeMono[source] = nil
        if lastNudgeWall.removeValue(forKey: source) != nil { attemptStore?(lastNudgeWall) }
    }
    private func message(_ id: String) -> String? { bindings[id]?.message ?? profileFailures[id]?.1 }
    private func setMessage(_ id: String, _ text: String) {
        if bindings[id] != nil { bindings[id]?.message = text } else if let failure = profileFailures[id] { profileFailures[id] = (failure.0, text) }
    }
    private func startNudge(_ profile: AccountProfile) {
        let source = profile.source.stableID, wall = clock.wallNow(), mono = clock.monotonicNow()
        guard case .claudeDefaultDiscovery = profile.source, nudgeEnabled, let nudger, awake, !stopped, nudgeRunning == nil,
              mono - (lastNudgeMono[source] ?? -.infinity) >= 3_600,
              wall.timeIntervalSince(lastNudgeWall[source] ?? .distantPast) >= 3_600 else { return }
        lastNudgeWall[source] = wall; lastNudgeMono[source] = mono; nudgeRunning = source
        eligibilityCounts["nudges", default: 0] += 1
        for id in configuredProfiles.keys where configuredProfiles[id]?.source.stableID == source && message(id).map(pausedFamily.contains) == true {
            setMessage(id, nudgingMessage)
        }
        attemptStore?(lastNudgeWall)
        publish()
        Task.detached { [weak self] in await self?.nudged(source, await nudger.nudge()) }
    }
    private func nudged(_ source: String, _ outcome: NudgeOutcome) {
        nudgeRunning = nil
        let text: String, recheck: Bool
        switch outcome {
        case .ran(0): (text, recheck) = (pausedMessage, true)
        case .notFound: (text, recheck) = (nudgeMissingMessage, false)
        default: (text, recheck) = (nudgeFailedMessage, true)
        }
        if text != pausedMessage { eligibilityCounts["nudgeFailures", default: 0] += 1 }
        for id in configuredProfiles.keys where configuredProfiles[id]?.source.stableID == source && message(id) == nudgingMessage {
            setMessage(id, text)
            if recheck { recheckDue.insert(id) }
        }
        publish()
    }

    private func detach(_ id: String, rejecting: Bool = true) {
        recheckDue.remove(id); busyRetry[id] = nil
        guard let old = bindings.removeValue(forKey: id) else { return }
        if rejecting, old.pauseCause == .http401 {
            rejectedFingerprint[id] = (old.credential.fingerprint, old.credential.selectedAccountID, true)
        }
        guard var entity = entities[old.entityKey] else { return }
        entity.subscribers.remove(id)
        if entity.subscribers.isEmpty {
            entity.epoch = freshEpoch()
            entity.task?.cancel(); entity.task = nil
            if let pending = entity.pendingThrottle { recordThrottle(pending, entity.provider); entity.pendingThrottle = nil }
            entity.snapshot = nil; entity.successfulInstant = nil; entity.retention = nil
            entity.snapshotGeneration = nil; entity.expirations = SnapshotExpirations()
        } else if let pending = entity.pendingThrottle,
                  !entity.subscribers.contains(where: { bindings[$0]?.credential.fingerprint == pending.fingerprint }) {
            recordThrottle(pending, entity.provider); entity.pendingThrottle = nil
        }
        entities[old.entityKey] = entity
        pruneEntities()
    }

    private func pruneEntities() {
        let now = clock.monotonicNow()
        entities = entities.filter { !$0.value.subscribers.isEmpty || $0.value.throttleUntil > now }
        // Only active throttles remain detached; expired entries are purged at every transition.
    }

    public func reconnect(_ profileID: String) async {
        guard let profile = configuredProfiles[profileID], profile.enabled else { return }
        if let pending = loading[profileID] {
            guard pending.4.isRecheck else { return }
            pending.2.cancel()
            loading[profileID] = nil
        }
        beginLoad(profile, interactive: [.claudeDefaultDiscovery, .cursorDefaultDiscovery].contains(profile.source), clearPause: true)
        publish()
    }

    public func manualRefresh() async {
        await refresh(force: true, driver: .manual)
    }

    public func refresh(force: Bool = false, minimumSuccessAge: TimeInterval? = nil,
                        driver: RefreshDriver = .cycle) async {
        await refreshEntities(force: force, minimumSuccessAge: minimumSuccessAge, onlyKey: nil, driver: driver)
    }

    /// A profile with no usable credential: paused, expired with no request in flight, or failed unauthenticated.
    private func isCredentialLess(_ profile: AccountProfile) -> Bool {
        guard profile.enabled, loading[profile.id] == nil else { return false }
        guard let binding = bindings[profile.id] else { return profileFailures[profile.id]?.0 == .unauthenticated }
        if binding.authPaused { return true }
        guard let expiry = binding.credential.expiresAt, expiry <= clock.wallNow() else { return false }
        return entities[binding.entityKey]?.task == nil
    }

    /// Pauses expired bindings, then re-reads each credential-less source (non-interactively) when due.
    private func recheckCredentials(driver: RefreshDriver) {
        var due: [String: [(id: String, last: TimeInterval)]] = [:]
        for id in configuredProfiles.keys.sorted() {
            guard let profile = configuredProfiles[id] else { continue }
            let credentialLess = isCredentialLess(profile)
            let reactive = profile.enabled && loading[id] == nil && recheckDue.contains(id)
            guard credentialLess || reactive else { continue }
            if credentialLess, var binding = bindings[id], !binding.authPaused {
                eligibilityCounts["credentialExpiries", default: 0] += 1
                binding.authPaused = true; binding.pauseCause = .expired; binding.message = pausedMessage
                bindings[id] = binding
            }
            guard driver != .internal, awake else { continue }
            let now = clock.monotonicNow()
            if reactive {
                guard now - (lastLoad[id] ?? -.infinity) >= 30 else { continue }
                due[profile.source.stableID, default: []].append((id, lastLoad[id] ?? -.infinity))
                continue
            }
            if lastLoad[id] == nil { lastLoad[id] = now; if driver != .manual { continue } }
            let last = lastLoad[id] ?? now
            guard driver == .manual || now - last >= recheckInterval else { continue }
            due[profile.source.stableID, default: []].append((id, last))
        }
        var retried = Set<String>()
        if driver != .internal, awake {
            let now = clock.monotonicNow()
            for id in busyRetry.keys.sorted() {
                guard let profile = configuredProfiles[id], profile.enabled, loading[id] == nil,
                      now - (lastLoad[id] ?? -.infinity) >= 30, let clear = busyRetry[id] else { continue }
                busyRetry[id] = nil
                if beginLoad(profile, interactive: false, clearPause: clear, origin: .explicit) {
                    retried.insert(profile.source.stableID); recheckDue.remove(id)
                }
            }
        }
        // One read per source per pass: the oldest last load first, ties by id.
        for source in due.keys.sorted() where !retried.contains(source) {
            for candidate in due[source, default: []].sorted(by: { ($0.last, $0.id) < ($1.last, $1.id) }) {
                guard let profile = configuredProfiles[candidate.id] else { continue }
                if beginLoad(profile, interactive: false, clearPause: false,
                             origin: driver == .wake ? .wakeRecheck : .recheck) {
                    eligibilityCounts["credentialRechecks", default: 0] += 1
                    recheckDue.remove(candidate.id)
                    break
                }
            }
        }
    }

    private func refreshEntities(force: Bool, minimumSuccessAge: TimeInterval?, onlyKey: String?,
                                 driver: RefreshDriver) async {
        guard awake else { return }
        pruneEntities()
        for key in entities.keys {
            if let pending = entities[key]?.pendingThrottle, clock.monotonicNow() - pending.receivedMono >= 60 {
                settleThrottle(key, fingerprint: nil, record: true)
            }
        }
        for (id, held) in replacedThrottle where clock.monotonicNow() - held.pending.receivedMono >= 60 {
            recordThrottle(held.pending, held.provider); replacedThrottle[id] = nil
        }
        recheckCredentials(driver: driver)
        for key in entities.keys.sorted() {
            if let onlyKey, key != onlyKey { continue }
            guard var entity = entities[key], !entity.subscribers.isEmpty, entity.task == nil else { continue }
            let now = clock.monotonicNow()
            guard now >= entity.throttleUntil else { continue }
            let name = entity.provider.rawValue
            let minimum = (driver == .cycle ? policies[name].map { max(30, $0.interval) - 1.5 } : nil) ?? 30
            if !force && now - entity.lastAttempt < minimum { continue }
            if let minimumSuccessAge, entity.successfulInstant.map({ now - $0 < minimumSuccessAge }) == true { continue }
            for id in entity.subscribers {
                if var binding = bindings[id], let expiry = binding.credential.expiresAt,
                   expiry <= clock.wallNow() {
                    if !binding.authPaused {
                        eligibilityCounts["credentialExpiries", default: 0] += 1
                        binding.authPaused = true
                        binding.pauseCause = .expired
                        binding.message = pausedMessage
                        bindings[id] = binding
                    }
                }
            }
            guard let id = entity.subscribers.sorted(by: { a, b in
                let x = bindings[a]?.profile.source.stableID ?? a
                let y = bindings[b]?.profile.source.stableID ?? b
                return x == y ? a < b : x < y
            }).first(where: { bindings[$0]?.authPaused == false }),
                let binding = bindings[id] else { continue }
            entity.epoch = freshEpoch()
            let epoch = entity.epoch
            entity.lastAttempt = now
            entity.dispatchInterval = driver == .cycle ? policies[name]?.interval : nil
            entity.alternateUsed = false
            let dispatchDeadline = entity.throttleUntil
            let transport = self.transport
            let adapter = registry.adapter(for: entity.provider)!
            entity.task = Task {
                let result: Result<HTTPResponse, Error>
                do { result = .success(try await adapter.request(credential: binding.credential, transport: transport)) }
                catch { result = .failure(error) }
                await self.complete(key: key, epoch: epoch, bindingID: id, bindingGeneration: binding.generation,
                                    sourceID: binding.profile.source.stableID, fingerprint: binding.credential.fingerprint,
                                    dispatchDeadline: dispatchDeadline, result: result)
            }
            entities[key] = entity
        }
        publish()
    }

    private func complete(key: String, epoch: Int, bindingID: String, bindingGeneration: Int,
                          sourceID: String, fingerprint: String, dispatchDeadline: TimeInterval,
                          result: Result<HTTPResponse, Error>) async {
        guard var entity = entities[key], entity.epoch == epoch, entity.task != nil else { return }
        let mono = clock.monotonicNow(), wall = clock.wallNow()
        let shownBefore = freshnessDeadline(entity, bindings).map { mono < $0 } ?? false
        entity.task = nil
        let subscriber = entity.subscribers.sorted().first { id in
            guard let candidate = bindings[id] else { return false }
            return !candidate.authPaused && candidate.entityKey == key && candidate.profile.source.stableID == sourceID &&
                   candidate.credential.fingerprint == fingerprint &&
                   (id != bindingID || candidate.generation == bindingGeneration)
        }
        // Entity-level effects of a response apply whatever the subscriber state; only a stored
        // snapshot, merge and the account-mismatch rejection need an eligible current subscriber.
        let eligible = subscriber.flatMap { bindings[$0] }
        switch result {
        case .failure:
            count(entity.provider, "failed")
            entity.health = .failed; entity.message = "Connection unavailable"
            backoff(&entity, now: mono)
        case .success(let response):
            switch response.status {
            case 200:
                guard let binding = eligible else {
                    entities[key] = entity
                    publish()
                    await refreshEntities(force: true, minimumSuccessAge: 10, onlyKey: key, driver: .internal)
                    return
                }
                do {
                    let account = binding.credential.selectedAccountID ?? AccountID("source:" + binding.profile.source.stableID)
                    let snapshot = try UsageDecoder.decode(provider: entity.provider, data: response.body,
                                                           accountID: account, accountLabel: binding.profile.label, now: wall,
                                                           spendResetDay: spendResetDays[entity.provider] ?? .default)
                    if let verified = verifiedAccount(response.body) {
                        if let expected = binding.profile.expectedAccountID, verified != expected {
                            throw CredentialFailure.accountMismatch
                        }
                        if entity.provider.rawValue == "codex", let selected = binding.credential.selectedAccountID,
                           verified != selected { throw CredentialFailure.accountMismatch }
                    }
                    entity.snapshot = snapshot; entity.successfulInstant = mono
                    let name = entity.provider.rawValue
                    entity.freshnessHorizon = policies[name].map { max(90, $0.interval + 20) } ?? 90
                    if let used = entity.dispatchInterval, used == policies[name]?.interval {
                        let held = entities.values.contains { $0.provider == entity.provider && $0.pendingThrottle != nil } ||
                            replacedThrottle.values.contains { $0.provider == entity.provider }
                        _ = policies[name]?.recordClean(now: wall, reductionAllowed: !held)
                    }
                    entity.retryAfterUntil = nil; entity.retention = nil
                    snapshotGeneration += 1
                    entity.snapshotGeneration = snapshotGeneration
                    entity.expirations = SnapshotExpirations()
                    count(entity.provider, snapshot.partial ? "partial" : "success")
                    entity.health = snapshot.partial ? .partial : .healthy
                    entity.message = snapshot.partial ? "Incomplete provider data" : nil
                    entity.failures = 0
                    if entity.throttleUntil <= dispatchDeadline { entity.throttleUntil = 0; entity.retryDate = nil }
                    entities[key] = entity
                    if let verified = verifiedAccount(response.body) { merge(key: key, verified: verified) }
                    publish(); return
                } catch CredentialFailure.accountMismatch {
                    count(entity.provider, "unauthenticated")
                    for id in Array(entity.subscribers) {
                        guard let candidate = bindings[id], candidate.profile.source.stableID == sourceID,
                              candidate.credential.fingerprint == fingerprint else { continue }
                        let kept = rejectedFingerprint[id].map { $0.fingerprint == candidate.credential.fingerprint && $0.serverRejected } ?? false
                        rejectedFingerprint[id] = (candidate.credential.fingerprint, candidate.credential.selectedAccountID,
                                                   candidate.pauseCause == .http401 || kept)
                        bindings[id] = nil
                        entity.subscribers.remove(id)
                        profileFailures[id] = (.unauthenticated, "Configured account does not match session")
                    }
                    entity.health = .unauthenticated
                    entity.message = "Configured account does not match session"
                    if let pending = entity.pendingThrottle,
                       !entity.subscribers.contains(where: { bindings[$0]?.credential.fingerprint == pending.fingerprint }) {
                        recordThrottle(pending, entity.provider); entity.pendingThrottle = nil
                    }
                    if entity.subscribers.isEmpty {
                        entity.epoch = freshEpoch()
                        entity.snapshot = nil
                        entity.successfulInstant = nil; entity.retention = nil
                        entity.snapshotGeneration = nil
                        entity.expirations = SnapshotExpirations()
                    }
                } catch {
                    count(entity.provider, "failed")
                    entity.health = .failed; entity.message = "Provider response unavailable"
                    backoff(&entity, now: mono)
                }
            case 401, 403:
                var marked = false
                for id in entity.subscribers {
                    guard var candidate = bindings[id], candidate.credential.fingerprint == fingerprint else { continue }
                    marked = true
                    if reactiveRecheck { recheckDue.insert(id) }
                    candidate.pauseCause = .http401
                    if !candidate.authPaused { candidate.authPaused = true; candidate.message = pausedMessage }
                    bindings[id] = candidate
                }
                if eligible == nil && !marked {
                    entities[key] = entity
                    publish()
                    await refreshEntities(force: true, minimumSuccessAge: 10, onlyKey: key, driver: .internal)
                    return
                }
                count(entity.provider, "unauthenticated")
                entity.health = .unauthenticated; entity.message = "Authentication required"
                for id in entity.subscribers.sorted() {
                    guard var candidate = bindings[id], !candidate.authPaused,
                          let expiry = candidate.credential.expiresAt, expiry <= wall else { continue }
                    eligibilityCounts["credentialExpiries", default: 0] += 1
                    candidate.authPaused = true; candidate.pauseCause = .expired; candidate.message = pausedMessage
                    bindings[id] = candidate
                }
                if !entity.alternateUsed,
                   let alternate = entity.subscribers.sorted(by: { a, b in
                       let x = bindings[a]?.profile.source.stableID ?? a
                       let y = bindings[b]?.profile.source.stableID ?? b
                       return x == y ? a < b : x < y
                   }).first(where: { bindings[$0]?.authPaused == false && bindings[$0]?.credential.fingerprint != fingerprint }),
                   let other = bindings[alternate], mono >= entity.throttleUntil {
                    entity.alternateUsed = true; entity.dispatchInterval = nil
                    let alternateDeadline = entity.throttleUntil
                    entity.epoch = freshEpoch()
                    let nextEpoch = entity.epoch
                    let transport = self.transport
                    let adapter = registry.adapter(for: entity.provider)!
                    entity.task = Task {
                        let retry: Result<HTTPResponse, Error>
                        do { retry = .success(try await adapter.request(credential: other.credential, transport: transport)) }
                        catch { retry = .failure(error) }
                        await self.complete(key: key, epoch: nextEpoch, bindingID: alternate,
                                            bindingGeneration: other.generation,
                                            sourceID: other.profile.source.stableID,
                                            fingerprint: other.credential.fingerprint,
                                            dispatchDeadline: alternateDeadline, result: retry)
                    }
                }
            case 429:
                count(entity.provider, "throttled")
                entity.health = .throttled; entity.message = "Provider throttled"
                backoff(&entity, now: mono)
                let parsed = response.headers["retry-after"].flatMap { retryDelay($0, wall: wall) }
                if let delay = parsed {
                    entity.throttleUntil = max(entity.throttleUntil, mono + delay)
                    entity.retryAfterUntil = max(entity.retryAfterUntil ?? 0, mono + delay)
                }
                entity.retryDate = wall.addingTimeInterval(max(0, entity.throttleUntil - mono))
                latchRetention(&entity, shown: shownBefore, interval: policies[entity.provider.rawValue]?.interval)
                if policies[entity.provider.rawValue] != nil {
                    let received: PendingThrottle = (receivedWall: wall, receivedMono: mono, retryAfter: parsed, fingerprint: fingerprint, id: freshEpoch())
                    if !reactiveRecheck { recordThrottle(received, entity.provider) }
                    else { if let older = entity.pendingThrottle { recordThrottle(older, entity.provider) }; entity.pendingThrottle = received }
                }
                if reactiveRecheck {
                    for id in entity.subscribers where bindings[id]?.credential.fingerprint == fingerprint { recheckDue.insert(id) }
                }
            default:
                count(entity.provider, "unavailable")
                entity.health = .unavailable; entity.message = "Provider unavailable"
                backoff(&entity, now: mono)
            }
        }
        entities[key] = entity
        publish()
        if eligible == nil && entity.task == nil {
            await refreshEntities(force: true, minimumSuccessAge: 10, onlyKey: key, driver: .internal)
        }
    }
    private func count(_ provider: ProviderID, _ outcome: String) {
        outcomeCounts[provider.rawValue, default: [:]][outcome, default: 0] += 1
        // Every outcome other than success, partial and throttled breaks the clean streak.
        if ["failed", "unauthenticated", "unavailable"].contains(outcome) { policies[provider.rawValue]?.recordOther() }
    }
    public func statistics() -> [String: [String: Int]] {
        var result = outcomeCounts
        let wall = clock.wallNow(), mono = clock.monotonicNow()
        updateEligibility(wall: wall, mono: mono)
        var status = eligibilityCounts
        let eligible = defaultWorkloadEligible(wall: wall, mono: mono)
        status["eligible"] = eligible ? 1 : 0
        status["processID"] = Int(getpid())
        status["observedAtContinuousNanoseconds"] = Int(mono * 1_000_000_000)
        status["validUntilContinuousNanoseconds"] = 0
        status["validUntilWallMilliseconds"] = 0
        if eligible {
            var deadline = TimeInterval.infinity
            var wallExpiry: Date?
            for id in ["codex-default", "claude-default"] {
                guard let binding = bindings[id], let entity = entities[binding.entityKey],
                      let success = entity.successfulInstant else { continue }
                deadline = min(deadline, success + entity.freshnessHorizon)
                if let expiry = binding.credential.expiresAt {
                    deadline = min(deadline, mono + expiry.timeIntervalSince(wall))
                    wallExpiry = min(wallExpiry ?? expiry, expiry)
                }
            }
            if deadline.isFinite {
                status["validUntilContinuousNanoseconds"] = Int(deadline * 1_000_000_000)
            }
            if let wallExpiry {
                status["validUntilWallMilliseconds"] = Int(wallExpiry.timeIntervalSince1970 * 1000)
            }
        }
        result["__eligibility"] = status
        return result
    }
    private func defaultWorkloadEligible(wall: Date, mono: TimeInterval) -> Bool {
        guard awake, configuredProfiles.values.filter(\.enabled).count == 2,
              let codex = configuredProfiles["codex-default"],
              let claude = configuredProfiles["claude-default"],
              codex.enabled, claude.enabled,
              codex.providerID == "codex", claude.providerID == "claude",
              codex.source == .codexFile(CredentialStore.defaultCodexPath),
              claude.source == .claudeDefaultDiscovery,
              loading["codex-default"] == nil, loading["claude-default"] == nil else { return false }
        for id in ["codex-default", "claude-default"] {
            guard let binding = bindings[id], !binding.authPaused,
                  let entity = entities[binding.entityKey], entity.subscribers.contains(id),
                  entity.health == .healthy, entity.snapshot != nil,
                  let success = entity.successfulInstant, mono < success + entity.freshnessHorizon,
                  entity.throttleUntil <= mono,
                  binding.credential.expiresAt.map({ $0 > wall }) ?? true else { return false }
        }
        return true
    }
    private func updateEligibility(wall: Date, mono: TimeInterval) {
        let eligible = defaultWorkloadEligible(wall: wall, mono: mono)
        if wasEligible && !eligible { eligibilityCounts["violations", default: 0] += 1 }
        wasEligible = eligible
    }
    func retainedEntityCount() -> Int { entities.count }
    func isAttached(_ profileID: String) -> Bool {
        guard let binding = bindings[profileID], let entity = entities[binding.entityKey] else { return false }
        return !binding.authPaused && entity.subscribers.contains(profileID)
    }
    func throttleDeadline(for profileID: String) -> TimeInterval? {
        guard let binding = bindings[profileID] else { return nil }
        return entities[binding.entityKey]?.throttleUntil
    }
    func presentationActionState(for profileID: String) -> PresentationActionState? {
        guard let binding = bindings[profileID], let entity = entities[binding.entityKey] else { return nil }
        return PresentationActionState(bindingGeneration: binding.generation, entityEpoch: entity.epoch,
                                       snapshotGeneration: entity.snapshotGeneration,
                                       hasCachedSnapshot: entity.snapshot != nil,
                                       hasInFlightRequest: entity.task != nil,
                                       authPaused: binding.authPaused, throttleUntil: entity.throttleUntil,
                                       health: entity.health)
    }

    private func backoff(_ entity: inout Entity, now: TimeInterval) {
        entity.retryDate = nil
        entity.failures += 1
        let delay = min(900.0, 30.0 * pow(2.0, Double(min(entity.failures - 1, 5))))
        entity.throttleUntil = max(entity.throttleUntil, now + delay)
    }
    private func retryDelay(_ value: String, wall: Date) -> TimeInterval? {
        if let seconds = Double(value), seconds.isFinite, seconds >= 0 { return seconds }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = format.date(from: value) { return max(0, date.timeIntervalSince(wall)) }
        return nil
    }
    private func verifiedAccount(_ data: Data) -> AccountID? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = (root["account_id"] ?? root["accountId"]) as? String, !id.isEmpty else { return nil }
        return AccountID(id)
    }
    private func merge(key: String, verified: AccountID) {
        guard var entity = entities[key] else { return }
        entity.snapshot?.accountID = verified
        entity.selectedAccountID = verified
        let target = entity.provider.rawValue + "|verified|" + verified.rawValue
        if target == key { return }
        if var existing = entities[target] {
            existing.task?.cancel()
            existing.task = nil
            existing.epoch = freshEpoch()
            if entity.throttleUntil > existing.throttleUntil { existing.retryDate = entity.retryDate }
            existing.throttleUntil = max(existing.throttleUntil, entity.throttleUntil)
            existing.failures = max(existing.failures, entity.failures)
            existing.lastAttempt = max(existing.lastAttempt, entity.lastAttempt)
            existing.retryAfterUntil = [existing.retryAfterUntil, entity.retryAfterUntil].compactMap { $0 }.max()
            if (entity.successfulInstant ?? -.infinity) > (existing.successfulInstant ?? -.infinity) {
                existing.snapshot = entity.snapshot; existing.successfulInstant = entity.successfulInstant
                existing.snapshotGeneration = entity.snapshotGeneration
                existing.expirations = entity.expirations
                existing.health = entity.health; existing.message = entity.message
                existing.retention = entity.retention; existing.freshnessHorizon = entity.freshnessHorizon
            }
            if let mine = entity.pendingThrottle {
                if let theirs = existing.pendingThrottle {
                    let mineIsNewer = mine.receivedMono > theirs.receivedMono
                    recordThrottle(mineIsNewer ? theirs : mine, existing.provider)
                    existing.pendingThrottle = mineIsNewer ? mine : theirs
                } else { existing.pendingThrottle = mine }
            }
            latchRetention(&existing, shown: freshnessDeadline(existing, bindings).map { clock.monotonicNow() < $0 } ?? false,
                           interval: policies[existing.provider.rawValue]?.interval)
            existing.subscribers.formUnion(entity.subscribers)
            entity.task?.cancel(); entity.epoch = freshEpoch()
            entities[key] = nil; entities[target] = existing
        } else {
            entity.key = target; entities[key] = nil; entities[target] = entity
        }
        for id in entity.subscribers { bindings[id]?.entityKey = target }
    }

    public func sleep() {
        if awake { eligibilityCounts["sleepEvents", default: 0] += 1 }
        awake = false
        tickTask?.cancel(); tickTask = nil
        for (id, pending) in loading {
            if !pending.4.isRecheck { sleepRevalidation[id] = (pending.1, pending.3) }
            pending.2.cancel()
        }
        loading.removeAll()
        for key in entities.keys {
            entities[key]?.epoch = freshEpoch()
            entities[key]?.task?.cancel()
            entities[key]?.task = nil
        }
        publish()
    }
    public func wake() async {
        awake = true
        let pending = sleepRevalidation
        sleepRevalidation.removeAll()
        for (id, entry) in pending where configuredProfiles[id] == entry.0 && entry.0.enabled {
            beginLoad(entry.0, interactive: false, clearPause: entry.1)
        }
        publish()
        await refresh(force: true, driver: .wake)
    }
    public func clockChanged() {
        eligibilityCounts["clockChanges", default: 0] += 1
        publish()
    }
    public func dropdownOpened() async { await refresh(force: true, minimumSuccessAge: 10, driver: .dropdown) }
    public func stop() {
        stopped = true
        recheckDue.removeAll(); busyRetry.removeAll()
        terminateChildren?()
        sleep()
        for key in entities.keys {
            entities[key]?.snapshot = nil
            entities[key]?.snapshotGeneration = nil
            entities[key]?.expirations = SnapshotExpirations()
            entities[key]?.retention = nil
            entities[key]?.retryAfterUntil = nil
        }
        for pending in loading.values { pending.2.cancel() }
        loading.removeAll()
        for continuation in changeContinuations.values { continuation.finish() }
        changeContinuations.removeAll()
    }
    @discardableResult public func settle() async -> Bool {
        // A completion can schedule a failover request, and a credential load can
        // attach another profile after an earlier request has completed. Observe
        // the actor's state until all work has actually finished.
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if loading.isEmpty && entities.values.allSatisfy({ $0.task == nil }) {
                await Task.yield()
                if loading.isEmpty && entities.values.allSatisfy({ $0.task == nil }) { return true }
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return false
    }

    private func processExpirations(wall: Date) {
        for key in entities.keys {
            guard var entity = entities[key], let snapshot = entity.snapshot else { continue }
            for metric in snapshot.metrics where metric.resetsAt.map({ wall >= $0 }) == true {
                entity.expirations.metrics.insert(metric.id)
            }
            for (index, balance) in snapshot.balances.enumerated() where balance.expiresAt.map({ wall >= $0 }) == true {
                entity.expirations.balances.insert(index)
            }
            for (index, credit) in (snapshot.resetCredits?.details ?? []).enumerated() where credit.expiresAt.map({ wall >= $0 }) == true {
                entity.expirations.credits.insert(index)
            }
            entities[key] = entity
        }
    }

    public func observePresentationExpirations(_ seen: [Int: SnapshotExpirations]) {
        var changed = false
        for key in entities.keys {
            guard var entity = entities[key], let id = entity.snapshotGeneration,
                  let received = seen[id] else { continue }
            let previous = entity.expirations
            entity.expirations.formUnion(received)
            if entity.expirations != previous { changed = true }
            entities[key] = entity
        }
        if changed { publish() }
    }

    /// A local presentation query. It changes no fetch, binding, or throttle state.
    public func displayOnly() -> MonitorDisplay { display() }

    public func display() -> MonitorDisplay {
        let wall = clock.wallNow(), mono = clock.monotonicNow()
        processExpirations(wall: wall)
        displayRevision &+= 1
        var rows: [ProfileDisplay] = [], snapshots: [UsageSnapshot] = []
        var ages: [String: TimeInterval] = [:]
        var proof: [String: (TimeInterval, Int, SnapshotExpirations, TimeInterval)] = [:]
        var next: TimeInterval?
        let orderedBindings = bindings.values.sorted { $0.profile.id < $1.profile.id }
        var primary: [String: Binding] = [:]
        for binding in orderedBindings {
            if primary[binding.entityKey] == nil || (primary[binding.entityKey]?.authPaused == true && !binding.authPaused) {
                primary[binding.entityKey] = binding
            }
        }
        for binding in orderedBindings {
            guard let entity = entities[binding.entityKey] else { continue }
            if !binding.authPaused, let expiry = binding.credential.expiresAt,
               let deadline = absoluteDisplayDeadline(expiry, wallNow: wall, monotonicNow: mono) {
                next = min(next ?? .infinity, deadline)
            }
            let age = entity.successfulInstant.map { max(0, mono - $0) }
            let deadline = freshnessDeadline(entity, bindings)
            let stale = deadline.map { mono >= $0 } ?? false
            var health = binding.authPaused ? Health.unauthenticated : entity.health
            if stale, !binding.authPaused,
               (health == .healthy || health == .partial) { health = .stale }
            let retryLabel: String?
            if let retryDate = entity.retryDate {
                if let supported = displayableResetDate(retryDate) {
                    retryLabel = "Retry after " + DateFormatter.localizedString(from: supported, dateStyle: .short, timeStyle: .short)
                } else { retryLabel = "Retry time unavailable" }
            } else { retryLabel = nil }
            var statusMessage = binding.message ?? retryLabel ?? entity.message
            if stale {
                statusMessage = [statusMessage, "Cached usage stale"].compactMap { $0 }.joined(separator: "; ")
            }
            if let owner = primary[binding.entityKey], owner.profile.id != binding.profile.id {
                let aliasMessage = "Alias of " + owner.profile.label + (statusMessage.map { "; " + $0 } ?? "")
                rows.append(ProfileDisplay(profile: binding.profile, snapshot: nil, health: health,
                                           message: aliasMessage, fetchedAge: age,
                                           freshnessDeadline: deadline,
                                           snapshotGeneration: entity.snapshotGeneration,
                                           expirations: entity.expirations, fetchedInstant: entity.successfulInstant,
                                           aliasOf: owner.profile.id))
                continue
            }
            if var snapshot = entity.snapshot {
                snapshot.accountLabel = binding.profile.label
                rows.append(ProfileDisplay(profile: binding.profile, snapshot: snapshot, health: health,
                                           message: statusMessage, fetchedAge: age,
                                           freshnessDeadline: deadline,
                                           snapshotGeneration: entity.snapshotGeneration,
                                           expirations: entity.expirations, fetchedInstant: entity.successfulInstant))
                var rankable = snapshot
                rankable.metrics.removeAll { entity.expirations.metrics.contains($0.id) }
                snapshots.append(rankable)
                let key = snapshot.providerID.rawValue + "\u{1f}" + snapshot.accountID.rawValue
                let shift = deadline.map { $0 - ((entity.successfulInstant ?? 0) + 90) } ?? 0
                ages[key] = age.map { max(0, $0 - shift) }
                if proof[key] == nil, let deadline, let instant = entity.successfulInstant, let id = entity.snapshotGeneration {
                    proof[key] = (deadline, id, entity.expirations, instant + entity.freshnessHorizon)
                }
                if let deadline, mono < deadline {
                    next = min(next ?? .infinity, deadline)
                    for metric in snapshot.metrics {
                        if let reset = metric.resetsAt,
                           !entity.expirations.metrics.contains(metric.id),
                           let deadline = absoluteDisplayDeadline(reset, wallNow: wall, monotonicNow: mono) {
                            next = min(next ?? .infinity, deadline)
                        }
                    }
                }
                for (index, balance) in snapshot.balances.enumerated() {
                    if let expiry = balance.expiresAt,
                       !entity.expirations.balances.contains(index),
                       let deadline = absoluteDisplayDeadline(expiry, wallNow: wall, monotonicNow: mono) {
                        next = min(next ?? .infinity, deadline)
                    }
                }
                for (index, credit) in (snapshot.resetCredits?.details ?? []).enumerated() {
                    if let expiry = credit.expiresAt,
                       !entity.expirations.credits.contains(index),
                       let deadline = absoluteDisplayDeadline(expiry, wallNow: wall, monotonicNow: mono) {
                        next = min(next ?? .infinity, deadline)
                    }
                }
            } else {
                rows.append(ProfileDisplay(profile: binding.profile, snapshot: nil, health: health,
                                           message: statusMessage, fetchedAge: nil))
            }
        }
        for (id, failure) in profileFailures {
            if let profile = configuredProfile(id) {
                rows.append(ProfileDisplay(profile: profile, snapshot: nil, health: failure.0, message: failure.1, fetchedAge: nil))
            }
        }
        let candidates = rankMetrics(snapshots, wallNow: wall, elapsedAges: ages, maximumCount: 8)
            .compactMap { ranked -> PresentationCandidate? in
                let key = ranked.providerID.rawValue + "\u{1f}" + ranked.accountID.rawValue
                guard let (deadline, id, expired, nominal) = proof[key],
                      !expired.metrics.contains(ranked.metric.id) else { return nil }
                return PresentationCandidate(metric: ranked, freshnessDeadline: deadline, snapshotGeneration: id,
                                             nominalDeadline: nominal)
            }
        return MonitorDisplay(profiles: rows.sorted { ($0.profile.providerID.rawValue, $0.profile.id) < ($1.profile.providerID.rawValue, $1.profile.id) },
                              candidates: candidates, revision: displayRevision, nextDisplayDeadline: next, polling: policies,
                              nudgeAttempts: lastNudgeWall)
    }
    private func configuredProfile(_ id: String) -> AccountProfile? { configuredProfiles[id] }
    private func sourceMatches(_ profile: AccountProfile) -> Bool {
        switch (profile.providerID.rawValue, profile.source) {
        case ("codex", .codexFile(_)), ("claude", .claudeFile(_)), ("claude", .claudeDefaultDiscovery),
             ("cursor", .cursorDefaultDiscovery): return true
        default: return false
        }
    }
    private func armTick(_ deadline: TimeInterval?) {
        tickTask?.cancel(); tickTask = nil
        guard awake, let deadline, deadline.isFinite else { return }
        beforeDisplayArm?()
        let now = clock.monotonicNow()
        guard now.isFinite else { return }
        guard deadline > now else {
            if !crossedDeadlineQueued {
                crossedDeadlineQueued = true
                Task {
                    await Task.yield()
                    self.crossedDeadlineQueued = false
                    self.publish()
                }
            }
            return
        }
        guard let wait = DisplayWaitPolicy.interval(deadline: deadline, now: now) else { return }
        tickTask = Task {
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self.publish() }
        }
    }
}

private let pausedMessage = "Session expired or rejected; resumes automatically after the provider app signs in again"
private let suspendedMessage = "Keychain read did not finish; answer any Keychain dialog, then choose Connect / Authorize"
private let deniedMessage = "Keychain access unavailable; choose Connect / Authorize"
private let nudgingMessage = "Running claude to renew the session"
private let nudgeFailedMessage = "claude exited without renewing the session; run claude to sign in"
private let nudgeMissingMessage = "claude command not found; run claude to sign in"
private let pausedFamily: Set<String> = [pausedMessage, nudgingMessage, nudgeFailedMessage, nudgeMissingMessage]

private func credentialMessage(_ error: Error) -> String {
    switch error {
    case CredentialFailure.expired: return pausedMessage
    case CredentialFailure.keychainDenied: return deniedMessage
    case CredentialFailure.accountMismatch: return "Configured account does not match session"
    default: return "Credential source unavailable"
    }
}
