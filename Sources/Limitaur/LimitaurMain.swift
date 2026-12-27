import AppKit
import SwiftUI
import LimitaurCore
import Darwin
import CoreFoundation

private func output(_ value: Any) {
    guard JSONSerialization.isValidJSONObject(value),
          let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
          let text = String(data: data, encoding: .utf8) else { return }
    print(text)
}
private func fail() -> Never {
    try? FileHandle.standardError.write(contentsOf: Data("Invalid diagnostic input\n".utf8))
    exit(2)
}
private func timestamp(_ date: Date?) -> Any { date?.timeIntervalSince1970 ?? NSNull() }
private func fixtureObject(_ snapshot: UsageSnapshot) -> [String: Any] {
    ["providerID": snapshot.providerID.rawValue,
     "metrics": snapshot.metrics.map { ["id": $0.id, "label": $0.label,
                                        "usedPercent": $0.usedPercent as Any? ?? NSNull(),
                                        "resetsAt": timestamp($0.resetsAt),
                                        "conflictingObservations": $0.conflictingObservations.map { observations in
                                            observations.map { ["usedPercent": $0.usedPercent, "resetsAt": timestamp($0.resetsAt)] }
                                        } as Any? ?? NSNull()] as [String: Any] },
     "balances": snapshot.balances.map { ["label": $0.label,
                                          "remaining": $0.remaining.map { "\($0)" } as Any? ?? NSNull(),
                                          "currency": $0.currency as Any? ?? NSNull(),
                                          "unlimited": $0.unlimited, "expiresAt": timestamp($0.expiresAt)] as [String: Any] },
     "informationalAmounts": snapshot.informationalAmounts.map {
         ["label": $0.label, "amount": "\($0.amount)", "currency": $0.currency]
     },
     "resetCredits": snapshot.resetCredits.map { summary in
         ["availableCount": summary.availableCount as Any? ?? NSNull(),
          "applicableCount": summary.applicableCount as Any? ?? NSNull(),
          "details": summary.details.map { $0.map { ["id": $0.id, "label": $0.label, "expiresAt": timestamp($0.expiresAt)] as [String: Any] } } as Any? ?? NSNull()] as [String: Any]
     } as Any? ?? NSNull(),
     "partial": snapshot.partial, "warnings": snapshot.warnings]
}

private final class LiveResults: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: [String: Any]] = [:]
    func put(_ provider: ProviderID, _ value: [String: Any]) {
        lock.lock(); values[provider.rawValue] = value; lock.unlock()
    }
    func get(_ provider: ProviderID) -> [String: Any]? {
        lock.lock(); defer { lock.unlock() }; return values[provider.rawValue]
    }
}

private func unavailable(_ provider: ProviderID) -> [String: Any] {
    ["providerID": provider.rawValue, "status": "unavailable", "metricCount": NSNull(),
     "balanceCount": NSNull(), "resetMetadataAvailable": NSNull()]
}

private func checkLive() {
    let store = CredentialStore(), transport = NativeHTTPTransport()
    let profiles: [(ProviderID, CredentialSource)] = [
        ("codex", .codexFile(CredentialStore.defaultCodexPath)),
        ("claude", .claudeDefaultDiscovery),
        ("cursor", .cursorDefaultDiscovery)
    ]
    let registry = ProviderRegistry()
    let group = DispatchGroup()
    let results = LiveResults()
    for (provider, source) in profiles {
        group.enter()
        Task.detached {
            defer { group.leave() }
            do {
                let credential = try store.load(source, now: Date())
                guard let adapter = registry.adapter(for: provider) else { throw TransportFailure.unsupportedProvider }
                let response = try await adapter.request(credential: credential, transport: transport)
                if response.status == 200 {
                    let snapshot = try UsageDecoder.decode(provider: provider, data: response.body,
                                                           accountID: credential.selectedAccountID ?? "local")
                    results.put(provider, ["providerID": provider.rawValue,
                                           "status": snapshot.partial ? "partial" : "success",
                                           "metricCount": snapshot.metrics.count,
                                           "balanceCount": snapshot.balances.count,
                                           "resetMetadataAvailable": snapshot.resetCredits != nil])
                } else {
                    results.put(provider, ["providerID": provider.rawValue,
                                           "status": response.status == 401 || response.status == 403 ? "unauthenticated" :
                                           response.status == 429 ? "throttled" : "unavailable",
                                           "metricCount": NSNull(), "balanceCount": NSNull(),
                                           "resetMetadataAvailable": NSNull()])
                }
            } catch {
                results.put(provider, unavailable(provider))
            }
        }
    }
    _ = group.wait(timeout: .now() + 35)
    output(profiles.map { results.get($0.0) ?? unavailable($0.0) })
}

