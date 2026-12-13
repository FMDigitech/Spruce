import Foundation
import Testing
@testable import Spruce

@MainActor
struct InterfaceStateTests {
    @Test func dashboardDoesNotStartAnApplicationScan() {
        let store = AppStore()
        #expect(store.sidebarKey == "dashboard")
        #expect(!store.isLoadingApplications)
        #expect(store.applications.isEmpty)
    }

    @Test func samplingEndsOnlyAfterLastViewCloses() {
        let processes = ProcessMonitor()
        let system = SystemMonitor()
        for _ in 0..<2 {
            processes.start()
            system.start()
        }
        processes.stop()
        system.stop()
        #expect(processes.isSampling && system.isSampling)
        processes.stop()
        system.stop()
        #expect(!processes.isSampling && !system.isSampling)
    }

    @Test func smartCareCannotRestartWhileAnotherCheckRuns() {
        let store = AppStore()
        store.isScanningDuplicates = true
        store.runSmartCare()
        #expect(store.isRunningSmartCare)
        #expect(store.smartCareScanProgress == 0)
        #expect(!store.isScanningJunk && !store.isScanningSpaceLens && !store.isScanningLoginItems)
    }

    @Test func cpuNeedsTwoRecentSamples() {
        let loop = SamplingLoop(interval: .seconds(2))
        let start = ContinuousClock.now
        #expect(!loop.record(at: start))
        #expect(loop.record(at: start + .milliseconds(500)))
        #expect(!loop.record(at: start + .seconds(15)))
        #expect(loop.record(at: start + .seconds(16)))
    }

    @Test func menuHealthUsesResourcePressureAndPendingCleanup() {
        let normal = SystemStats(cpuUsage: 0.2, memoryUsedFraction: 0.6,
                                 memoryUsedBytes: 60, memoryTotalBytes: 100,
                                 diskFreeBytes: 50, diskTotalBytes: 100)
        #expect(normal.healthScore(hasItems: false) == 100)
        #expect(normal.healthScore(hasItems: true) == 93)
        let busy = SystemStats(cpuUsage: 1, memoryUsedFraction: 1,
                               memoryUsedBytes: 100, memoryTotalBytes: 100,
                               diskFreeBytes: 0, diskTotalBytes: 100)
        #expect(busy.healthScore(hasItems: false) == 78)
    }

    @Test func reopeningMenuKeepsCurrentReadingUntilNextTick() async throws {
        let monitor = ProcessMonitor()
        await monitor.refresh()
        #expect(!monitor.hasCPUSample)
        await monitor.refresh()
        #expect(monitor.hasCPUSample)
        let current = monitor.processes
        monitor.start()
        monitor.stop()
        monitor.start()
        defer { monitor.stop() }
        try await Task.sleep(for: .milliseconds(150))
        #expect(monitor.processes == current)
    }

    @Test func rankingsFollowTheCurrentSample() async {
        let monitor = ProcessMonitor()
        #expect(monitor.ranked(by: .memory).isEmpty)
        for _ in 0..<2 {
            await monitor.refresh()
            let snapshot = monitor.processes
            #expect(!snapshot.isEmpty)
            #expect(monitor.ranked(by: .memory) == snapshot.sorted { $0.memoryBytes > $1.memoryBytes })
            #expect(monitor.ranked(by: .cpu) == snapshot.sorted { $0.cpuFraction > $1.cpuFraction })
            #expect(monitor.ranked(by: .cpu).prefix(4) == monitor.ranked(by: .cpu).prefix(40).prefix(4))
        }
    }

    @Test func smartCareExcludesPrivacyAndUpdatesAfterSelection() async {
        let store = AppStore()
        let cache = URL(fileURLWithPath: "/tmp/spruce-browser-cache")
        store.browserDataItems = [BrowserDataItem(browserName: "Safari", url: cache, size: 20, isSelected: true)]
        #expect(store.hasReclaimableItems)
        #expect(await store.smartCareReclaimableBytes() == 0)
        store.browserDataItems = []
        let file = DuplicateFile(url: cache, size: 20, modificationDate: nil, isSelected: false)
        let other = DuplicateFile(url: URL(fileURLWithPath: "/tmp/spruce-copy"), size: 20, modificationDate: nil, isSelected: false)
        let group = DuplicateGroup(files: [other, file])
        store.duplicateGroups = [group]
        #expect(!store.hasReclaimableItems)
        let revision = store.cleanupRevision
        store.updateDuplicateFile(file, in: group, selected: true)
        #expect(store.cleanupRevision != revision)
        #expect(store.hasReclaimableItems)
        #expect(await store.smartCareReclaimableBytes() == 20)
        store.junkScanResult = JunkScanResult(items: [
            JunkItem(url: cache, category: .appCaches, size: 20, reason: "Cache", isSelected: true)
        ], trashSize: 0)
        #expect(await store.smartCareReclaimableBytes() == 20)
    }

