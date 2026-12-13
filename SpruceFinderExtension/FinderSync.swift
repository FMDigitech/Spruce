import Cocoa
import FinderSync

/// Adds "Uninstall with Spruce" to the Finder context menu for .app bundles under
/// /Applications and ~/Applications. Hands the selected app's path off to the main app via a
/// custom URL scheme (`spruce://inspect?path=...`) rather than an App Group/XPC
/// connection — the extension is sandboxed and otherwise has no relationship to the main app's
/// (unsandboxed) process, and a URL scheme needs no shared entitlement to set up.
final class FinderSync: FIFinderSync {
    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications", directoryHint: .isDirectory)
        ]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems,
              let selected = FIFinderSyncController.default().selectedItemURLs(),
              selected.count == 1,
              selected[0].pathExtension.lowercased() == "app"
        else { return nil }

        let menu = NSMenu()
        menu.addItem(withTitle: "Uninstall with Spruce", action: #selector(uninstall), keyEquivalent: "")
        return menu
    }

    @objc private func uninstall() {
        guard let url = FIFinderSyncController.default().selectedItemURLs()?.first else { return }

        var components = URLComponents()
        components.scheme = "spruce"
        components.host = "inspect"
        components.queryItems = [URLQueryItem(name: "path", value: url.path)]

        if let target = components.url {
            NSWorkspace.shared.open(target)
        }
    }
}