@MainActor private func png(_ view: NSView, path: String, appearance: NSAppearance) throws {
    let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = appearance
    window.contentView = view
    view.appearance = appearance
    view.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    bitmap.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let data = bitmap.representation(using: .png, properties: [:])!
    try data.write(to: URL(fileURLWithPath: path), options: .atomic)
}

@MainActor private func renderDemo(_ directory: String) throws {
    _ = NSApplication.shared
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var sample = [
        UsageSnapshot(providerID: "codex", accountID: "demo-a", accountLabel: "Demo", fetchedAt: now,
                      metrics: [UsageMetric(id: "session", label: "Session", usedPercent: 25, resetsAt: now.addingTimeInterval(3600)),
                                UsageMetric(id: "weekly", label: "Weekly", usedPercent: 85, resetsAt: now.addingTimeInterval(86400))],
                      balances: [CreditBalance(label: "Provider credits", remaining: Decimal(4))],
                      resetCredits: ResetCreditSummary(availableCount: 2, applicableCount: 1, details: nil)),
        UsageSnapshot(providerID: "claude", accountID: "demo-b", accountLabel: "Demo", fetchedAt: now,
                      metrics: [UsageMetric(id: "weekly_scoped:fable", label: "Fable", usedPercent: 98, resetsAt: now.addingTimeInterval(7200))])
    ]
    for index in 0..<6 {
        sample.append(UsageSnapshot(providerID: index.isMultiple(of: 2) ? "codex" : "claude",
                                    accountID: AccountID("demo-extra-\(index)"), accountLabel: "Demo \(index + 1)", fetchedAt: now,
                                    metrics: [UsageMetric(id: "extra-\(index)", label: "Window \(index + 1)",
                                                          usedPercent: Double(10 + index * 7), resetsAt: now.addingTimeInterval(7200))]))
    }
    let selected = rankMetrics(sample, wallNow: now, maximumCount: 8)
    let rows = sample.enumerated().map { index, snapshot in
        ProfileDisplay(profile: AccountProfile(id: snapshot.accountID.rawValue, providerID: snapshot.providerID,
                                               label: snapshot.accountLabel, source: snapshot.providerID == "codex" ? .codexFile("/demo") : .claudeFile("/demo")),
                       snapshot: snapshot, health: .healthy, message: nil, fetchedAge: 0,
                       freshnessDeadline: 190, snapshotGeneration: index + 1)
    }
    let identities = Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (String, Int)? in
        guard let snapshot = row.snapshot, let generation = row.snapshotGeneration else { return nil }
        return (snapshot.providerID.rawValue + "\u{1f}" + snapshot.accountID.rawValue, generation)
    })
    let candidates = selected.compactMap { metric -> PresentationCandidate? in
        guard let generation = identities[metric.providerID.rawValue + "\u{1f}" + metric.accountID.rawValue] else { return nil }
        return PresentationCandidate(metric: metric, freshnessDeadline: 190, snapshotGeneration: generation)
    }
    let display = MonitorDisplay(profiles: rows, candidates: candidates, revision: 1, nextDisplayDeadline: nil)
    for theme in ["light", "dark"] {
        let appearance = NSAppearance(named: theme == "light" ? .aqua : .darkAqua)!
        for count in [1, 3, 5, 8] {
            var observed: [Int: SnapshotExpirations] = [:]
            let projection = projectDisplay(display, count: count, wallNow: now, monotonicNow: 100,
                                            observations: &observed)
            let bars = RingView(frame: NSRect(x: 0, y: 0, width: RingView.statusWidth(for: count), height: 24))
            bars.count = count; bars.selected = projection.selected
            bars.resetElapsedFractions = projection.resetElapsedFractions
            try png(bars, path: directory + "/bars-\(count)-\(theme).png", appearance: appearance)
            if count == 3 {
                let current = RingView.layout
                defer { RingView.layout = current }
                for (layout, name) in [(RingView.Layout.jar, "jar"), (.beside, "beside"), (.logo, "logo")] {
                    RingView.layout = layout
                    for (backdrop, white) in [("plain", theme == "light" ? 0.93 : 0.13), ("highlighted", theme == "light" ? 0.72 : 0.5)] {
                        let preview = RingView(frame: NSRect(x: 0, y: 0, width: RingView.statusWidth(for: 3), height: 24))
                        preview.count = 3; preview.selected = projection.selected
                        preview.resetElapsedFractions = projection.resetElapsedFractions
                        let container = NSView(frame: preview.frame)
                        container.wantsLayer = true
                        container.layer?.backgroundColor = NSColor(calibratedWhite: white, alpha: 1).cgColor
                        container.addSubview(preview)
                        try png(container, path: directory + "/layout-\(name)-\(backdrop)-\(theme).png", appearance: appearance)
                    }
                }
            }
            if count == 3 { try png(bars, path: directory + "/rings-\(theme).png", appearance: appearance) }
            let empty = RingView(frame: NSRect(x: 0, y: 0, width: RingView.statusWidth(for: count), height: 24))
            empty.count = count; empty.unavailableProviders = ["claude", "codex"]; empty.signInProviders = ["claude"]
            try png(empty, path: directory + "/bars-\(count)-empty-stale-\(theme).png", appearance: appearance)
            if count == 3 { try png(empty, path: directory + "/empty-stale-\(theme).png", appearance: appearance) }
            let zeroSnapshot = UsageSnapshot(providerID: "codex", accountID: "demo-zero", accountLabel: "Demo",
                                             fetchedAt: now, metrics: [UsageMetric(id: "zero", label: "Known zero", usedPercent: 0)])
            let zero = RingView(frame: NSRect(x: 0, y: 0, width: RingView.statusWidth(for: count), height: 24))
            zero.count = count; zero.selected = [RankedMetric(snapshot: zeroSnapshot, metric: zeroSnapshot.metrics[0])]
            try png(zero, path: directory + "/bars-\(count)-zero-\(theme).png", appearance: appearance)
        }
        let old = UsageSnapshot(providerID: "claude", accountID: "demo-old", accountLabel: "Demo", fetchedAt: now,
                                metrics: [29, 86, 97, 11].map { UsageMetric(id: "old-\($0)", label: "Session", usedPercent: Double($0)) })
        for style in StaleStyle.allCases {
            let bars = RingView(frame: NSRect(x: 0, y: 0, width: RingView.statusWidth(for: 4), height: 24))
            bars.count = 4; bars.selected = old.metrics.map { RankedMetric(snapshot: old, metric: $0) }; bars.staleSlots = [true, true, true, false]; bars.staleStyle = style
            try png(bars, path: directory + "/stale-\(style.rawValue)-\(theme).png", appearance: appearance)
        }
        let cursor = UsageSnapshot(providerID: "cursor", accountID: "demo-c", accountLabel: "Demo", fetchedAt: now,
                                   metrics: [UsageMetric(id: "spend", label: "Monthly spend", usedPercent: 2,
                                                         resetsAt: now.addingTimeInterval(12 * 86400))],
                                   informationalAmounts: [InformationalAmount(label: "Spent this cycle", amount: Decimal(string: "86.14")!, currency: "USD"),
                                                          InformationalAmount(label: "Spend limit", amount: Decimal(5000), currency: "USD")])
        let cursorRow = ProfileDisplay(profile: AccountProfile(id: "demo-c", providerID: "cursor", label: "Demo", source: .cursorDefaultDiscovery),
                                       snapshot: cursor, health: .healthy, message: nil, fetchedAge: 0)
        // Few and short enough cards that the Cursor card fits the visible height; the stale render
        // keeps the earned-reset lines.
        let codex = UsageSnapshot(providerID: "codex", accountID: "demo-a", accountLabel: "Demo", fetchedAt: now,
                                  metrics: sample[0].metrics, balances: sample[0].balances)
        let codexRow = ProfileDisplay(profile: rows[0].profile, snapshot: codex, health: .healthy, message: nil, fetchedAge: 0)
        let groupedRows = [codexRow, rows[1], cursorRow].sorted {
            ($0.profile.providerID.rawValue, $0.profile.id) <
            ($1.profile.providerID.rawValue, $1.profile.id)
        }
        try renderDropdown(groupedRows, now: now, path: directory + "/dropdown-\(theme).png", appearance: appearance)
        let staleRow = ProfileDisplay(profile: AccountProfile(id: "codex-stale", providerID: "codex", label: "Demo",
                                                            source: .codexFile("/demo")),
                                      snapshot: sample[0], health: .stale, message: "Connection unavailable", fetchedAge: 120)
        let unavailableRow = ProfileDisplay(profile: AccountProfile(id: "claude-unavailable", providerID: "claude", label: "Demo",
                                                                  source: .claudeFile("/demo")),
                                            snapshot: nil, health: .unavailable, message: "Provider unavailable", fetchedAge: nil)
        try renderDropdown([staleRow, unavailableRow], now: now, path: directory + "/dropdown-empty-stale-\(theme).png", appearance: appearance)
        try renderDropdown([], now: now, demo: false, path: directory + "/dropdown-empty-\(theme).png", appearance: appearance)
        try renderBudgetDropdown(now: now, path: directory + "/dropdown-budget-\(theme).png", appearance: appearance)
        let settings = demoSettings()
        try hostedPNG(ProvidersSettingsView(model: settings), width: 560,
                      path: directory + "/settings-providers-\(theme).png", appearance: appearance)
        try hostedPNG(GeneralSettingsView(model: settings), width: 560,
                      path: directory + "/settings-general-\(theme).png", appearance: appearance)
    }
}

