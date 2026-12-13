#if DEBUG
import AppKit
import Foundation

/// Invented data for README and website screenshots. Debug builds only (the whole file is
/// compiled out of Release), and only active when launched with `SPRUCE_DEMO=1`.
///
/// Every engine call the UI uses to *read* the Mac is answered from here, so a screenshot never
/// shows the real machine. Calls that would change something are refused, so a stray click in
/// demo mode cannot touch real files. Anything not listed falls through to the real engine.
nonisolated enum DemoData {
    static let isEnabled = ProcessInfo.processInfo.environment["SPRUCE_DEMO"] == "1"

    private static let home = "/Users/demo"
    private static let gb: Int64 = 1_000_000_000
    private static let mb: Int64 = 1_000_000

    /// A ready engine reply (`{"ok": ...}` or `{"error": ...}`), or `nil` to use the real engine.
    static func reply(to method: String, argsJSON: String) -> Data? {
        if refused.contains(method) { return encode(["error": "Demo mode: nothing is changed."]) }
        guard let value = value(for: method, args: argsJSON) else { return nil }
        return encode(["ok": value])
    }

    private static let refused: Set<String> = [
        "removal.move_to_trash", "removal.restore", "removal.empty_trash", "removal.delete_permanently",
        "shredder.shred", "maintenance.run", "process.signal", "updates.upgrade", "slimming.apply",
        "duplicates.remove", "homebrew.uninstall", "exclusions.add", "exclusions.remove",
    ]

    private static func encode(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private static func value(for method: String, args: String) -> Any? {
        switch method {
        case "monitor.system": return system()
        case "monitor.processes": return processes()
        case "catalog.load_applications": return applications()
        case "junk.scan": return junk()
        case "duplicates.scan": return duplicates()
        case "space_lens.scan": return spaceLens()
        case "space_lens.children": return children(of: path(in: args))
        case "privacy.scan": return privacy()
        case "optimization.scan_login_items": return loginItems()
        case "updates.scan": return updates()
        case "slimming.scan": return slimming()
        case "homebrew.locate": return "/opt/homebrew/bin/brew"
        case "homebrew.load_packages": return brewPackages()
        case "leftovers.analyze": return leftovers(for: args)
        case "exclusions.list": return [String]()
        default: return nil
        }
    }

    private static func path(in args: String) -> String {
        let object = (try? JSONSerialization.jsonObject(with: Data(args.utf8))) as? [String: Any]
        return object?["path"] as? String ?? ""
    }

    /// A colourful icon for an invented app under /Applications, so screenshots don't show blank pages.
    /// `nil` for anything else (real apps keep their real icon).
    static func icon(forFile path: String) -> NSImage? {
        guard path.hasPrefix("/Applications/"), path.hasSuffix(".app"), !FileManager.default.fileExists(atPath: path) else { return nil }
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        // Not hashValue: it is randomised per launch, and screenshots must look the same every time.
        let hue = CGFloat(name.unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value } % 360) / 360
        let top = NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1)
        let bottom = NSColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.85, brightness: 0.65, alpha: 1)
        let initial = String(name.prefix(1))
        return NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 6, dy: 6), xRadius: 28, yRadius: 28)
            NSGradient(starting: top, ending: bottom)?.draw(in: shape, angle: -90)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 64, weight: .bold), .foregroundColor: NSColor.white.withAlphaComponent(0.95),
            ]
            let text = NSAttributedString(string: initial, attributes: attributes)
            let size = text.size()
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            return true
        }
    }

    private static func jitter(_ value: Double, _ spread: Double) -> Double {
        max(0, value + Double.random(in: -spread...spread))
    }

    // MARK: - Live monitors

    private static func system() -> [String: Any] {
        let total: Int64 = 17_179_869_184
        let fraction = jitter(0.61, 0.01)
        return [
            "cpu_usage": jitter(0.21, 0.04),
            "memory_used_fraction": fraction,
            "memory_used_bytes": Int64(Double(total) * fraction),
            "memory_total_bytes": total,
            "disk_free_bytes": 211 * gb,
            "disk_total_bytes": 494 * gb,
        ]
    }

    private static func processes() -> [[String: Any]] {
        // High PIDs on purpose: a low one could collide with a real process and pick up its real name.
        let rows: [(Int, String, Double, Double)] = [
            (99_901, "Orbit Player", 1.42, 0.062), (99_902, "Nimbus Notes", 0.98, 0.021),
            (99_903, "Pixel Studio", 0.86, 0.118), (99_904, "Atlas Maps", 0.74, 0.034),
            (99_905, "WindowServer", 0.52, 0.047), (99_906, "Harbor VPN", 0.31, 0.009),
            (99_907, "Lumen Photos", 0.29, 0.004), (99_908, "Quill Writer", 0.22, 0.012),
            (99_909, "Kite Mail", 0.18, 0.003), (99_910, "Vector Forge", 0.09, 0.002),
        ]
        return rows.map { pid, name, memoryGB, cpu in
            ["pid": pid, "name": name, "memory_bytes": Int64(memoryGB * Double(gb)), "cpu_fraction": jitter(cpu, cpu * 0.2)]
        }
    }

    // MARK: - Apps

    private static let apps: [(name: String, version: String, developer: String, mb: Int64, days: Double)] = [
        ("Orbit Player", "4.2.1", "Orbit Labs", 612, 0.5), ("Nimbus Notes", "2.8", "Nimbus Software", 340, 1),
        ("Pixel Studio", "7.1", "Pixel Works", 1_870, 2), ("Quill Writer", "5.0.3", "Quill Co.", 296, 9),
        ("Harbor VPN", "3.4", "Harbor Networks", 148, 3), ("Lumen Photos", "1.9", "Lumen Apps", 902, 4),
        ("Atlas Maps", "2.2", "Atlas Studio", 215, 41), ("Kite Mail", "6.3", "Kite Inc.", 388, 6),
        ("Sketchpad", "3.0", "Draft & Co.", 174, 120), ("Tempo Timer", "1.4", "Tempo Labs", 62, 210),
        ("Vector Forge", "9.5", "Forge Digital", 2_410, 15), ("Cascade Notes", "1.1", "Cascade Apps", 96, 75),
    ]

    private static func applications() -> [[String: Any]] {
        apps.map { app in
            [
                "path": "/Applications/\(app.name).app", "name": app.name, "version": app.version,
                "bundle_identifier": "com.example.\(app.name.lowercased().replacingOccurrences(of: " ", with: "-"))",
                "developer": app.developer, "size": app.mb * mb,
                "last_used": Date().timeIntervalSince1970 - app.days * 86_400,
                "is_system_application": false, "team_identifier": "DEMO12345A",
                "app_group_identifiers": [String](), "has_receipt": false,
            ]
        }
    }

    private static func leftovers(for args: String) -> [String: Any] {
        let object = (try? JSONSerialization.jsonObject(with: Data(args.utf8))) as? [String: Any]
        let app = object?["application"] as? [String: Any]
        let name = app?["name"] as? String ?? "Demo App"
        let id = app?["bundle_identifier"] as? String ?? "com.example.demo"
        func file(_ path: String, _ category: String, _ size: Int64, _ confidence: String, _ score: Int, _ reason: String, selected: Bool = true) -> [String: Any] {
            ["path": path, "category": category, "size": size, "confidence": confidence, "score": score,
             "reason": reason, "is_protected": false, "is_selected": selected]
        }
        let files: [[String: Any]] = [
            file("/Applications/\(name).app", "Application", 410 * mb, "high", 100, "The application bundle."),
            file("\(home)/Library/Application Support/\(name)", "App data", 182 * mb, "high", 96, "Folder named after the app."),
            file("\(home)/Library/Preferences/\(id).plist", "Preferences", 24_000, "high", 98, "Preferences file for \(id)."),
            file("\(home)/Library/Caches/\(id)", "Caches", 96 * mb, "high", 95, "Cache folder for \(id)."),
            file("\(home)/Library/Logs/\(name)", "Logs", 3 * mb, "high", 90, "Log folder named after the app."),
            file("\(home)/Library/Saved Application State/\(id).savedState", "Saved state", 1_200_000, "high", 92, "Saved window state."),
            file("\(home)/Library/LaunchAgents/\(id).helper.plist", "Background items", 1_100, "medium", 78, "Launch agent that starts \(name) helpers."),
            file("\(home)/Documents/\(name) Exports", "Files to review", 58 * mb, "low", 40, "Folder that mentions the app. Review before removing.", selected: false),
        ]
        return ["files": files, "inaccessible_locations": [String]()]
    }

    // MARK: - Cleanup

    private static func junk() -> [String: Any] {
        func item(_ path: String, _ category: String, _ size: Int64, _ reason: String, selected: Bool = true) -> [String: Any] {
            ["path": path, "category": category, "size": size, "reason": reason, "is_protected": false, "is_selected": selected]
        }
        let caches: [(String, Int64)] = [
            ("com.example.orbit-player", 1_730), ("com.example.pixel-studio", 1_530), ("Nimbus Notes", 1_140),
            ("com.example.lumen-photos", 897), ("Quill Writer", 366), ("com.example.harbor-vpn", 252),
            ("com.example.kite-mail", 158), ("Atlas Maps", 113), ("com.example.vector-forge", 81), ("Sketchpad", 66),
        ]
        var items: [[String: Any]] = caches.map { item("\(home)/Library/Caches/\($0.0)", "App Caches", $0.1 * mb, "Cache folder for an installed app.") }
        items += [
            item("\(home)/Library/Logs/DiagnosticReports", "Logs", 212 * mb, "Crash and diagnostic reports."),
            item("\(home)/Library/Logs/Orbit Player", "Logs", 64 * mb, "Application log files."),
            item("/Library/Caches/com.example.updater", "System Caches", 410 * mb, "Shared cache that apps rebuild."),
            item("\(home)/Library/LaunchAgents/com.example.old-sync.plist", "Broken Login Items", 1_200, "Points to an app that is no longer installed."),
            item("\(home)/Downloads/Orbit-Player-4.1.dmg", "Old Installers", 612 * mb, "Disk image of an installed app."),
            item("\(home)/Downloads/Pixel-Studio-6.9.pkg", "Old Installers", 740 * mb, "Installer package of an installed app."),
            item("\(home)/Library/Developer/Xcode/DerivedData", "Developer Caches", 4_200 * mb, "Xcode build products. Rebuilt on demand."),
            item("\(home)/.npm/_cacache", "Developer Caches", 1_380 * mb, "npm download cache."),
            item("\(home)/Library/Caches/Homebrew", "Developer Caches", 940 * mb, "Homebrew downloads."),
            item("\(home)/Developer/portfolio-site/node_modules", "Project Artifacts", 612 * mb, "Dependencies reinstalled by npm install.", selected: false),
            item("\(home)/Developer/habit-tracker/target", "Project Artifacts", 1_940 * mb, "Rust build output. Rebuilt by cargo.", selected: false),
            item("\(home)/Library/Application Support/Sketchpad", "Orphaned Leftovers", 188 * mb, "Data of an app that is no longer installed.", selected: false),
            item("\(home)/Library/Containers/com.example.mail-attachments", "Mail Downloads", 530 * mb, "Copies of opened attachments."),
            item("\(home)/Library/Application Support/MobileSync/Backup/demo-phone", "iOS Backups", 7_800 * mb, "Backup of \u{201C}Demo iPhone\u{201D}, 14 Sep 2026.", selected: false),
        ]
        return ["items": items, "trash_size": 1_380 * mb]
    }

    private static func duplicates() -> [String: Any] {
        let day = 86_400.0
        let now = Date().timeIntervalSince1970
        func group(_ name: String, _ size: Int64, _ copies: [(String, Double)]) -> [String: Any] {
            ["files": copies.map { ["path": "\(home)/\($0.0)/\(name)", "size": size, "mtime": now - $0.1 * day] as [String: Any] }]
        }
        return ["groups": [
            group("Orbit-Player-4.2.dmg", 612 * mb, [("Downloads", 30), ("Desktop", 12), ("Documents/Installers", 11)]),
            group("Beach-Trip-2025.mov", 480 * mb, [("Movies", 200), ("Desktop", 40)]),
            group("Design-Review.pdf", 38 * mb, [("Documents/Work", 90), ("Downloads", 60), ("Desktop", 20)]),
            group("Holiday-Photo-0412.jpg", 7_400_000, [("Pictures", 310), ("Pictures/Exports", 120), ("Downloads", 5)]),
            group("Quarterly-Report.xlsx", 4_200_000, [("Documents", 45), ("Downloads", 44)]),
            group("Podcast-Episode-12.mp3", 62 * mb, [("Music", 150), ("Downloads", 149)]),
            group("Wireframes-v3.fig", 21 * mb, [("Documents/Design", 70), ("Desktop", 8)]),
        ]]
    }

    private static func privacy() -> [[String: Any]] {
        [
            ["browser_name": "Safari", "path": "\(home)/Library/Caches/com.apple.Safari", "size": 842 * mb, "is_selected": true],
            ["browser_name": "Google Chrome", "path": "\(home)/Library/Caches/Google/Chrome", "size": 1_310 * mb, "is_selected": true],
            ["browser_name": "Firefox", "path": "\(home)/Library/Caches/Firefox/Profiles", "size": 466 * mb, "is_selected": true],
            ["browser_name": "Arc", "path": "\(home)/Library/Caches/company.thebrowser.Browser", "size": 295 * mb, "is_selected": true],
        ]
    }

    private static func loginItems() -> [[String: Any]] {
        func item(_ label: String, _ dir: String, _ program: String?, system: Bool, _ size: Int64) -> [String: Any] {
            var row: [String: Any] = ["path": "\(dir)/\(label).plist", "label": label, "is_system_scope": system, "size": size]
            if let program { row["program_path"] = program }
            return row
        }
        return [
            item("com.example.orbit-player.agent", "\(home)/Library/LaunchAgents", "/Applications/Orbit Player.app/Contents/MacOS/agent", system: false, 1_400),
            item("com.example.nimbus-sync", "\(home)/Library/LaunchAgents", "/Applications/Nimbus Notes.app/Contents/MacOS/sync", system: false, 1_100),
            item("com.example.harbor-vpn.helper", "/Library/LaunchDaemons", "/Library/PrivilegedHelperTools/com.example.harbor-vpn.helper", system: true, 1_900),
            item("com.example.updater", "/Library/LaunchAgents", "/Library/Application Support/Example/updater", system: true, 1_000),
            item("com.example.old-sync", "\(home)/Library/LaunchAgents", nil, system: false, 1_200),
        ]
    }

    // MARK: - Storage

    private static func spaceLens() -> [String: Any] {
        let entries: [(String, Int64)] = [
            ("Library", 48), ("Developer", 31), ("Movies", 22), ("Pictures", 18), ("Documents", 10),
            ("Downloads", 7), ("Music", 5), ("Desktop", 3),
        ]
        return [
            "home_entries": entries.map { ["path": "\(home)/\($0.0)", "name": $0.0, "size": $0.1 * gb, "is_dir": true] as [String: Any] },
            "volume_total_size": 494 * gb, "volume_free_size": 211 * gb,
        ]
    }

    private static func children(of path: String) -> [[String: Any]] {
        let name = (path as NSString).lastPathComponent
        let table: [String: [(String, Int64, Bool)]] = [
            "Library": [("Application Support", 21, true), ("Containers", 12, true), ("Caches", 9, true), ("Developer", 4, true), ("Mail", 2, true)],
            "Developer": [("habit-tracker", 12, true), ("portfolio-site", 9, true), ("mobile-app", 7, true), ("notes", 3, true)],
            "Movies": [("Beach-Trip-2025.mov", 5, false), ("Family", 9, true), ("Screen Recordings", 8, true)],
            "Pictures": [("Photos Library.photoslibrary", 14, true), ("Exports", 3, true), ("Wallpapers", 1, true)],
        ]
        let rows = table[name] ?? [("Archive", 3, true), ("Projects", 2, true), ("notes.txt", 0, false)]
        return rows.map { ["path": "\(path)/\($0.0)", "name": $0.0, "size": max($0.1, 1) * gb, "is_dir": $0.2] as [String: Any] }
    }

    // MARK: - Updates, slimming, Homebrew

    private static func updates() -> [String: Any] {
        let casks: [[String: Any]] = [
            ["token": "orbit-player", "name": "Orbit Player", "installed_version": "4.2.1", "latest_version": "4.3.0", "auto_updates": false, "app_path": "/Applications/Orbit Player.app"],
            ["token": "pixel-studio", "name": "Pixel Studio", "installed_version": "7.1", "latest_version": "7.2.1", "auto_updates": true, "app_path": "/Applications/Pixel Studio.app"],
            ["token": "harbor-vpn", "name": "Harbor VPN", "installed_version": "3.4", "latest_version": "3.5", "auto_updates": false, "app_path": "/Applications/Harbor VPN.app"],
            ["token": "kite-mail", "name": "Kite Mail", "installed_version": "6.3", "latest_version": "6.4.2", "auto_updates": false, "app_path": "/Applications/Kite Mail.app"],
        ]
        return ["brew_found": true, "casks": casks]
    }

    private static func slimming() -> [String: Any] {
        func app(_ name: String, _ size: Int64, lang: Int64, arch: Int64) -> [String: Any] {
            let base = "/Applications/\(name).app/Contents"
            return [
                "path": "/Applications/\(name).app", "name": name, "bundle_id": "com.example.\(name.lowercased().replacingOccurrences(of: " ", with: "-"))",
                "size": size * mb, "language_bytes": lang * mb, "language_paths": ["\(base)/Resources/de.lproj", "\(base)/Resources/fr.lproj", "\(base)/Resources/ja.lproj"],
                "arch_bytes": arch * mb, "arch_paths": ["\(base)/MacOS/\(name)"], "arch_names": ["x86_64"],
            ]
        }
        return [
            "apps": [
                app("Vector Forge", 2_410, lang: 210, arch: 640), app("Pixel Studio", 1_870, lang: 160, arch: 480),
                app("Lumen Photos", 902, lang: 74, arch: 230), app("Orbit Player", 612, lang: 58, arch: 150),
                app("Kite Mail", 388, lang: 41, arch: 96),
            ],
            "skipped": 6, "host_arch": "arm64",
        ]
    }

    private static func brewPackages() -> [[String: Any]] {
        func pkg(_ name: String, _ kind: String, _ version: String, _ size: Int64, request: Bool = true) -> [String: Any] {
            let cellar = kind == "cask" ? "Caskroom" : "Cellar"
            return ["id": "\(kind):\(name)", "name": name, "kind": kind, "version": version,
                    "installed_on_request": request, "path": "/opt/homebrew/\(cellar)/\(name)/\(version)", "size": size * mb]
        }
        return [
            pkg("node", "formula", "22.4.0", 188), pkg("python@3.12", "formula", "3.12.4", 112), pkg("git", "formula", "2.45.2", 54),
            pkg("ffmpeg", "formula", "7.0.1", 71), pkg("ripgrep", "formula", "14.1.0", 6), pkg("jq", "formula", "1.7.1", 1),
            pkg("wget", "formula", "1.24.5", 4), pkg("sqlite", "formula", "3.46.0", 9, request: false),
            pkg("openssl@3", "formula", "3.3.1", 52, request: false), pkg("orbit-player", "cask", "4.2.1", 612),
            pkg("harbor-vpn", "cask", "3.4", 148), pkg("kite-mail", "cask", "6.3", 388),
        ]
    }
}
#endif
