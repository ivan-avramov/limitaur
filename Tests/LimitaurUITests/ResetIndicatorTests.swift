import AppKit
import SwiftUI
import Synchronization
import Testing
@testable import Limitaur
@testable import LimitaurCore

private let origin = Date(timeIntervalSince1970: 1_800_000_000)
private final class ResetClock: MonitorClock, Sendable {
    let offset = Mutex<TimeInterval>(0)
    func wallNow() -> Date { offset.withLock { origin.addingTimeInterval($0) } }
    func monotonicNow() -> TimeInterval { 100 }
}

private func window(_ id: String, provider: ProviderID = "claude", percent: Double = 55,
                    remaining: TimeInterval? = 3600, duration: TimeInterval? = nil) -> UsageSnapshot {
    let metric = UsageMetric(id: id, label: "Quota \(id)", usedPercent: percent,
                             resetsAt: remaining.map(origin.addingTimeInterval), windowDuration: duration)
    return UsageSnapshot(providerID: provider, accountID: AccountID(id), accountLabel: "Lab",
                         fetchedAt: origin, metrics: [metric])
}

@MainActor private func present(_ windows: [UsageSnapshot], count: Int,
                                clock: ResetClock = ResetClock()) -> (AppController, MonitorDisplay) {
    _ = NSApplication.shared
    let controller = AppController(demo: true, presentationClock: clock)
    controller.selectCount(count)
    var rows: [ProfileDisplay] = [], candidates: [PresentationCandidate] = []
    for (index, snapshot) in windows.enumerated() {
        let profile = rdProfile(snapshot.accountID.rawValue, snapshot.providerID, snapshot.accountLabel, .claudeDefaultDiscovery)
        rows.append(ProfileDisplay(profile: profile, snapshot: snapshot, health: .healthy, message: nil, fetchedAge: 0,
                                   freshnessDeadline: 190, snapshotGeneration: index))
        for metric in snapshot.metrics where metric.usedPercent != nil && metric.conflictingObservations == nil {
            candidates.append(PresentationCandidate(metric: RankedMetric(snapshot: snapshot, metric: metric),
                                                    freshnessDeadline: 190, snapshotGeneration: index, nominalDeadline: 99))
        }
    }
    candidates.sort { ranksBefore($0.metric, $1.metric) }
    let display = MonitorDisplay(profiles: rows, candidates: candidates, revision: 1000, nextDisplayDeadline: nil)
    controller.receiveDisplay(display)
    return (controller, display)
}

// Sample the physical pixels immediately left of each 5 × 18 pt track in the 22 pt menu item.
@MainActor private func tabPixels(_ controller: AppController, slot: Int, dark: Bool = true) -> [CGPoint] {
    let view = controller.statusDrawingView
    view.frame.size = CGSize(width: controller.statusWidth, height: 22)
    view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let scale = Double(rep.pixelsHigh) / 22, edge = 4 + slot * 24
    var lit: [CGPoint] = []
    for x in Int(Double(edge - 4) * scale)..<Int(Double(edge) * scale) {
        for y in 0..<rep.pixelsHigh where (rep.colorAt(x: x, y: rep.pixelsHigh - 1 - y)?.alphaComponent ?? 0) > 0.15 {
            lit.append(CGPoint(x: (Double(x) + 0.5) / scale - Double(edge), y: (Double(y) + 0.5) / scale))
        }
    }
    return lit
}

@MainActor private func expectTab(_ controller: AppController, slot: Int, elapsed: Double,
                                  dark: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) {
    let points = tabPixels(controller, slot: slot, dark: dark)
    #expect(!points.isEmpty, "Missing tab in slot \(slot)", sourceLocation: sourceLocation)
    guard let first = points.first else { return }
    let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    #expect((-3 ... -1.5).contains(box.minX) && box.maxX >= -0.55, "Detached or wrong width: \(box)", sourceLocation: sourceLocation)
    #expect(box.height <= 2 && box.minY >= 2 && box.maxY <= 20, "Wrong tab height: \(box)", sourceLocation: sourceLocation)
    #expect(abs(box.midY - (2.65 + elapsed * 16.7)) <= 1, "Unexpected reset position: \(box)", sourceLocation: sourceLocation)
}

@MainActor @Suite struct ResetIndicatorTests {
    @Test(arguments: [false, true]) func weeklyTabsAtMenuBarSize(dark: Bool) {
        let week: Double = 604800
        let windows = [window("weekly", provider: "codex", percent: 84, remaining: week * 0.2, duration: week),
                       window("weekly_scoped:g:m:s:h", percent: 60, remaining: week * 0.5),
                       window("weekly_all:::", percent: 35, remaining: week * 0.8)]
        let (controller, _) = present(windows, count: 3)
        #expect(controller.statusWidth == 75)
        for (slot, elapsed) in [0.8, 0.5, 0.2].enumerated() { expectTab(controller, slot: slot, elapsed: elapsed, dark: dark) }
    }