/// The empty state renders outside demo so it shows its "Open Settings" button.
@MainActor private func renderDropdown(_ rows: [ProfileDisplay], now: Date, demo: Bool = true, path: String,
                                       appearance: NSAppearance) throws {
    let model = DropdownModel()
    model.demo = demo; model.now = now; model.polling = demoPolling; model.rows = rows
    try hostedPNG(DropdownPanel(model: model), width: 360, path: path, appearance: appearance, popoverMaterial: true)
}

/// A shared budget of $5,000.00 at $833.20 (Claude $410.00, Cursor $423.20) above the two member cards.
@MainActor private func renderBudgetDropdown(now: Date, path: String, appearance: NSAppearance) throws {
    let reset = MonthlyResetDay.default.nextReset(after: now), limit = Decimal(5000)
    func amounts(_ spent: Decimal) -> [InformationalAmount] {
        [InformationalAmount(label: "Spent this cycle", amount: spent, currency: "USD"),
         InformationalAmount(label: "Spend limit", amount: limit, currency: "USD")]
    }
    let claudeSpent = Decimal(410), cursorSpent = Decimal(string: "423.20")!
    let claude = UsageSnapshot(providerID: "claude", accountID: "demo-b", accountLabel: "Demo", fetchedAt: now,
                               metrics: [UsageMetric(id: "spend", label: "Monthly spend", usedPercent: 8.2, resetsAt: reset)],
                               informationalAmounts: amounts(claudeSpent),
                               spend: SpendSummary(spent: claudeSpent, limit: limit, currency: "USD", periodEnd: reset))
    let cursor = UsageSnapshot(providerID: "cursor", accountID: "demo-c", accountLabel: "Demo", fetchedAt: now,
                               metrics: [UsageMetric(id: "spend", label: "Monthly spend", usedPercent: 8.464, resetsAt: reset)],
                               informationalAmounts: amounts(cursorSpent),
                               spend: SpendSummary(spent: cursorSpent, limit: limit, currency: "USD", periodEnd: reset))
    let rows = [ProfileDisplay(profile: AccountProfile(id: "claude-default", providerID: "claude", label: "Demo", source: .claudeDefaultDiscovery),
                               snapshot: claude, health: .healthy, message: nil, fetchedAge: 0, freshnessDeadline: 190),
                ProfileDisplay(profile: AccountProfile(id: "cursor-default", providerID: "cursor", label: "Demo", source: .cursorDefaultDiscovery),
                               snapshot: cursor, health: .healthy, message: nil, fetchedAge: 0, freshnessDeadline: 190)]
    let config = SharedBudgetConfig(enabled: true, amount: limit, currency: "USD", members: ["claude", "cursor"], resetDay: .default)
    let model = DropdownModel()
    model.demo = true; model.now = now; model.polling = demoPolling; model.rows = rows
    model.budget = sharedBudget(config, rows: rows, mainProfileIDs: ["claude": "claude-default", "cursor": "cursor-default"],
                                wallNow: now, monotonicNow: 100)
    try hostedPNG(DropdownPanel(model: model), width: 360, path: path, appearance: appearance, popoverMaterial: true)
}

