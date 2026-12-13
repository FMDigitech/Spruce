import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class AppStore {
    enum Route {
        case dashboard
        case home
        case readingApplication(URL)
        case analyzing(ApplicationItem)
        case analyzingMultiple([ApplicationItem])
        case review(AnalysisResult)
        case multiReview([AnalysisResult])
        case completed(UninstallRecord)
        case multiCompleted([UninstallRecord])
        case history
        case settings
        case homebrew
        case junk
        case duplicates
        case spaceLens
        case optimization
        case privacy
        case maintenance
        case shredder
        case activity
        case slimming
        case updates
    }

    /// Which sidebar row a given route belongs to, for highlighting — routes with associated
    /// values (like `.review(AnalysisResult)`) can't derive `Equatable` cheaply since some of
    /// their payloads (e.g. `AnalysisResult`) aren't `Equatable` themselves, so this maps every
    /// case to a plain, comparable key instead of comparing routes directly.
    var sidebarKey: String {
        switch route {
        case .dashboard: "dashboard"
        case .home, .readingApplication, .analyzing, .analyzingMultiple, .review, .multiReview, .completed, .multiCompleted:
            "uninstaller"
        case .history: "history"
        case .settings: "settings"
        case .homebrew: "homebrew"
        case .junk: "junk"
        case .duplicates: "duplicates"
        case .spaceLens: "spaceLens"
        case .optimization: "optimization"
        case .privacy: "privacy"
        case .maintenance: "maintenance"
        case .shredder: "shredder"
        case .activity: "activity"
        case .slimming: "slimming"
        case .updates: "updates"
        }
    }

    @ObservationIgnored private var inspection: Task<Void, Never>?
    var route: Route = .dashboard {
        didSet {
            // Leaving an inspection must not let a late result take over another tool.
            inspection?.cancel()
            inspection = nil
        }
    }
    var applications: [ApplicationItem] = []
    private var catalogLoad: Task<Void, Never>?
    var isLoadingApplications: Bool { catalogLoad != nil }
    var errorMessage: String?
    var pendingRunningApplication: ApplicationItem?
    var pendingRunningApplications: [ApplicationItem] = []
    var isRemoving = false
    var history: [UninstallRecord] = HistoryPersistence.load()
    let privilegedHelper = PrivilegedHelperManager()

    var homebrewPackages: [HomebrewPackage] = []
    var isLoadingHomebrew = false
    var isHomebrewAvailable: Bool { HomebrewCatalog.locateBrewExecutable() != nil }
    /// Owned here (not by the view) so an upgrade that is running survives leaving the screen.
    let updates = UpdatesModel()

    let trashMonitor = TrashMonitor()
    @ObservationIgnored @AppStorage("trashMonitorEnabled") var isTrashMonitorEnabled = true

    @ObservationIgnored @AppStorage("deepScan") var deepScan = false
    @ObservationIgnored @AppStorage("scanDeveloperFiles") var scanDeveloperFiles = true
    @ObservationIgnored @AppStorage("scanOrphanedLeftovers") var scanOrphanedLeftovers = true
    @ObservationIgnored @AppStorage("scanLargeStorage") var scanLargeStorage = true
    @ObservationIgnored @AppStorage("reclaimReminderEnabled") var reclaimReminderEnabled = false
    @ObservationIgnored @AppStorage("includeSystemApplications") var includeSystemApplications = false
    @ObservationIgnored @AppStorage("startHiddenAtLogin") var startHiddenAtLogin = true
    @ObservationIgnored @AppStorage("hasSeenFullDiskAccessExplanation") private var hasSeenFullDiskAccessExplanation = false
    var showsFullDiskAccessExplanation = false
    var isSetupBannerDismissed = false
    var hasFullDiskAccess = AppStore.probeFullDiskAccess()
    // `deinit` is nonisolated, so the lifecycle-owned notification token must be
    // accessible there. It is written only during initialization and read only
    // while the store is being destroyed.
    @ObservationIgnored nonisolated(unsafe) private var activationObserver: NSObjectProtocol?

    init() {
        if isTrashMonitorEnabled {
            trashMonitor.start()
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshSetupStatus() }
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    /// Re-checks the privileged helper after the user acts in System Settings and switches
    /// back to the app.
    func refreshSetupStatus() {
        privilegedHelper.refreshStatus()
        hasFullDiskAccess = Self.probeFullDiskAccess()
    }

    /// macOS refuses to open the TCC databases without Full Disk Access and, unlike touching another
    /// app's container, never raises a prompt. Either database being readable means the grant is active.
    nonisolated static func probeFullDiskAccess() -> Bool {
        [
            URL(filePath: NSHomeDirectory()).appending(path: "Library/Application Support/com.apple.TCC/TCC.db"),
            URL(filePath: "/Library/Application Support/com.apple.TCC/TCC.db")
        ].contains { (try? FileHandle(forReadingFrom: $0)) != nil }
    }

    var visibleApplications: [ApplicationItem] {
        includeSystemApplications ? applications : applications.filter { !$0.isSystemApplication }
    }

    func refreshApplications() {
        guard !isLoadingApplications else { return }
        catalogLoad = Task {
            applications = await ApplicationCatalog.loadApplications()
            catalogLoad = nil
        }
    }

    func inspect(_ application: ApplicationItem, applicationAlreadyTrashed: Bool = false) {
        #if DEBUG
        let isDemoApp = DemoData.isEnabled // invented apps have no bundle on disk
        #else
        let isDemoApp = false
        #endif
        guard isDemoApp || FileManager.default.fileExists(atPath: application.url.path) else {
            errorMessage = CatalogError.unavailableApplication.localizedDescription
            return
        }

        route = .analyzing(application)
        inspection = Task {
            // Finder and the Trash watcher can start here without ever opening
            // Uninstaller. Include other installed apps in name matching either way.
            if applications.isEmpty {
                refreshApplications()
                await catalogLoad?.value
            }
            guard !Task.isCancelled else { return }
            let otherNames = applications.filter { $0.id != application.id }.map(\.name)
            let result = await LeftoverAnalyzer.analyze(
                application,
                deepScan: deepScan,
                otherApplicationNames: otherNames,
                applicationAlreadyTrashed: applicationAlreadyTrashed
            )
            guard !Task.isCancelled else { return }
            route = .review(result)
        }
    }

    /// Entry point for TrashMonitor's "you moved this to Trash — remove leftovers too?" prompt.
    func inspectTrashedApplication(_ application: ApplicationItem) {
        trashMonitor.dismissDetection()
        inspect(application, applicationAlreadyTrashed: true)
    }

    func dismissTrashedApplicationDetection() {
        trashMonitor.dismissDetection()
    }

    func setTrashMonitorEnabled(_ enabled: Bool) {
        isTrashMonitorEnabled = enabled
        if enabled {
            trashMonitor.start()
        } else {
            trashMonitor.stop()
        }
    }

    func inspect(url: URL) {
        route = .readingApplication(url)
        inspection = Task {
            let item = await ApplicationCatalog.readApplication(at: url)
            guard !Task.isCancelled else { return }
            guard let item else {
                goHome()
                errorMessage = CatalogError.notAnApplication.localizedDescription
                return
            }
            inspect(item)
        }
    }

    /// Entry point for the Finder Sync Extension's "Uninstall with Spruce" context menu
    /// item, delivered via the `spruce://inspect?path=...` URL scheme.
    func inspectFromExternalRequest(_ url: URL) {
        guard url.scheme == "spruce", url.host == "inspect",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let path = components.queryItems?.first(where: { $0.name == "path" })?.value
        else { return }
        inspect(url: URL(fileURLWithPath: path))
    }

    func inspectMultiple(_ applications: [ApplicationItem]) {
        let available = applications.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard !available.isEmpty else {
            errorMessage = CatalogError.unavailableApplication.localizedDescription
            return
        }

        route = .analyzingMultiple(available)

        inspection = Task {
            var results: [AnalysisResult] = []
            for application in available {
                let otherNames = applications.filter { $0.id != application.id }.map(\.name)
                results.append(await LeftoverAnalyzer.analyze(application, deepScan: deepScan, otherApplicationNames: otherNames))
                guard !Task.isCancelled else { return }
            }
            guard !results.isEmpty else {
                errorMessage = "None of the selected applications could be inspected."
                route = .home
                return
            }
            route = .multiReview(results)
        }
    }

    /// A protected (system-owned) file can only be selected when the privileged helper is
    /// installed, since only the helper can actually move it to Trash (§7.10/§12). Without
    /// `helperAvailable`, these updates must reject the file exactly like before.
    func updateFile(_ file: RelatedFile, selected: Bool, helperAvailable: Bool) {
        guard case var .review(result) = route,
              let index = result.files.firstIndex(where: { $0.id == file.id }),
              !result.files[index].isProtected || helperAvailable else { return }
        result.files[index].isSelected = selected
        route = .review(result)
    }

    func updateCategory(_ category: FileCategory, selected: Bool, helperAvailable: Bool) {
        guard case var .review(result) = route else { return }
        for index in result.files.indices
        where result.files[index].category == category && (!result.files[index].isProtected || helperAvailable) {
            result.files[index].isSelected = selected
        }
        route = .review(result)
    }

    func updateFile(_ file: RelatedFile, in application: ApplicationItem, selected: Bool, helperAvailable: Bool) {
        guard case var .multiReview(results) = route,
              let resultIndex = results.firstIndex(where: { $0.application.id == application.id }),
              let fileIndex = results[resultIndex].files.firstIndex(where: { $0.id == file.id }),
              !results[resultIndex].files[fileIndex].isProtected || helperAvailable else { return }
        results[resultIndex].files[fileIndex].isSelected = selected
        route = .multiReview(results)
    }

    func updateCategory(_ category: FileCategory, in application: ApplicationItem, selected: Bool, helperAvailable: Bool) {
        guard case var .multiReview(results) = route,
              let resultIndex = results.firstIndex(where: { $0.application.id == application.id }) else { return }
        for index in results[resultIndex].files.indices
        where results[resultIndex].files[index].category == category
            && (!results[resultIndex].files[index].isProtected || helperAvailable) {
            results[resultIndex].files[index].isSelected = selected
        }
        route = .multiReview(results)
    }

    func removeFromMultiReview(_ application: ApplicationItem) {
        guard case var .multiReview(results) = route else { return }
        results.removeAll { $0.application.id == application.id }
        route = results.isEmpty ? .home : .multiReview(results)
    }

    func requestRemoval() {
        guard case let .review(result) = route, !result.selectedFiles.isEmpty else { return }
        let running = NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == result.application.bundleIdentifier && !$0.isTerminated
        }
        if running != nil {
            pendingRunningApplication = result.application
        } else {
            performRemoval(result)
        }
    }

    func quitAndContinue() {
        guard case let .review(result) = route else { return }
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == result.application.bundleIdentifier && !$0.isTerminated
        }
        running.forEach { $0.terminate() }
        pendingRunningApplication = nil
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            performRemoval(result)
        }
    }

    func cancelRunningWarning() {
        pendingRunningApplication = nil
    }

    func requestMultiRemoval() {
        guard case let .multiReview(results) = route, results.contains(where: { !$0.selectedFiles.isEmpty }) else { return }
        let running = results.map(\.application).filter { application in
            NSWorkspace.shared.runningApplications.contains {
                $0.bundleIdentifier == application.bundleIdentifier && !$0.isTerminated
            }
        }
        if running.isEmpty {
            performMultiRemoval(results)
        } else {
            pendingRunningApplications = running
        }
    }

    func quitAndContinueMultiple() {
        guard case let .multiReview(results) = route else { return }
        let bundleIDs = Set(pendingRunningApplications.map(\.bundleIdentifier))
        NSWorkspace.shared.runningApplications
            .filter { bundleIDs.contains($0.bundleIdentifier ?? "") && !$0.isTerminated }
            .forEach { $0.terminate() }
        pendingRunningApplications = []
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            performMultiRemoval(results)
        }
    }

    func cancelMultiRunningWarning() {
        pendingRunningApplications = []
    }

    /// Puts back whatever of the record is still recoverable. Items that are no longer in the
    /// Trash stay on the record (so the summary stays honest) and the user is told how many.
    func restore(_ record: UninstallRecord) {
        Task {
            let unprivilegedItems = record.items.filter { !$0.isPrivileged }
            let privilegedItems = record.items.filter(\.isPrivileged)
            let unprivilegedRecord = record.replacingItems(unprivilegedItems)

            async let unprivilegedFailures = RemovalService.restore(unprivilegedRecord)
            var privilegedFailures: [String] = []
            if !privilegedItems.isEmpty {
                let response = await privilegedHelper.restore(privilegedItems.map {
                    PrivilegedRestoreRequestItem(originalPath: $0.originalPath, stagedPath: $0.trashPath)
                })
                privilegedFailures = response.failedOriginalPaths
            }

            // The engine names a failure by trash path (already gone) or original path (could not move back).
            let failed = Set(await unprivilegedFailures + privilegedFailures)
            let remaining = record.items.filter { failed.contains($0.trashPath) || failed.contains($0.originalPath) }
            let restoredCount = record.items.count - remaining.count

            if let index = history.firstIndex(where: { $0.id == record.id }) {
                if remaining.isEmpty {
                    history.remove(at: index)
                } else {
                    history[index] = record.replacingItems(remaining)
                }
                HistoryPersistence.save(history)
            }
            if restoredCount > 0, record.kind == .uninstall { refreshApplications() }
            if !remaining.isEmpty {
                errorMessage = restoredCount == 0
                    ? "Nothing could be restored: the items are no longer in the Trash."
                    : "Restored \(restoredCount) of \(record.items.count) items. The rest are no longer in the Trash."
            }
        }
    }

    /// Drops an entry whose items can no longer be recovered. Nothing on disk is touched.
    func dismissHistory(_ record: UninstallRecord) {
        history.removeAll { $0.id == record.id }
        HistoryPersistence.save(history)
    }

    func deletePermanently(_ record: UninstallRecord) {
        Task {
            let unprivilegedItems = record.items.filter { !$0.isPrivileged }
            let privilegedItems = record.items.filter(\.isPrivileged)
            let unprivilegedRecord = UninstallRecord(
                id: record.id,
                applicationName: record.applicationName,
                bundleIdentifier: record.bundleIdentifier,
                date: record.date,
                items: unprivilegedItems,
                skippedPaths: record.skippedPaths
            )

            async let unprivilegedFailures = RemovalService.deletePermanently(unprivilegedRecord)
            var privilegedFailures: [String] = []
            if !privilegedItems.isEmpty {
                let response = await privilegedHelper.deletePermanently(privilegedItems.map(\.trashPath))
                privilegedFailures = response.failedStagedPaths
            }

            let failures = await unprivilegedFailures + privilegedFailures
            history.removeAll { $0.id == record.id }
            HistoryPersistence.save(history)
            if !failures.isEmpty {
                errorMessage = "Some items could not be deleted. They may already be gone."
            }
        }
    }

    func showInTrash() {
        NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()).appending(path: ".Trash"))
    }

    func setReclaimReminder(_ enabled: Bool) {
        reclaimReminderEnabled = enabled
        ReclaimReminder.shared.configure(enabled: enabled)
    }

    func setDeepScan(_ enabled: Bool) {
        deepScan = enabled
        if enabled && !hasSeenFullDiskAccessExplanation {
            showsFullDiskAccessExplanation = true
            hasSeenFullDiskAccessExplanation = true
        }
    }

    func openFullDiskAccessSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }

    func goHome() {
        route = .home
        refreshApplications()
    }

    func showDashboard() {
        route = .dashboard
    }

    func showHomebrew() {
        route = .homebrew
        loadHomebrewPackages()
    }

    func loadHomebrewPackages() {
        guard !isLoadingHomebrew else { return }
        isLoadingHomebrew = true
        Task {
            homebrewPackages = await HomebrewCatalog.loadPackages()
            isLoadingHomebrew = false
        }
    }

    private(set) var cleanupRevision = 0
    var junkScanResult: JunkScanResult? {
        didSet { cleanupRevision &+= 1 }
    }
    var isScanningJunk = false
    var isRemovingJunk = false
    private(set) var hasScannedJunk = false

    func showJunk() {
        route = .junk
        if junkScanResult == nil { scanJunk() }
    }

    func scanJunk() {
        guard !isScanningJunk else { return }
        hasScannedJunk = false
        isScanningJunk = true
        Task {
            junkScanResult = await JunkScanner.scan(
                deepScan: deepScan,
                developer: scanDeveloperFiles,
                orphans: scanOrphanedLeftovers,
                storage: scanLargeStorage
            )
            isScanningJunk = false
            hasScannedJunk = true
        }
    }

    func updateJunkItem(_ item: JunkItem, selected: Bool, helperAvailable: Bool) {
        guard var result = junkScanResult,
              let index = result.items.firstIndex(where: { $0.id == item.id }),
              !result.items[index].isProtected || helperAvailable else { return }
        result.items[index].isSelected = selected
        junkScanResult = result
    }

    func updateJunkCategory(_ category: JunkCategory, selected: Bool, helperAvailable: Bool) {
        guard var result = junkScanResult else { return }
        for index in result.items.indices
        where result.items[index].category == category && (!result.items[index].isProtected || helperAvailable) {
            result.items[index].isSelected = selected
        }
        junkScanResult = result
    }

    func removeSelectedJunk() {
        guard let result = junkScanResult, !result.selectedItems.isEmpty, !isRemovingJunk else { return }
        isRemovingJunk = true
        Task {
            let unprivileged = result.selectedItems.filter { !$0.isProtected }
            let privileged = result.selectedItems.filter(\.isProtected)

            async let unprivilegedOutcome = RemovalService.moveToTrash(urls: unprivileged.map(\.url))
            var privilegedResult = PrivilegedMoveResponse(moved: [], skipped: privileged.map(\.url.path))
            if privilegedHelper.isInstalled, !privileged.isEmpty {
                privilegedResult = await privilegedHelper.moveToPrivilegedTrash(
                    privileged.map { PrivilegedMoveRequestItem(originalPath: $0.url.path, size: $0.size) }
                )
            }

            let outcome = await unprivilegedOutcome
            let movedPaths = Set(outcome.moved.map(\.originalPath) + privilegedResult.moved.map(\.originalPath))
            recordCleanup(
                .junk,
                moved: outcome.moved + privilegedResult.moved.map {
                    RemovalRecordItem(originalPath: $0.originalPath, trashPath: $0.stagedPath, size: $0.size, isPrivileged: true)
                },
                skipped: outcome.skipped + privilegedResult.skipped
            )
            junkScanResult?.items.removeAll { movedPaths.contains($0.url.path) }
            isRemovingJunk = false
        }
    }

    func emptyTrash() {
        Task {
            if await RemovalService.emptyTrash() {
                junkScanResult?.trashSize = 0
            } else {
                errorMessage = "Some items could not be removed from Trash. Spruce left the displayed size unchanged."
            }
        }
    }

    var duplicateGroups: [DuplicateGroup] = [] {
        didSet { cleanupRevision &+= 1 }
    }
    var isScanningDuplicates = false
    var isRemovingDuplicates = false
    private(set) var hasScannedDuplicates = false

    func showDuplicates() {
        route = .duplicates
        if duplicateGroups.isEmpty { scanDuplicates() }
    }

    func scanDuplicates() {
        guard !isScanningDuplicates else { return }
        hasScannedDuplicates = false
        isScanningDuplicates = true
        Task {
            duplicateGroups = await DuplicateScanner.scan()
            isScanningDuplicates = false
            hasScannedDuplicates = true
        }
    }

    func updateDuplicateFile(_ file: DuplicateFile, in group: DuplicateGroup, selected: Bool) {
        guard let groupIndex = duplicateGroups.firstIndex(where: { $0.id == group.id }),
              let fileIndex = duplicateGroups[groupIndex].files.firstIndex(where: { $0.id == file.id }) else { return }
        // The last copy that is not selected for removal cannot be selected: every set keeps one.
        if selected, !duplicateGroups[groupIndex].files.contains(where: { !$0.isSelected && $0.id != file.id }) { return }
        duplicateGroups[groupIndex].files[fileIndex].isSelected = selected
    }

    /// "Keep this copy": every other copy in the set is selected for removal and this one is not.
    func keepDuplicate(_ file: DuplicateFile, in group: DuplicateGroup) {
        guard let groupIndex = duplicateGroups.firstIndex(where: { $0.id == group.id }),
              duplicateGroups[groupIndex].files.contains(where: { $0.id == file.id }) else { return }
        for index in duplicateGroups[groupIndex].files.indices {
            duplicateGroups[groupIndex].files[index].isSelected = duplicateGroups[groupIndex].files[index].id != file.id
        }
    }

    /// Sets the engine will be asked to act on. A set with nothing marked to keep keeps its first
    /// (oldest) copy, so what is sent never asks for the last copy.
    func pendingDuplicateSets() -> [RemovalService.DuplicateSet] {
        duplicateGroups.compactMap { group in
            var keep = group.files.filter { !$0.isSelected }.map(\.url)
            var remove = group.files.filter(\.isSelected).map(\.url)
            if keep.isEmpty, let first = remove.first {
                keep = [first]
                remove.removeFirst()
            }
            return remove.isEmpty ? nil : RemovalService.DuplicateSet(keep: keep, remove: remove)
        }
    }

    func removeSelectedDuplicates() {
        let sets = pendingDuplicateSets()
        guard !sets.isEmpty, !isRemovingDuplicates else { return }
        isRemovingDuplicates = true
        Task {
            let outcome = await RemovalService.removeDuplicates(sets)
            let movedPaths = Set(outcome.moved.map(\.originalPath))
            recordCleanup(.duplicates, moved: outcome.moved, skipped: outcome.skipped)
            for index in duplicateGroups.indices {
                duplicateGroups[index].files.removeAll { movedPaths.contains($0.url.path) }
            }
            duplicateGroups.removeAll { $0.files.count < 2 }
            if outcome.protectedSets > 0 {
                errorMessage = outcome.protectedSets == 1
                    ? "One set was left untouched because the copy you kept is no longer on disk. Rescan and review it."
                    : "\(outcome.protectedSets) sets were left untouched because the copy you kept is no longer on disk. Rescan and review them."
            }
            isRemovingDuplicates = false
        }
    }

    // MARK: - "Don't suggest again"

    /// Folders and files the user asked never to see again. The engine owns the list (so scheduled
    /// scans honour it too); this mirror drives the Settings card and keeps open results in sync.
    var excludedPaths: [String] = []

    func loadExclusions() {
        Task { excludedPaths = await ExclusionService.list() }
    }

    func exclude(_ url: URL) {
        Task {
            guard let list = await ExclusionService.add(url.path) else {
                errorMessage = "Spruce can't exclude \(url.lastPathComponent). Choose a specific folder or file."
                return
            }
            excludedPaths = list
            pruneExcludedResults()
        }
    }

    /// Takes the entry off the list. What it hid reappears on the next scan.
    func removeExclusion(_ path: String) {
        Task {
            if let list = await ExclusionService.remove(path) { excludedPaths = list }
        }
    }

    #if DEBUG
    func pruneExcludedResultsForTesting() { pruneExcludedResults() }
    #endif

    private func pruneExcludedResults() {
        junkScanResult?.items.removeAll { ExclusionService.covers(excludedPaths, path: $0.url.path) }
        for index in duplicateGroups.indices {
            duplicateGroups[index].files.removeAll { ExclusionService.covers(excludedPaths, path: $0.url.path) }
            // If the copy marked to keep was the excluded one, another copy takes its place.
            if !duplicateGroups[index].files.isEmpty, !duplicateGroups[index].files.contains(where: { !$0.isSelected }) {
                duplicateGroups[index].files[0].isSelected = false
            }
        }
        duplicateGroups.removeAll { $0.files.count < 2 }
    }

    var spaceLensResult: SpaceLensResult?
    var isScanningSpaceLens = false
    private(set) var hasScannedSpaceLens = false

    func showSpaceLens() {
        route = .spaceLens
        if spaceLensResult == nil { scanSpaceLens() }
    }

    /// Folders the user has opened below Home, outermost first. Empty means the Home overview.
    var spaceLensTrail: [SpaceLensLevel] = []
    private var spaceLensLevelTask: Task<Void, Never>?

    /// Loads one level on demand instead of walking the whole tree up front.
    func openSpaceLensFolder(_ folder: SpaceLensEntry) {
        guard folder.isDirectory else { return }
        spaceLensLevelTask?.cancel()
        spaceLensTrail.append(SpaceLensLevel(folder: folder, children: [], isLoading: true))
        let id = folder.id
        spaceLensLevelTask = Task {
            let children = await SpaceLensScanner.children(of: folder.url)
            guard !Task.isCancelled,
                  let index = spaceLensTrail.firstIndex(where: { $0.id == id }) else { return }
            spaceLensTrail[index].children = children ?? []
            spaceLensTrail[index].isLoading = false
        }
    }

    /// Goes back to the Home overview (`nil`) or to an already loaded ancestor level.
    func navigateSpaceLens(to level: SpaceLensLevel?) {
        spaceLensLevelTask?.cancel()
        guard let level, let index = spaceLensTrail.firstIndex(where: { $0.id == level.id }) else {
            spaceLensTrail.removeAll()
            return
        }
        spaceLensTrail.removeSubrange((index + 1)...)
    }

    func scanSpaceLens() {
        guard !isScanningSpaceLens else { return }
        spaceLensLevelTask?.cancel()
        spaceLensTrail.removeAll()
        hasScannedSpaceLens = false
        isScanningSpaceLens = true
        Task {
            spaceLensResult = await SpaceLensScanner.scan()
            isScanningSpaceLens = false
            hasScannedSpaceLens = true
        }
    }
    var loginItems: [LoginItem] = []
    var isScanningLoginItems = false
    var isRemovingLoginItems = false
    private(set) var hasScannedLoginItems = false
    private var approvedLoginItemKeys = LoginItemApprovalPersistence.load(from: .standard)

    var unreviewedLoginCount: Int {
        loginItems.lazy.filter { !$0.isApproved }.count
    }

    func showOptimization() {
        route = .optimization
        if loginItems.isEmpty { scanLoginItems() }
    }

    func scanLoginItems() {
        guard !isScanningLoginItems else { return }
        hasScannedLoginItems = false
        isScanningLoginItems = true
        Task {
            let scannedItems = await OptimizationScanner.scanLoginItems()
            loginItems = scannedItems.map { item in
                var item = item
                item.isApproved = approvedLoginItemKeys.contains(item.approvalKey)
                return item
            }
            isScanningLoginItems = false
            hasScannedLoginItems = true
        }
    }

    func updateLoginItem(_ item: LoginItem, selected: Bool, helperAvailable: Bool) {
        guard let index = loginItems.firstIndex(where: { $0.id == item.id }),
              !loginItems[index].isSystemScope || helperAvailable else { return }
        loginItems[index].isSelected = selected
        if selected, loginItems[index].isApproved {
            approvedLoginItemKeys.remove(loginItems[index].approvalKey)
            loginItems[index].isApproved = false
            persistApprovedLoginItems()
        }
    }

    func setLoginItemApproved(_ item: LoginItem, approved: Bool) {
        guard let index = loginItems.firstIndex(where: { $0.id == item.id }) else { return }
        let key = loginItems[index].approvalKey
        loginItems[index].isApproved = approved
        if approved {
            loginItems[index].isSelected = false
            approvedLoginItemKeys.insert(key)
        } else {
            approvedLoginItemKeys.remove(key)
        }
        persistApprovedLoginItems()
    }

    func removeSelectedLoginItems() {
        let selected = loginItems.filter(\.isSelected)
        guard !selected.isEmpty, !isRemovingLoginItems else { return }
        isRemovingLoginItems = true
        Task {
            let unprivileged = selected.filter { !$0.isSystemScope }
            let privileged = selected.filter(\.isSystemScope)

            async let unprivilegedOutcome = RemovalService.moveToTrash(urls: unprivileged.map(\.url))
            var privilegedResult = PrivilegedMoveResponse(moved: [], skipped: privileged.map(\.url.path))
            if privilegedHelper.isInstalled, !privileged.isEmpty {
                privilegedResult = await privilegedHelper.moveToPrivilegedTrash(
                    privileged.map { PrivilegedMoveRequestItem(originalPath: $0.url.path, size: $0.size) }
                )
            }

            let outcome = await unprivilegedOutcome
            let movedPaths = Set(outcome.moved.map(\.originalPath) + privilegedResult.moved.map(\.originalPath))
            let movedApprovalKeys = Set(
                loginItems
                    .filter { movedPaths.contains($0.url.path) }
                    .map(\.approvalKey)
            )
            recordCleanup(
                .loginItems,
                moved: outcome.moved + privilegedResult.moved.map {
                    RemovalRecordItem(originalPath: $0.originalPath, trashPath: $0.stagedPath, size: $0.size, isPrivileged: true)
                },
                skipped: outcome.skipped + privilegedResult.skipped
            )
            approvedLoginItemKeys.subtract(movedApprovalKeys)
            persistApprovedLoginItems()
            loginItems.removeAll { movedPaths.contains($0.url.path) }
            isRemovingLoginItems = false
        }
    }

    private func persistApprovedLoginItems() {
        LoginItemApprovalPersistence.save(approvedLoginItemKeys, to: .standard)
    }
    var browserDataItems: [BrowserDataItem] = []
    var isScanningPrivacy = false
    var isRemovingPrivacy = false
    private(set) var hasScannedPrivacy = false

    func showPrivacy() {
        route = .privacy
        if browserDataItems.isEmpty { scanPrivacy() }
    }

    func scanPrivacy() {
        guard !isScanningPrivacy else { return }
        hasScannedPrivacy = false
        isScanningPrivacy = true
        Task {
            browserDataItems = await PrivacyScanner.scan()
            isScanningPrivacy = false
            hasScannedPrivacy = true
        }
    }

    func updateBrowserDataItem(_ item: BrowserDataItem, selected: Bool) {
        guard let index = browserDataItems.firstIndex(where: { $0.id == item.id }) else { return }
        browserDataItems[index].isSelected = selected
    }

    func removeSelectedBrowserData() {
        let selectedURLs = browserDataItems.filter(\.isSelected).map(\.url)
        guard !selectedURLs.isEmpty, !isRemovingPrivacy else { return }
        isRemovingPrivacy = true
        Task {
            let outcome = await RemovalService.moveToTrash(urls: selectedURLs)
            let movedPaths = Set(outcome.moved.map(\.originalPath))
            recordCleanup(.privacy, moved: outcome.moved, skipped: outcome.skipped)
            browserDataItems.removeAll { movedPaths.contains($0.url.path) }
            isRemovingPrivacy = false
        }
    }
    var maintenanceResults: [MaintenanceAction: MaintenanceOutcome] = [:]
    var runningMaintenanceActions: Set<MaintenanceAction> = []

    func showMaintenance() { route = .maintenance }

    func showActivity() { route = .activity }
    func showSlimming() { route = .slimming }
    func showUpdates() { route = .updates }

    func runMaintenanceAction(_ action: MaintenanceAction) {
        guard !runningMaintenanceActions.contains(action) else { return }
        runningMaintenanceActions.insert(action)
        Task {
            let result: MaintenanceOutcome
            if let privilegedAction = action.privilegedAction {
                guard privilegedHelper.isInstalled else {
                    maintenanceResults[action] = .failure("Install and approve the Spruce helper in Settings first.")
                    runningMaintenanceActions.remove(action)
                    return
                }
                let response = await privilegedHelper.runMaintenance(privilegedAction)
                result = response.succeeded
                    ? .success
                    : .failure(response.errorMessage ?? "The maintenance action failed.")
            } else {
                result = await MaintenanceRunner.run(action)
            }
            maintenanceResults[action] = result
            runningMaintenanceActions.remove(action)
        }
    }
    var shredItems: [ShredItem] = []
    var shredPasses = 3
    var isShredding = false

    func showShredder() { route = .shredder }

    func addShredFiles(_ urls: [URL]) {
        for url in urls {
            guard !shredItems.contains(where: { $0.url == url }) else { continue }
            shredItems.append(ShredItem(url: url, size: LeftoverAnalyzer.recursiveSize(of: url)))
        }
    }

    func removeShredItem(_ item: ShredItem) {
        shredItems.removeAll { $0.id == item.id }
    }

    func shredAll() {
        guard !shredItems.isEmpty, !isShredding else { return }
        isShredding = true
        Task {
            let urls = shredItems.map(\.url)
            let outcome = await SecureShredder.shred(urls, passes: shredPasses)
            let succeededSet = Set(outcome.succeeded)
            shredItems.removeAll { succeededSet.contains($0.url) }
            if !outcome.failed.isEmpty {
                errorMessage = "\(outcome.failed.count) file(s) could not be shredded. They may be read-only or in a protected location."
            }
            isShredding = false
        }
    }

    func uninstallHomebrewPackage(_ package: HomebrewPackage, zap: Bool) {
        Task {
            let succeeded = await HomebrewService.uninstall(package, zap: zap)
            if succeeded {
                homebrewPackages.removeAll { $0.id == package.id }
            } else {
                errorMessage = "Couldn't uninstall \(package.name). It may already be removed, or Homebrew reported an error."
            }
        }
    }

    private func insertHistory(_ records: [UninstallRecord]) {
        history.insert(contentsOf: records, at: 0)
        history = Array(history.prefix(HistoryPersistence.limit))
        HistoryPersistence.save(history)
    }

    /// Records a cleanup (what moved to the Trash, what was skipped) so it can be reviewed and
    /// restored later. Nothing is recorded when there was nothing to do.
    private func recordCleanup(_ kind: HistoryKind, moved: [RemovalRecordItem], skipped: [String]) {
        guard !moved.isEmpty || !skipped.isEmpty else { return }
        insertHistory([.cleanup(kind, items: moved, skippedPaths: skipped)])
    }

    /// Moves both the unprivileged (app-writable) and privileged (helper-only) portions of
    /// a selection, merging the results into one set of `RemovalRecordItem`s.
    private func moveSelectedFiles(_ files: [RelatedFile]) async -> (items: [RemovalRecordItem], skipped: [String]) {
        let unprivileged = files.filter { !$0.isProtected }
        let privileged = files.filter(\.isProtected)

        async let unprivilegedOutcome = RemovalService.moveToTrash(unprivileged)

        var privilegedResult = PrivilegedMoveResponse(moved: [], skipped: privileged.map(\.url.path))
        if privilegedHelper.isInstalled, !privileged.isEmpty {
            privilegedResult = await privilegedHelper.moveToPrivilegedTrash(
                privileged.map { PrivilegedMoveRequestItem(originalPath: $0.url.path, size: $0.size) }
            )
        }

        let outcome = await unprivilegedOutcome
        for item in outcome.moved {
            trashMonitor.noteSelfMove(URL(fileURLWithPath: item.trashPath).lastPathComponent)
        }

        var items = outcome.moved
        items += privilegedResult.moved.map {
            RemovalRecordItem(originalPath: $0.originalPath, trashPath: $0.stagedPath, size: $0.size, isPrivileged: true)
        }
        return (items, outcome.skipped + privilegedResult.skipped)
    }

    private func performRemoval(_ result: AnalysisResult) {
        guard !isRemoving else { return }
        isRemoving = true
        Task {
            let outcome = await moveSelectedFiles(result.selectedFiles)
            isRemoving = false
            guard !outcome.items.isEmpty else {
                errorMessage = "Nothing was moved. Check file permissions and try again."
                return
            }
            let record = UninstallRecord(
                id: UUID(),
                applicationName: result.application.name,
                bundleIdentifier: result.application.bundleIdentifier,
                date: Date(),
                items: outcome.items,
                skippedPaths: outcome.skipped
            )
            insertHistory([record])
            route = .completed(record)
        }
    }

    private func performMultiRemoval(_ results: [AnalysisResult]) {
        guard !isRemoving else { return }
        isRemoving = true
        Task {
            var records: [UninstallRecord] = []
            for result in results where !result.selectedFiles.isEmpty {
                let outcome = await moveSelectedFiles(result.selectedFiles)
                guard !outcome.items.isEmpty else { continue }
                records.append(UninstallRecord(
                    id: UUID(),
                    applicationName: result.application.name,
                    bundleIdentifier: result.application.bundleIdentifier,
                    date: Date(),
                    items: outcome.items,
                    skippedPaths: outcome.skipped
                ))
            }
            isRemoving = false
            guard !records.isEmpty else {
                errorMessage = "Nothing was moved. Check file permissions and try again."
                return
            }
            insertHistory(records)
            route = .multiCompleted(records)
        }
    }

    // MARK: - Smart Care dashboard

    var isRunningSmartCare: Bool {
        isScanningJunk || isScanningDuplicates || isScanningSpaceLens || isScanningLoginItems || updates.isScanning
    }

    var smartCareScanProgress: Double {
        let flags = [hasScannedJunk, hasScannedDuplicates, hasScannedSpaceLens, hasScannedLoginItems, updates.hasScanned]
        return Double(flags.filter { $0 }.count) / Double(flags.count)
    }

    var hasJunk: Bool {
        junkScanResult?.items.contains { $0.size > 0 } == true
    }

    var hasSelectedDuplicates: Bool {
        duplicateGroups.contains { $0.files.contains { $0.isSelected && $0.size > 0 } }
    }

    /// Keep the path merge off the main actor, including construction of its input.
    func smartCareReclaimableBytes() async -> Int64 {
        let items = junkScanResult?.items ?? []
        let groups = duplicateGroups
        return await Task.detached(priority: .userInitiated) {
            // Unchecked items (iPhone backups, recent projects, Xcode archives) are offered, not promised.
            let junk = items.filter { $0.isSelected || $0.isProtected }.map { ($0.url, $0.size) }
            let duplicates = groups.flatMap {
                $0.files.lazy.filter(\.isSelected).map { ($0.url, $0.size) }
            }
            return ReclaimableSpaceCalculator.uniqueBytes(candidates: junk + duplicates)
        }.value
    }

    /// The menu only needs a yes/no answer. Avoid encoding and merging the full
    /// path list on every CPU tick. Privacy is included here, unlike Smart Care.
    var hasReclaimableItems: Bool {
        hasJunk || browserDataItems.contains { $0.size > 0 } || hasSelectedDuplicates
    }

    /// The dashboard and the status item can both request the same scan.
    func runSmartCare() {
        guard !isRunningSmartCare else { return }
        scanJunk()
        scanDuplicates()
        scanSpaceLens()
        scanLoginItems()
        // An upgrade in progress owns the Homebrew lock; keep its previous result instead of queuing a second brew.
        if !updates.isBusy {
            updates.hasScanned = false
            updates.scan()
        }
    }
}

enum ReclaimableSpaceCalculator {
    nonisolated private struct Candidate: Encodable {
        let path: String
        let size: Int64
    }

    nonisolated private struct Args: Encodable {
        let candidates: [Candidate]
    }

    /// Counts overlapping cleanup candidates once (a cache root already includes anything
    /// nested below it). The accounting runs in the Rust engine (`space.rs`).
    nonisolated static func uniqueBytes(candidates: [(url: URL, size: Int64)]) -> Int64 {
        let args = Args(candidates: candidates.map { Candidate(path: $0.url.path, size: $0.size) })
        return (try? SpruceEngine.call("space.unique_bytes", args)) ?? 0
    }
}
