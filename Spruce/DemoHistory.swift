#if DEBUG
import Foundation

/// Invented history for demo screenshots (see `DemoData`). Debug builds only.
nonisolated enum DemoHistory {
    static var records: [UninstallRecord] {
        let now = Date()
        func ago(_ days: Double, _ hours: Double = 0) -> Date { now.addingTimeInterval(-days * 86_400 - hours * 3_600) }
        func item(_ path: String, _ size: Int64) -> RemovalRecordItem {
            let name = (path as NSString).lastPathComponent
            return RemovalRecordItem(originalPath: "/Users/demo/\(path)", trashPath: "/Users/demo/.Trash/\(name)", size: size)
        }
        return [
            UninstallRecord(
                id: UUID(), applicationName: "Sketchpad", bundleIdentifier: "com.example.sketchpad", date: ago(0, 3),
                items: [
                    item("Library/Application Support/Sketchpad", 188_000_000), item("Library/Caches/Sketchpad", 66_000_000),
                    item("Library/Preferences/com.example.sketchpad.plist", 24_000), item("Library/Logs/Sketchpad", 3_000_000),
                ],
                skippedPaths: [], kind: .uninstall
            ),
            UninstallRecord(
                id: UUID(), applicationName: "System Junk", bundleIdentifier: "", date: ago(2),
                items: [
                    item("Library/Caches/com.example.orbit-player", 1_730_000_000), item("Library/Developer/Xcode/DerivedData", 4_200_000_000),
                    item("Downloads/Orbit-Player-4.1.dmg", 612_000_000),
                ],
                skippedPaths: [], kind: .junk
            ),
            UninstallRecord(
                id: UUID(), applicationName: "Duplicates", bundleIdentifier: "", date: ago(6),
                items: [
                    item("Desktop/Design-Review.pdf", 38_000_000), item("Downloads/Holiday-Photo-0412.jpg", 7_400_000),
                    item("Downloads/Quarterly-Report.xlsx", 4_200_000),
                ],
                skippedPaths: [], kind: .duplicates
            ),
            UninstallRecord(
                id: UUID(), applicationName: "Privacy", bundleIdentifier: "", date: ago(9),
                items: [item("Library/Caches/com.apple.Safari", 842_000_000), item("Library/Caches/Google/Chrome", 1_310_000_000)],
                skippedPaths: [], kind: .privacy
            ),
            UninstallRecord(
                id: UUID(), applicationName: "Startup Apps", bundleIdentifier: "", date: ago(14),
                items: [item("Library/LaunchAgents/com.example.old-sync.plist", 1_200)],
                skippedPaths: [], kind: .loginItems
            ),
            UninstallRecord(
                id: UUID(), applicationName: "Tempo Timer", bundleIdentifier: "com.example.tempo-timer", date: ago(21),
                items: [item("Library/Application Support/Tempo Timer", 22_000_000), item("Library/Caches/com.example.tempo-timer", 9_000_000)],
                skippedPaths: [], kind: .uninstall
            ),
        ]
    }
}
#endif
