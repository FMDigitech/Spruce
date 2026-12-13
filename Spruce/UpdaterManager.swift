import Foundation
import Observation
import Sparkle

/// Thin wrapper around Sparkle's `SPUStandardUpdaterController`. `canCheckForUpdates` is a
/// KVO property on `SPUUpdater`, not a Combine publisher, so it's bridged into an @Observable
/// stored property here — otherwise the "Check for Updates…" menu item would never react to
/// Sparkle's own internal state changes (e.g. a check already in progress).
@MainActor
@Observable
final class UpdaterManager: NSObject {
    let controller: SPUStandardUpdaterController
    private(set) var canCheckForUpdates = false

    private var observation: NSKeyValueObservation?

    override init() {
        // The test host must not start Sparkle: on a CI runner its startup probe blocks the main
        // thread for over a minute and makes timing-based tests fail.
        let underTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        controller = SPUStandardUpdaterController(startingUpdater: !underTest, updaterDelegate: nil, userDriverDelegate: nil)
        super.init()
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, change in
            let newValue = change.newValue ?? updater.canCheckForUpdates
            Task { @MainActor [weak self] in self?.canCheckForUpdates = newValue }
        }
    }

    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    func checkForUpdates() {
        controller.updater.checkForUpdates()
    }
}
