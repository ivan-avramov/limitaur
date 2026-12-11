import Foundation
import Testing

/// Tests make throwaway preference suites named "<prefix>-<UUID>". Removing a suite's persistent
/// domain leaves a property list in ~/Library/Preferences, one per suite per run. This removes
/// those files when the test process exits, whichever test or earlier run made them.
enum PreferenceSweep {
    static let installed: Bool = {
        atexit { PreferenceSweep.sweep() }
        return true
    }()

    static func sweep() {
        let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Preferences")
        // The UUID suffix is what marks a file as a test's: no real preference domain has one.
        let name = /^((limitaur|hygiene-h1)-([a-z0-9]+-)*[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12})\.plist$/
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            guard let match = file.wholeMatch(of: name) else { continue }
            // Let the preferences daemon write what it still holds for the suite, so that it does
            // not put the file back after it is removed.
            CFPreferencesAppSynchronize(String(match.1) as CFString)
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }
}

@Test func preferenceSweepRunsAtExit() {
    #expect(PreferenceSweep.installed)
}