/// Claude on with Keychain and healthy, Codex on and needing sign-in with one other account, Cursor off.
/// The shared budget is on at $5,000.00.
/// Editable with inert callbacks, so the controls render enabled and without the demo footnote.
@MainActor private func demoSettings() -> SettingsModel {
    let profiles = [
        AccountProfile(id: "claude-default", providerID: "claude", label: "Default", source: .claudeDefaultDiscovery),
        AccountProfile(id: "codex-default", providerID: "codex", label: "Default", source: .codexFile("/Users/demo/.codex/auth.json")),
        AccountProfile(id: "codex-work", providerID: "codex", label: "Account 2", source: .codexFile("/Users/demo/work/auth.json"), enabled: false)
    ]
    let model = SettingsModel(profiles: profiles, indicatorCount: 3, nudgeEnabled: true, editable: true,
                              budget: SharedBudgetConfig(enabled: true, amount: Decimal(5000), currency: "USD",
                                                         members: ["claude", "cursor"], resetDay: .default),
                              onProfiles: { _ in }, onIndicatorCount: { _ in }, onNudge: { _ in },
                              onConnect: { _ in }, onAbout: {})
    model.updateStatuses([
        ProfileDisplay(profile: profiles[0], snapshot: nil, health: .healthy, message: nil, fetchedAge: 0),
        ProfileDisplay(profile: profiles[1], snapshot: nil, health: .unauthenticated,
                       message: "Session expired or rejected; resumes automatically after the provider app signs in again", fetchedAge: nil)
    ])
    return model
}

