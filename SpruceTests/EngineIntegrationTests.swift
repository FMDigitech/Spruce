import Foundation
import Testing
@testable import Spruce

/// Exercises the real Swift wrappers against the Rust engine (no mocks), so JSON key
/// conventions, optionals and enum raw values are checked end to end.
struct EngineIntegrationTests {
    @Test func loadsInstalledApplications() async {
        let apps = await ApplicationCatalog.loadApplications()
        #expect(!apps.isEmpty)
        #expect(apps.allSatisfy { $0.size >= 0 && $0.url.pathExtension == "app" })
        #expect(apps.contains { $0.bundleIdentifier == "com.apple.finder" || $0.bundleIdentifier == "com.apple.Safari" })
    }

    @Test func nonBundlePathYieldsNoApplication() {
        #expect(ApplicationCatalog.makeApplication(at: URL(fileURLWithPath: "/etc/hosts")) == nil)
        #expect(ApplicationCatalog.makeApplication(at: URL(fileURLWithPath: "/nonexistent/Nope.app")) == nil)
    }

    @Test func analysisStartsWithTheApplicationBundle() async throws {
        let apps = await ApplicationCatalog.loadApplications()
        let app = try #require(apps.first { !$0.isSystemApplication } ?? apps.first)
        let result = await LeftoverAnalyzer.analyze(app, deepScan: false)
        let first = try #require(result.files.first)
        #expect(first.category == .application)
        #expect(first.confidence == .high)
        #expect(first.score == 100)
        #expect(first.url.path == app.url.path)
    }

    @Test func recursiveSizeCountsWrittenBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SpruceEngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(repeating: 1, count: 50_000).write(to: root.appendingPathComponent("blob"))
        #expect(LeftoverAnalyzer.recursiveSize(of: root) >= 50_000)
    }

    @Test func unknownMethodsSurfaceAsErrors() {
        #expect(throws: SpruceEngine.Failure.self) {
            let _: Bool = try SpruceEngine.call("no.such.method")
        }
        #expect(throws: SpruceEngine.Failure.self) {
            let _: Bool = try SpruceEngine.call("helper.move")
        }
    }

    @Test func junkAndPrivacyScansReturnWellFormedResults() async {
        let junk = await JunkScanner.scan(deepScan: false)
        #expect(junk.trashSize >= 0)
        #expect(junk.items.allSatisfy { $0.size > 0 })
        let browsers = await PrivacyScanner.scan()
        #expect(browsers.allSatisfy { $0.size > 0 })
    }

    @MainActor
    @Test func monitorsPublishSamples() async throws {
        let processes = ProcessMonitor()
        await processes.refresh()
        #expect(!processes.processes.isEmpty)
        #expect(processes.processes.contains { $0.pid == ProcessInfo.processInfo.processIdentifier })

        let system = SystemMonitor()
        system.start()
        defer { system.stop() }
        try await Task.sleep(for: .milliseconds(600))
        let stats = try #require(system.stats)
        #expect(stats.memoryTotalBytes > 0)
        #expect(stats.diskTotalBytes > 0)
    }

    @Test func duplicateWrapperDefaultsOlderCopyToUnselected() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SpruceDupTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let payload = Data(repeating: 9, count: 20_000)
        let original = root.appendingPathComponent("original.bin")
        let copy = root.appendingPathComponent("copy.bin")
        try payload.write(to: original)
        try payload.write(to: copy)
        try Data(repeating: 1, count: 20_000).write(to: root.appendingPathComponent("different.bin"))
        // Make the copy clearly newer than the original.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3_600)], ofItemAtPath: original.path)

        let groups = await DuplicateScanner.scan(folders: [root])
        let group = try #require(groups.first)
        #expect(groups.count == 1)
        #expect(group.files.count == 2)
        #expect(group.files[0].url.lastPathComponent == "original.bin")
        #expect(group.files[0].isSelected == false)
        #expect(group.files[1].isSelected == true)
        #expect(group.reclaimableSize == 20_000)
    }

    @Test func privilegedPathsAreNeverReachableThroughTheAppEntryPoint() {
        let reply: Bool? = try? SpruceEngine.call("safety.is_allowed_for_helper", SpruceEngine.PathArg(path: "/Applications/Safari.app"))
        #expect(reply == false)
    }

    @Test func everyJunkCategoryTheEngineEmitsHasASwiftCase() async throws {
        nonisolated struct Args: Encodable, Sendable { let deepScan: Bool }
        nonisolated struct Item: Decodable, Sendable { let category: String }
        nonisolated struct Reply: Decodable, Sendable { let items: [Item] }
        let reply: Reply = try await SpruceEngine.run("junk.scan", Args(deepScan: false))
        for item in reply.items {
            #expect(JunkCategory(rawValue: item.category) != nil, "engine category \(item.category) has no Swift case")
        }
        // Strings the engine can emit even when this Mac has nothing to show for them.
        for raw in ["Developer Caches", "Project Artifacts", "Orphaned Leftovers", "Mail Downloads", "iOS Backups"] {
            #expect(JunkCategory(rawValue: raw) != nil)
        }
    }

    @Test func slimmingScanRoundTripsThroughTheBridge() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SpruceSlimTests-\(UUID().uuidString)", isDirectory: true)
        let app = root.appendingPathComponent("Demo.app/Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for lang in ["en", "it", "fr"] {
            let dir = app.appendingPathComponent("\(lang).lproj", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 20_000).write(to: dir.appendingPathComponent("Localizable.strings"))
        }
        nonisolated struct Args: Encodable, Sendable { let roots: [String]; let keepLanguages: [String]; let hostArch: String }
        nonisolated struct Entry: Decodable, Sendable { let name: String; let languageBytes: Int64; let languagePaths: [String] }
        nonisolated struct Reply: Decodable, Sendable { let apps: [Entry]; let skipped: Int; let hostArch: String }

        let reply: Reply = try await SpruceEngine.run("slimming.scan", Args(roots: [root.path], keepLanguages: ["it-IT"], hostArch: "arm64"))
        let entry = try #require(reply.apps.first)
        #expect(entry.languageBytes > 0)
        #expect(entry.languagePaths.count == 1 && entry.languagePaths[0].hasSuffix("fr.lproj"))
        #expect(reply.hostArch == "arm64")
    }

    @Test func updatesScanRoundTripsThroughTheBridgeAndUpgradeRejectsUnscannedTokens() async throws {
        nonisolated struct Cask: Decodable, Sendable {
            let token: String; let name: String; let installedVersion: String
            let latestVersion: String; let autoUpdates: Bool; let appPath: String?
        }
        nonisolated struct Reply: Decodable, Sendable { let brewFound: Bool; let casks: [Cask] }
        nonisolated struct Upgrade: Encodable, Sendable { let token: String }
        nonisolated struct Upgraded: Decodable, Sendable { let token: String; let success: Bool; let output: String }

        // Read-only: asks brew which casks are outdated (or reports that brew is missing).
        let reply: Reply = try await SpruceEngine.run("updates.scan")
        #expect(reply.brewFound == (HomebrewCatalog.locateBrewExecutable() != nil))
        #expect(reply.brewFound || reply.casks.isEmpty)
        #expect(reply.casks.allSatisfy { !$0.token.isEmpty && $0.installedVersion != $0.latestVersion })

        // The engine never runs a token the UI made up, or one that looks like a brew option.
        for token in ["spruce-not-in-any-scan", "--greedy", "", "a b"] {
            await #expect(throws: SpruceEngine.Failure.self) {
                let _: Upgraded = try await SpruceEngine.run("updates.upgrade", Upgrade(token: token))
            }
        }
    }
}
