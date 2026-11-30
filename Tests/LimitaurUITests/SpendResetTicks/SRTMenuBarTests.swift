import AppKit
import Foundation
import Synchronization
import Testing
@testable import Limitaur
@testable import LimitaurCore

// Acceptance 5: the beside-layout menu bar. `windowStart` is set through Codable so this file compiles on baseline.
private let origin = Date(timeIntervalSince1970: 1_800_000_000)
private let day: TimeInterval = 86_400

private final class SRTClock: MonitorClock, Sendable {
    let offset = Mutex<TimeInterval>(0)
    func wallNow() -> Date { offset.withLock { origin.addingTimeInterval($0) } }
    func monotonicNow() -> TimeInterval { 100 }
}

private func metric(start: Date?, reset: Date, id: String = "spend") -> UsageMetric {
    var object: [String: Any] = ["id": id, "label": "Monthly spend", "usedPercent": 40.0,
                                 "resetsAt": reset.timeIntervalSinceReferenceDate]
    if let start { object["windowStart"] = start.timeIntervalSinceReferenceDate }
    return try! JSONDecoder().decode(UsageMetric.self, from: JSONSerialization.data(withJSONObject: object))
}

@MainActor private func present(_ metrics: [(ProviderID, UsageMetric)], clock: SRTClock = SRTClock()) -> (AppController, MonitorDisplay) {
    _ = NSApplication.shared
    let controller = AppController(demo: true, presentationClock: clock)
    controller.selectCount(metrics.count)
    var rows: [ProfileDisplay] = [], candidates: [PresentationCandidate] = []
    for (index, entry) in metrics.enumerated() {
        let (provider, value) = entry
        let snapshot = UsageSnapshot(providerID: provider, accountID: AccountID("acct\(index)"), accountLabel: "Lab",
                                     fetchedAt: origin, metrics: [value])
        let profile = rdProfile("acct\(index)", provider, "Lab", provider == "cursor" ? .cursorDefaultDiscovery : .claudeDefaultDiscovery)
        rows.append(ProfileDisplay(profile: profile, snapshot: snapshot, health: .healthy, message: nil, fetchedAge: 0,
                                   freshnessDeadline: 190, snapshotGeneration: index))
        candidates.append(PresentationCandidate(metric: RankedMetric(snapshot: snapshot, metric: value),
                                                freshnessDeadline: 190, snapshotGeneration: index, nominalDeadline: 99))
    }
    candidates.sort { ranksBefore($0.metric, $1.metric) }
    let display = MonitorDisplay(profiles: rows, candidates: candidates, revision: 1000, nextDisplayDeadline: nil)
    controller.receiveDisplay(display)
    return (controller, display)
}

// Same sampling as ResetIndicatorTests: physical pixels immediately left of each 5 x 18 pt track in the 22 pt item.
@MainActor private func tabPixels(_ controller: AppController, slot: Int) -> [CGPoint] {
    let view = controller.statusDrawingView
    view.frame.size = CGSize(width: controller.statusWidth, height: 22)
    view.appearance = NSAppearance(named: .darkAqua)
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
                                  sourceLocation: SourceLocation = #_sourceLocation) {
    let points = tabPixels(controller, slot: slot)
    #expect(!points.isEmpty, "Missing tab in slot \(slot)", sourceLocation: sourceLocation)
    guard let first = points.first else { return }
    let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    #expect((-3 ... -1.5).contains(box.minX) && box.maxX >= -0.55, "Detached or wrong width: \(box)", sourceLocation: sourceLocation)
    #expect(box.height <= 2 && box.minY >= 2 && box.maxY <= 20, "Wrong tab height: \(box)", sourceLocation: sourceLocation)
    #expect(abs(box.midY - (2.65 + elapsed * 16.7)) <= 1, "Unexpected reset position: \(box)", sourceLocation: sourceLocation)
}

@MainActor @Suite struct SRTMenuBarTests {
    @Test("[reproduces] a Cursor spend bar with a window start draws the attached tick mid-track")
    func cursorSpendTick() {
        let spend = metric(start: origin.addingTimeInterval(-15 * day), reset: origin.addingTimeInterval(15 * day))
        let (controller, _) = present([("cursor", spend)])
        #expect(controller.statusWidth == 27)
        expectTab(controller, slot: 0, elapsed: 0.5)
        #expect(controller.statusDrawingView.resetElapsedFractions.first.flatMap { $0 } != nil)
    }

    @Test("[preserves] the same metric without a window start draws no tick")
    func cursorSpendWithoutStart() {
        let spend = metric(start: nil, reset: origin.addingTimeInterval(15 * day))
        let (controller, _) = present([("cursor", spend)])
        #expect(tabPixels(controller, slot: 0).isEmpty)
    }

    @Test("[preserves] presentation other than the tick is unchanged by the start")
    func presentationUnchanged() {
        let reset = origin.addingTimeInterval(15 * day)
        let with = present([("cursor", metric(start: origin.addingTimeInterval(-15 * day), reset: reset))]).0
        let without = present([("cursor", metric(start: nil, reset: reset))]).0
        #expect(with.statusWidth == without.statusWidth)
        #expect(with.statusTooltip == without.statusTooltip)
        #expect(with.statusAccessibilitySummary == without.statusAccessibilitySummary)
        #expect(with.currentPresentation?.selected.map(\.metric.label) == without.currentPresentation?.selected.map(\.metric.label))
        #expect(with.currentPresentation?.selected.map { windowCode(for: $0.metric) } == ["$"])
    }

    @Test("[new] ticks sit at each spend bar's own elapsed fraction")
    func twoSpendBars() {
        let cursor = metric(start: origin.addingTimeInterval(-24 * day), reset: origin.addingTimeInterval(6 * day))      // 0.8
        let claude = metric(start: origin.addingTimeInterval(-6 * day), reset: origin.addingTimeInterval(24 * day))      // 0.2
        var claudeMetric = claude; claudeMetric.usedPercent = 30
        let (controller, _) = present([("cursor", cursor), ("claude", claudeMetric)])
        // Slot order follows usage ranking: cursor (40 %) before claude (30 %).
        expectTab(controller, slot: 0, elapsed: 0.8)
        expectTab(controller, slot: 1, elapsed: 0.2)
    }

    @Test("[new] the tick follows the wall clock and goes away when the window is not yet open")
    func clockPassage() {
        let clock = SRTClock()
        let spend = metric(start: origin.addingTimeInterval(-15 * day), reset: origin.addingTimeInterval(15 * day))
        let (controller, display) = present([("cursor", spend)], clock: clock)
        expectTab(controller, slot: 0, elapsed: 0.5)
        clock.offset.withLock { $0 = 6 * day }
        controller.receiveDisplay(display)
        expectTab(controller, slot: 0, elapsed: 0.7)
        clock.offset.withLock { $0 = -16 * day }                         // clock reversed past the start
        controller.receiveDisplay(display)
        #expect(tabPixels(controller, slot: 0).isEmpty)
    }

    @Test("[preserves] the tick disappears at the reset instant")
    func disappearsAtReset() {
        let clock = SRTClock()
        let spend = metric(start: origin.addingTimeInterval(-15 * day), reset: origin.addingTimeInterval(15 * day))
        let (controller, display) = present([("cursor", spend)], clock: clock)
        clock.offset.withLock { $0 = 15 * day }
        controller.receiveDisplay(display)
        #expect(tabPixels(controller, slot: 0).isEmpty)
    }
}
