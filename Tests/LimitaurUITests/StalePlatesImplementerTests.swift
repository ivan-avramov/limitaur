import AppKit
import Testing
@testable import LimitaurCore
@testable import Limitaur

@MainActor private func spView(_ dark: Bool, _ stale: [Bool], _ style: StaleStyle, metrics: Int = 2,
                               marker: [ProviderID] = []) -> RingView {
    let view = umView(4, dark, Array(repeating: umRanked(40), count: metrics), marker)
    view.staleSlots = stale; view.staleStyle = style
    return view
}

@MainActor @Test(arguments: [false, true])
func StalePlatesRendering(dark: Bool) {
    _ = NSApplication.shared
    let plain = umBitmap(spView(dark, [], .fallback, marker: ["claude"]))
    // Inside the bar, clear of its rounded corners and of the fill's edge line.
    let fill = NSRect(x: umSlot(0).minX + 1.5, y: umSlot(0).minY + 2, width: 2, height: 3)
    // The slot's top right corner holds neither bar nor glyph.
    let corner = NSRect(x: umSlot(0).maxX + 0.5, y: umSlot(0).midY - 1, width: 1, height: 2)
    var renders: [[SIMD4<Double>]] = []
    for style in StaleStyle.allCases {
        let old = umBitmap(spView(dark, [true, false, true, true], style, marker: ["claude"]))
        for slot in 1...3 { #expect(umPixels(old, umSlot(slot)) == umPixels(plain, umSlot(slot)), "fresh, marker and empty") }
        #expect(umAlpha(plain, corner) == 0 && umAlpha(old, corner) > 0)
        #expect(umPixels(old, fill) == umPixels(plain, fill))
        renders.append(umPixels(old, umSlot(0)))
        #expect(renders.last! != umPixels(umBitmap(spView(!dark, [true], style)), umSlot(0)))
    }
    #expect(Set(renders).count == StaleStyle.allCases.count)
}

@MainActor @Test func StalePlatesPreferenceAndSettings() {
    _ = NSApplication.shared
    let suite = "limitaur-synthetic-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = DefaultsIndicatorStore(defaults)
    #expect(store.loadStaleStyle() == .orangePlate)
    defaults.set("chequered", forKey: "staleStyle")
    #expect(store.loadStaleStyle() == .orangePlate)
    let controller = AppController(countStore: store, defaults: defaults)
    #expect(controller.settings.staleStyle == .orangePlate && controller.statusDrawingView.staleStyle == .orangePlate)
    controller.settings.setStaleStyle(.sepiaPlate)
    #expect(controller.statusDrawingView.staleStyle == .sepiaPlate && defaults.string(forKey: "staleStyle") == "sepiaPlate")
    #expect(AppController(countStore: store, defaults: defaults).statusDrawingView.staleStyle == .sepiaPlate)
    #expect(StaleStyle.allCases.map(\.title) == ["Blue plate", "Purple plate", "Yellow plate", "Orange plate",
                                                 "Sepia plate", "Orange outline", "Orange stripes", "Grey plate"])
}

private final class SPClock: MonitorClock, @unchecked Sendable {
    var mono: TimeInterval = 299.9
    func wallNow() -> Date { Date(timeIntervalSince1970: 1_800_000_000) }
    func monotonicNow() -> TimeInterval { mono }
}

@MainActor @Test func StalePlatesControllerMarksAtTheTransition() async throws {
    _ = NSApplication.shared
    let clock = SPClock()
    let suite = "limitaur-synthetic-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let controller = AppController(presentationClock: clock, countStore: MemoryIndicatorStore(), defaults: defaults)
    let ranked = umRanked(40)
    let snapshot = UsageSnapshot(providerID: "codex", accountID: "a", accountLabel: "A", fetchedAt: ranked.fetchedAt, metrics: [ranked.metric])
    let row = ProfileDisplay(profile: AccountProfile(id: "a", providerID: "codex", label: "A", source: .codexFile("/synthetic")),
                             snapshot: snapshot, health: .throttled, message: nil, fetchedAge: 0,
                             freshnessDeadline: 190, snapshotGeneration: 1, fetchedInstant: 100)
    controller.receiveDisplay(MonitorDisplay(profiles: [row], candidates: [], revision: 999_999, nextDisplayDeadline: nil))
    #expect(controller.statusDrawingView.staleSlots == [false])
    clock.mono = 300
    // Only the one-shot timer can re-project here.
    for _ in 0..<100 where controller.statusDrawingView.staleSlots != [true] { try await Task.sleep(for: .milliseconds(20)) }
    #expect(controller.statusDrawingView.staleSlots == [true])
}
