import AppKit
import Testing
@testable import Limitaur
import LimitaurCore

private final class SPProbe: MonitorClock, @unchecked Sendable {
    var running = false
    let origin = ProcessInfo.processInfo.systemUptime
    var age: Double = 199
    var samples = 0
    func wallNow() -> Date { Date(timeIntervalSince1970: 1_800_000_000 + age + (running ? ProcessInfo.processInfo.systemUptime - origin : 0)) }
    func monotonicNow() -> Double {
        samples += 1
        return age + (running ? ProcessInfo.processInfo.systemUptime - origin : 0)
    }
}

@MainActor struct SPDrawing {
    @Test func SPFutureTimer() async throws {
        _ = NSApplication.shared
        let name = "SP-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = SPProbe()
        clock.age = 0
        clock.running = true
        let controller = AppController(presentationClock: clock, countStore: MemoryIndicatorStore(), defaults: defaults, nudger: nil)
        controller.receiveDisplay(SPDisplay(clock, reset: 500))
        #expect(controller.currentPresentation?.nextTransition == 200)
        let start = clock.samples
        try await Task.sleep(for: .milliseconds(250))
        let extra = clock.samples - start
        #expect(extra == 0, "additional projections before deadline: \(extra)")
    }
    private func SPDisplay(_ clock: SPProbe, reset: Double = 220) -> MonitorDisplay {
        let start = clock.wallNow().addingTimeInterval(-clock.age)
        let metrics = [UsageMetric(id: "w", label: "Week", usedPercent: 96, resetsAt: start.addingTimeInterval(reset)),
                       UsageMetric(id: "s", label: "Session", usedPercent: 81)]
        let snapshot = UsageSnapshot(providerID: "codex", accountID: "a", accountLabel: "A", fetchedAt: start, metrics: metrics)
        let profile = AccountProfile(id: "a", providerID: "codex", label: "A", source: .codexFile("/synthetic"))
        let row = ProfileDisplay(profile: profile, snapshot: snapshot, health: .failed, message: nil, fetchedAge: clock.age,
                                 freshnessDeadline: 90, snapshotGeneration: 2, fetchedInstant: 0)
        return MonitorDisplay(profiles: [row], candidates: [], revision: 900000, nextDisplayDeadline: nil)
    }

    @Test func SPDemoAndDraw() async throws {
        _ = NSApplication.shared
        let name = "SP-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("bluePlate", forKey: "staleStyle")
        let clock = SPProbe()
        let controller = AppController(demo: true, presentationClock: clock, defaults: defaults)
        controller.prepareDemo()
        controller.installStatusDrawing()
        let view = controller.statusDrawingView
        #expect(view.staleSlots == [false, false, false])
        #expect(view.staleStyle == .orangePlate)
        controller.settings.setStaleStyle(.purplePlate)
        #expect(view.staleStyle == .purplePlate && defaults.string(forKey: "staleStyle") == "bluePlate")
        let store = MemoryIndicatorStore()
        #expect(store.loadStaleStyle() == .orangePlate)
        store.saveStaleStyle(.greyPlate)
        #expect(store.loadStaleStyle() == .greyPlate)
        clock.age = 199.95
        controller.receiveDisplay(SPDisplay(clock))
        clock.age = 200
        try await Task.sleep(for: .milliseconds(150))
        #expect(view.staleSlots == [false, false])
        view.willDraw?()
        #expect(view.staleSlots == [true, true])
        view.needsDisplay = false
        for _ in 0..<10 { view.willDraw?() }
        #expect(!view.needsDisplay)
        clock.age = 220
        view.willDraw?()
        #expect(view.staleSlots == [true] && view.selected.first?.metric.id == "s")
    }

    @Test func SPResetAndQuiet() async throws {
        _ = NSApplication.shared
        let name = "SP-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = SPProbe()
        clock.age = 219.875
        let controller = AppController(presentationClock: clock, countStore: MemoryIndicatorStore(), defaults: defaults, nudger: nil)
        let view = controller.statusDrawingView
        controller.receiveDisplay(SPDisplay(clock))
        #expect(view.staleSlots == [true, true])
        clock.age = 220
        for _ in 0..<100 where view.selected.count == 2 { try await Task.sleep(for: .milliseconds(20)) }
        let ids = view.selected.map(\.metric.id)
        let marks = view.staleSlots
        #expect(ids == ["s"])
        #expect(marks == [true])
        let reads = clock.samples
        try await Task.sleep(for: .milliseconds(250))
        let extra = clock.samples - reads
        #expect(extra == 0)
    }

    @Test func SPPlatePixels() {
        _ = NSApplication.shared
        let original = RingView.layout
        defer { RingView.layout = original }
        for layout in [RingView.Layout.beside, .jar, .logo] {
            RingView.layout = layout
            for dark in [false, true] {
                let view = umView(4, dark, [umRanked(29), umRanked(86), umRanked(97)], ["codex"], ["codex"])
                let plain = umBitmap(view)
                let outside = NSRect(x: 3, y: 8, width: 1, height: 6)
                let fill = NSRect(x: 6, y: 4, width: 1, height: 1)
                for style in StaleStyle.allCases {
                    view.staleStyle = style
                    view.staleSlots = [true, false, true, true]
                    let old = umBitmap(view)
                    #expect(umAlpha(old, outside) > umAlpha(plain, outside))
                    #expect(umPixels(old, umSlot(1)) == umPixels(plain, umSlot(1)))
                    #expect(umPixels(old, umSlot(3)) == umPixels(plain, umSlot(3)))
                    if layout == .beside {
                        for i in [0, 2] {
                            let area = fill.offsetBy(dx: CGFloat(i * 24), dy: 0)
                            #expect(umPixels(old, area) == umPixels(plain, area))
                        }
                    }
                }
            }
        }
    }
}