    @Test func firstAndLastOfEightStayInsideTheirSlots() {
        let windows = (0..<8).map { window("seven_day_model\($0)", percent: Double(80 - $0), remaining: $0 == 0 ? 604800 : 1) }
        let (controller, _) = present(windows, count: 8)
        #expect(controller.statusWidth == 195)
        expectTab(controller, slot: 0, elapsed: 0)
        expectTab(controller, slot: 7, elapsed: 1)
    }

    @Test func clockAdvancesWithFixedUsageAndExpirySurvivesReversal() {
        let clock = ResetClock(), remaining: Double = 4 * 3600
        let (controller, display) = present([window("five_hour_scoped:g:m:s:h", remaining: remaining)], count: 1, clock: clock)
        #expect(controller.statusWidth == 27)
        expectTab(controller, slot: 0, elapsed: 0.2)
        clock.offset.withLock { $0 = remaining - 1200 }
        controller.receiveDisplay(display)
        expectTab(controller, slot: 0, elapsed: 1 - 1200.0 / 18000)
        #expect(controller.statusTooltip?.contains("20m") == true)
        for offset in [remaining, 0] {
            clock.offset.withLock { $0 = offset }
            controller.receiveDisplay(display)
            #expect(tabPixels(controller, slot: 0).isEmpty)
            #expect(controller.statusAccessibilitySummary?.contains("reset due") == true)
        }
    }

    @Test func unsupportedWindowsHaveNoTab() {
        var bogus = window("other")
        bogus.metrics[0].label = "Claude seven_day model • weekly session"
        var conflict = window("weekly")
        conflict.metrics[0].usedPercent = nil
        conflict.metrics[0].conflictingObservations = [QuotaObservation(usedPercent: 90, resetsAt: origin)]
        let inputs = [bogus, conflict, window("session:::"), window("spend"), window("weeklyish"),
                      window("weekly", provider: "codex"), window("five_hour", remaining: 18001),
                      window("weekly", remaining: nil), window("weekly", remaining: -1),
                      window("other", duration: 0), window("other", duration: .infinity)]
        for input in inputs {
            let (controller, _) = present([input], count: 1)
            #expect(tabPixels(controller, slot: 0).isEmpty, "\(input.providerID), \(input.metrics[0])")
        }
    }

    @Test func numericDurationPrecedesRecognizedKind() {
        let (controller, _) = present([window("weekly", remaining: 3600, duration: 7200)], count: 1)
        expectTab(controller, slot: 0, elapsed: 0.5)
    }