    @Test func leavingInspectionDiscardsLateErrors() async throws {
        let store = AppStore()
        store.inspect(url: URL(fileURLWithPath: "/etc/hosts"))
        #expect(store.sidebarKey == "uninstaller")
        store.route = .settings
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.sidebarKey == "settings")
        #expect(store.errorMessage == nil)
    }

    // MARK: - Duplicate sets always keep a copy

    private func makeGroup(_ names: [String]) -> DuplicateGroup {
        DuplicateGroup(files: names.enumerated().map { index, name in
            DuplicateFile(url: URL(fileURLWithPath: "/tmp/spruce-dupes/\(name)"), size: 10, modificationDate: nil, isSelected: index > 0)
        })
    }

    @Test func theLastCopyOfASetCannotBeSelectedForRemoval() {
        let store = AppStore()
        let group = makeGroup(["a", "b"])
        store.duplicateGroups = [group]
        // "a" is the only copy not selected: ticking it would leave nothing.
        store.updateDuplicateFile(group.files[0], in: group, selected: true)
        #expect(store.duplicateGroups[0].files.filter { !$0.isSelected }.count == 1)
        #expect(!store.duplicateGroups[0].files[0].isSelected)
    }

    @Test func keepingAnotherCopySwitchesWhichOneStays() {
        let store = AppStore()
        let group = makeGroup(["a", "b", "c"])
        store.duplicateGroups = [group]
        store.keepDuplicate(group.files[2], in: group)
        let files = store.duplicateGroups[0].files
        #expect(files.map(\.isSelected) == [true, true, false])
    }

    @Test func severalCopiesMayBeKeptAsLongAsOneIs() {
        let store = AppStore()
        let group = makeGroup(["a", "b", "c"])
        store.duplicateGroups = [group]
        store.updateDuplicateFile(group.files[1], in: group, selected: false)
        #expect(store.duplicateGroups[0].files.map(\.isSelected) == [false, false, true])
    }

    @Test func aStaleSelectionOfEveryCopyStillSendsOneCopyAsKept() {
        let store = AppStore()
        var group = makeGroup(["a", "b", "c"])
        for index in group.files.indices { group.files[index].isSelected = true }
        store.duplicateGroups = [group]
        let sets = store.pendingDuplicateSets()
        #expect(sets.count == 1)
        #expect(sets[0].keep.map(\.lastPathComponent) == ["a"])
        #expect(sets[0].remove.map(\.lastPathComponent) == ["b", "c"])
    }

    @Test func aSetWithNothingSelectedSendsNothing() {
        let store = AppStore()
        var group = makeGroup(["a", "b"])
        group.files[1].isSelected = false
        store.duplicateGroups = [group]
        #expect(store.pendingDuplicateSets().isEmpty)
    }

    @Test func theEngineRefusesToRemoveASetWhoseKeptCopyIsGone() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SpruceDupeGuard-\(UUID().uuidString)", isDirectory: true)
        let trash = root.appendingPathComponent("trash", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let kept = root.appendingPathComponent("kept.bin")
        let extra = root.appendingPathComponent("extra.bin")
        let lone = root.appendingPathComponent("lone.bin")
        try Data(repeating: 3, count: 8_000).write(to: kept)
        try Data(repeating: 3, count: 8_000).write(to: extra)
        try Data(repeating: 4, count: 8_000).write(to: lone)
        let vanished = root.appendingPathComponent("vanished.bin") // kept at scan time, deleted since

        let result = await RemovalService.removeDuplicates([
            .init(keep: [kept], remove: [extra]),
            .init(keep: [vanished], remove: [lone]),
        ], trashDirectory: trash)

        #expect(result.moved.map(\.originalPath) == [extra.path])
        #expect(result.protectedSets == 1)
        #expect(FileManager.default.fileExists(atPath: kept.path))
        #expect(FileManager.default.fileExists(atPath: lone.path), "the only remaining copy was not touched")
        #expect(result.skipped.contains(lone.path))
    }

    // MARK: - Exclusions

    @Test func anExclusionCoversItsFolderAndWhatIsInsideButNotLookalikes() {
        let excluded = ["/Users/me/Code/admin", "/Users/me/Desktop/GitHub/"]
        #expect(ExclusionService.covers(excluded, path: "/Users/me/Code/admin"))
        #expect(ExclusionService.covers(excluded, path: "/Users/me/Code/admin/node_modules"))
        #expect(ExclusionService.covers(excluded, path: "/Users/me/desktop/github/app/target"), "case-insensitive like the engine")
        #expect(!ExclusionService.covers(excluded, path: "/Users/me/Code/admin2"))
        #expect(!ExclusionService.covers(excluded, path: "/Users/me/Code"))
    }

    @Test func excludingTheKeptCopyPromotesAnotherInsteadOfSelectingEverything() {
        let store = AppStore()
        var group = makeGroup(["a", "b", "c"])
        group.files[0].isSelected = false
        store.duplicateGroups = [group]
        store.excludedPaths = ["/tmp/spruce-dupes/a"]
        store.pruneExcludedResultsForTesting()
        let files = store.duplicateGroups[0].files
        #expect(files.map { $0.url.lastPathComponent } == ["b", "c"])
        #expect(files.contains { !$0.isSelected }, "one copy is always left to keep")
    }
}