/// Lays a SwiftUI view out at `width` and its fitted height, letting state-driven sizing settle first.
/// The dropdown draws on the popover material, so its render puts that material behind it.
@MainActor private func hostedPNG<Content: View>(_ content: Content, width: CGFloat, path: String, appearance: NSAppearance,
                                                 popoverMaterial: Bool = false) throws {
    let host = NSHostingView(rootView: content)
    host.appearance = appearance
    host.frame = NSRect(x: 0, y: 0, width: width, height: 200)
    for _ in 0..<4 {
        host.layoutSubtreeIfNeeded()
        host.setFrameSize(NSSize(width: width, height: max(1, ceil(host.fittingSize.height))))
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    guard popoverMaterial else { return try png(host, path: path, appearance: appearance) }
    let backdrop = NSVisualEffectView(frame: host.frame)
    backdrop.material = .popover; backdrop.state = .active; backdrop.blendingMode = .behindWindow
    backdrop.addSubview(host)
    try png(backdrop, path: path, appearance: appearance)
}

@main struct Main {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if let version = AppVersion.commandLineResponse(args) {
            print(version, terminator: "")
            return
        }
        if args.count >= 2 {
            switch args[1] {
            case "--version": fail()
            case "--check-percent":
                guard args.count == 3 else { fail() }
                let value = Double(args[2])
                output(["severity": severity(value).rawValue, "fill": ringFill(value) as Any? ?? NSNull()])
                return
            case "--inspect-fixture":
                guard args.count == 4, let data = try? Data(contentsOf: URL(fileURLWithPath: args[3])) else { fail() }
                do { output(fixtureObject(try UsageDecoder.decode(provider: ProviderID(args[2]), data: data))) }
                catch { fail() }
                return
            case "--rank-fixture":
                guard (args.count == 5 || args.count == 7), args[3] == "--now", let now = Double(args[4]), now.isFinite else { fail() }
                let count: Int
                if args.count == 7 {
                    guard args[5] == "--count", let supplied = Int(args[6]), (1...8).contains(supplied) else { fail() }
                    count = supplied
                } else { count = 3 }
                guard
                      let data = try? Data(contentsOf: URL(fileURLWithPath: args[2])),
                      let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { fail() }
                var snapshots: [UsageSnapshot] = []
                var ages: [String: TimeInterval] = [:]
                for row in rows {
                    guard let provider = row["providerID"] as? String, let account = row["accountID"] as? String,
                          let fetched = row["fetchedAt"] as? NSNumber,
                          let metricRows = row["metrics"] as? [[String: Any]] else { fail() }
                    let metrics = metricRows.compactMap { metric -> UsageMetric? in
                        guard let id = metric["id"] as? String, let label = metric["label"] as? String else { return nil }
                        let raw = metric["usedPercent"] as? NSNumber
                        let percent = raw.flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.doubleValue }
                        let reset = (metric["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                        return UsageMetric(id: id, label: label, usedPercent: percent, resetsAt: reset)
                    }
                    let snapshot = UsageSnapshot(providerID: ProviderID(provider), accountID: AccountID(account),
                                                 accountLabel: row["accountLabel"] as? String ?? account,
                                                 fetchedAt: Date(timeIntervalSince1970: fetched.doubleValue), metrics: metrics)
                    snapshots.append(snapshot)
                    ages[provider + "\u{1f}" + account] = max(0, now - fetched.doubleValue)
                }
                output(rankMetrics(snapshots, wallNow: Date(timeIntervalSince1970: now), elapsedAges: ages,
                                   maximumCount: count).map {
                    ["providerID": $0.providerID.rawValue, "accountID": $0.accountID.rawValue,
                     "id": $0.metric.id, "usedPercent": $0.metric.usedPercent as Any? ?? NSNull()]
                })
                return
            case "--render-demo":
                guard args.count == 3 else { fail() }
                do { try renderDemo(args[2]) } catch { fail() }
                return
            case "--check-live":
                guard args.count == 2 else { fail() }
                checkLive()
                return
            case "--read-keychain-service":
                guard args.count == 3, args[2] == "Claude Code-credentials" || args[2].hasPrefix("limitaur-probe-") else {
                    try? FileHandle.standardError.write(contentsOf: Data("unsupported service\n".utf8))
                    exit(2)
                }
                let outcome = SecurityToolKeychainReader(service: args[2], registry: ProcessRegistry(),
                                                         suspensions: KeychainSuspensions()).claudeCredentialDetailed(interactive: false)
                switch (outcome.result, outcome.reason) {
                case (.found(let data), _): print("found \(data.count)")
                case (.notFound, _): print("notFound")
                case (_, .exit(let code)): print("denied exit=\(code)")
                case (_, .timeout): print("denied timeout")
                case (_, .signaled): print("denied signaled")
                case (_, .oversized): print("denied oversized")
                default: print("denied launch")
                }
                return
            case "--help":
                guard args.count == 2 else { fail() }
                output(["diagnostics": ["--version", "--demo", "--demo-open-popover", "--demo-light", "--demo-dark",
                                        "--render-demo DIRECTORY", "--check-percent VALUE",
                                        "--inspect-fixture PROVIDER FILE", "--rank-fixture FILE --now UNIX_SECONDS [--count 1...8]",
                                        "--check-live", "--read-keychain-service NAME", "--stats FILE"]])
                return
            case "--demo", "--demo-open-popover", "--demo-light", "--demo-dark":
                guard args.count == 2 else { fail() }
            case "--stats": break
            default: fail()
            }
        }
        let app = NSApplication.shared
        if args.count > 1 && args[1] == "--stats" && args.count != 3 { fail() }
        let demoOptions = ["--demo", "--demo-open-popover", "--demo-light", "--demo-dark"]
        let demo = args.count == 2 && demoOptions.contains(args[1])
        if !demo {
            switch takeInstanceLock(directory: NSHomeDirectory() + "/Library/Application Support/Limitaur") {
            case .held:
                FileHandle.standardError.write(Data("Limitaur is already running\n".utf8))
                exit(3)
            case .unavailable:
                FileHandle.standardError.write(Data("Limitaur cannot take its instance lock; running without it\n".utf8))
            case .acquired: break   // the descriptor stays open for the process lifetime
            }
        }
        let appearance: NSAppearance.Name? = args.count == 2 && args[1] == "--demo-light" ? .aqua :
            args.count == 2 && args[1] == "--demo-dark" ? .darkAqua : nil
        let controller = AppController(demo: demo, demoAppearance: appearance,
                                       statisticsPath: args.count == 3 && args[1] == "--stats" ? args[2] : nil)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