    @Test func hoverFollowsDisplayedOrderAndAccessibilityRetainsContext() throws {
        var spend = window("spend", provider: "codex", percent: 90, remaining: 4800)
        spend.metrics[0].label = "Monthly spend"
        var model = window("weekly_scoped:g:m:s:h", percent: 80, remaining: nil)
        model.metrics[0].label = "Extended Model"
        var hidden = window("other", percent: 20)
        hidden.metrics[0].label = "Hidden window"
        let (controller, _) = present([hidden, model, spend], count: 2)
        let hover = try #require(controller.statusTooltip)
        let lines = hover.components(separatedBy: .newlines)
        #expect(lines.count == 2)
        #expect(["codex", "lab", "monthly spend", "90", "1h 20m"].allSatisfy(lines[0].lowercased().contains))
        #expect(lines.last.map { line in ["claude", "lab", "extended model", "80", "unknown"].allSatisfy(line.lowercased().contains) } == true)
        #expect(!hover.contains("Hidden window"))
        let accessibility = try #require(controller.statusAccessibilitySummary)
        let absolute = DateFormatter.localizedString(from: origin.addingTimeInterval(4800), dateStyle: .short, timeStyle: .short)
        #expect(accessibility.contains(absolute) && accessibility.contains("Lab") && accessibility.contains("cached"))
        let rows = try #require(controller.currentPresentation?.profiles)
        controller.updateDropdown(rows)
        let labels = controller.dropdownModel.rows.flatMap { $0.snapshot?.metrics.map(\.label) ?? [] }
        #expect(labels.contains("Hidden window"))
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func nativeHintHasReadableRows(appearance: NSAppearance.Name) throws {
        var weekly = window("default:secondary", provider: "codex", percent: 79, remaining: 5 * 86400 + 3 * 3600, duration: 604800)
        weekly.accountLabel = "Default"; weekly.metrics[0].label = "7d window"
        var model = window("weekly_scoped:g:m:s:h", percent: 12.34, remaining: 4800)
        model.metrics[0].label = "Extended Model"; model.metrics[0].scopeLabel = "Workspace"
        let (controller, _) = present([model, weekly], count: 2)
        controller.installStatusDrawing()
        let view = controller.statusDrawingView
        let button = try #require(view.superview as? NSStatusBarButton)
        button.appearance = NSAppearance(named: appearance)
        button.layoutSubtreeIfNeeded()
        let hint = try #require(button.toolTip)
        #expect(view.toolTip == hint)
        #expect(view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance)
        let lines = hint.components(separatedBy: .newlines)
        #expect(lines.count == 2)
        #expect(lines[0].hasPrefix("79%") && lines[0].contains("Codex · Weekly") && !lines[0].contains("7d window"))
        #expect(!lines[0].contains("Default") && !lines[0].contains("79.00"))
        #expect(lines[0].hasSuffix("resets in 5d 3h") && lines[0].components(separatedBy: "resets in")[0].contains("cached"))
        #expect(lines[1].hasPrefix("12.34%") && lines[1].contains("Lab"))
        #expect(lines[1].contains("Extended Model") && lines[1].contains("Workspace"))
        #expect(lines[1].hasSuffix("resets in 1h 20m"))
        #expect(controller.statusAccessibilitySummary != hint)
        var other = weekly; other.accountID = "unselected"; other.metrics[0].usedPercent = 1
        let multiple = present([weekly, other], count: 1).0
        #expect(multiple.statusTooltip?.contains("Default") == true)
    }

    @Test(arguments: [["Work", "Work", "Work (1)"], ["Work\nA", "Work A"]]) func hintAccountsRemainDistinct(names: [String]) throws {
        let windows = names.enumerated().map { index, name in
            var value = window("account-\(index)", percent: 55)
            value.accountLabel = name; value.metrics[0].label = "Weekly"
            return value
        }
        let hint = try #require(present(windows, count: names.count).0.statusTooltip)
        let rows = hint.components(separatedBy: .newlines)
        #expect(rows.count == names.count)
        #expect(Set(rows).count == names.count, "Each selected account needs a distinct visible identity")
    }

    @Test(arguments: [false, true]) func panelShowsMinuteChangesInsideAnHourBucket(budget: Bool) throws {
        _ = NSApplication.shared
        let end = origin.addingTimeInterval(4800)
        let model = DropdownModel()
        var account = window("weekly", remaining: 4800)
        if budget {
            let config = SharedBudgetConfig(enabled: true, amount: 100, currency: "USD", members: ["claude"], resetDay: .day(1))
            model.budget = SharedBudgetState(config: config, members: [], total: 55, usedPercent: 55, resetsAt: end,
                                             freshnessDeadline: nil, warning: nil)
        } else { model.rows = present([account], count: 1).1.profiles }
        func render(_ remaining: TimeInterval) -> Data? {
            model.now = end.addingTimeInterval(-remaining)
            let host = NSHostingView(rootView: DropdownPanel(model: model))
            let frame = NSRect(x: 0, y: 0, width: 360, height: 420)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host; defer { window.close() }
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep.representation(using: .png, properties: [:])
        }
        let control = try #require(render(4800))
        #expect(control == render(4800))
        #expect(control != render(10800), "Control: the short-label countdown is visible")
        if !budget {
            account.metrics[0].label = "Extended model-specific evaluation allowance"
            model.rows = present([account], count: 1).1.profiles
        }
        let eighty = try #require(render(4800))
        #expect(eighty != render(6000), "80 and 100 minutes have different visible countdowns")
    }
}

// AppKit may notify appearance while taking a status-item snapshot. Such a
// notification must not rebuild time-dependent presentation between real draws.
@MainActor @Test func appearanceSnapshotNotificationsDoNotRefreshUsagePresentation() throws {
    let clock = ResetClock()
    let (controller, _) = present([window("five_hour", remaining: 7200)], count: 1, clock: clock)
    controller.installStatusDrawing()
    let view = controller.statusDrawingView
    view.appearance = NSAppearance(named: .aqua)
    let before = view.resetElapsedFractions
    let tooltip = controller.statusTooltip
    #expect(before.first.flatMap { $0 } != nil)
    clock.offset.withLock { $0 = 60 }
    for _ in 0..<8 { view.viewDidChangeEffectiveAppearance() }
    #expect(view.resetElapsedFractions == before, "Appearance snapshots must not advance usage presentation")
    #expect(controller.statusTooltip == tooltip, "Appearance snapshots must not refresh countdown text")

    // The draw-time deadline path must still run when a scheduled update is late.
    clock.offset.withLock { $0 = 7200 }
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    #expect(controller.currentPresentation?.selected.isEmpty == true)
    #expect(view.resetElapsedFractions.isEmpty)
}
