import AppKit
import Foundation

// Everything that touches the filesystem or runs a process lives in the Rust engine
// (SpruceCore). The types below keep the API the UI was written against, but each call is a
// thin request to `SpruceEngine`; no scanning logic remains in Swift.

enum CatalogError: LocalizedError {
    case notAnApplication
    case unavailableApplication

    var errorDescription: String? {
        switch self {
        case .notAnApplication: "Choose a valid macOS application bundle."
        case .unavailableApplication: "This application is no longer available."
        }
    }
}

/// Wire form of `ApplicationItem` (`SpruceCore/src/catalog.rs`).
nonisolated private struct ApplicationDTO: Codable, Sendable {
    let path: String
    let name: String
    let version: String
    let bundleIdentifier: String
    let developer: String
    let size: Int64
    let lastUsed: Double?
    let isSystemApplication: Bool
    let teamIdentifier: String?
    let appGroupIdentifiers: [String]
    let hasReceipt: Bool

    init(_ app: ApplicationItem) {
        path = app.url.path
        name = app.name
        version = app.version
        bundleIdentifier = app.bundleIdentifier
        developer = app.developer
        size = app.size
        lastUsed = app.lastUsed?.timeIntervalSince1970
        isSystemApplication = app.isSystemApplication
        teamIdentifier = app.teamIdentifier
        appGroupIdentifiers = app.appGroupIdentifiers.sorted()
        hasReceipt = app.hasReceipt
    }

    var item: ApplicationItem {
        ApplicationItem(
            url: URL(fileURLWithPath: path, isDirectory: true),
            name: name,
            version: version,
            bundleIdentifier: bundleIdentifier,
            developer: developer,
            size: size,
            lastUsed: lastUsed.map { Date(timeIntervalSince1970: $0) },
            isSystemApplication: isSystemApplication,
            teamIdentifier: teamIdentifier,
            appGroupIdentifiers: Set(appGroupIdentifiers),
            hasReceipt: hasReceipt
        )
    }
}

enum ApplicationCatalog {
    static func loadApplications() async -> [ApplicationItem] {
        let found: [ApplicationDTO] = (try? await SpruceEngine.run("catalog.load_applications")) ?? []
        return found.map(\.item)
    }

    /// Reading signatures and sizing an application bundle can take seconds.
    nonisolated static func readApplication(at url: URL) async -> ApplicationItem? {
        let dto: ApplicationDTO? = try? await SpruceEngine.run("catalog.make_application", SpruceEngine.PathArg(path: url.path))
        return dto?.item
    }

    nonisolated static func makeApplication(at url: URL) -> ApplicationItem? {
        let dto: ApplicationDTO? = try? SpruceEngine.call("catalog.make_application", SpruceEngine.PathArg(path: url.path))
        return dto?.item
    }
}

enum LeftoverAnalyzer {
    nonisolated private struct AnalyzeArgs: Encodable, Sendable {
        let application: ApplicationDTO
        let deepScan: Bool
        let otherApplicationNames: [String]
        let applicationAlreadyTrashed: Bool
    }

    nonisolated private struct FileDTO: Decodable, Sendable {
        let path: String
        let category: String
        let size: Int64
        let confidence: String
        let score: Int
        let reason: String
        let isProtected: Bool
        let isSelected: Bool
    }

    nonisolated private struct AnalysisDTO: Decodable, Sendable {
        let files: [FileDTO]
        let inaccessibleLocations: [String]
    }

    static func analyze(
        _ application: ApplicationItem,
        deepScan: Bool,
        otherApplicationNames: [String] = [],
        applicationAlreadyTrashed: Bool = false
    ) async -> AnalysisResult {
        let args = AnalyzeArgs(
            application: ApplicationDTO(application),
            deepScan: deepScan,
            otherApplicationNames: otherApplicationNames,
            applicationAlreadyTrashed: applicationAlreadyTrashed
        )
        let dto: AnalysisDTO? = try? await SpruceEngine.run("leftovers.analyze", args)
        let files = (dto?.files ?? []).map { file in
            RelatedFile(
                url: URL(fileURLWithPath: file.path),
                category: FileCategory(rawValue: file.category) ?? .filesToReview,
                size: file.size,
                confidence: ConfidenceLevel(rawValue: file.confidence) ?? .low,
                score: file.score,
                reason: file.reason,
                isProtected: file.isProtected,
                isSelected: file.isSelected
            )
        }
        return AnalysisResult(application: application, files: files, inaccessibleLocations: dto?.inaccessibleLocations ?? [])
    }

    /// Name-similarity ladder (§8.4); the rules themselves live in `leftovers.rs`.
    nonisolated static func matchScore(
        filename: String,
        normalizedFile: String,
        bundleID: String,
        normalizedName: String,
        normalizedExecutable: String,
        developerName: String
    ) -> (score: Int, reason: String) {
        struct Args: Encodable {
            let filename: String
            let normalizedFile: String
            let bundleId: String
            let normalizedName: String
            let normalizedExecutable: String
            let developerName: String
        }
        struct Reply: Decodable {
            let score: Int
            let reason: String
        }
        let reply: Reply? = try? SpruceEngine.call("leftovers.match_score", Args(
            filename: filename,
            normalizedFile: normalizedFile,
            bundleId: bundleID,
            normalizedName: normalizedName,
            normalizedExecutable: normalizedExecutable,
            developerName: developerName
        ))
        return (reply?.score ?? 0, reply?.reason ?? "No reliable match.")
    }

    /// Allocated size of a file or whole tree, hidden files and bundles included.
    nonisolated static func recursiveSize(of url: URL) -> Int64 {
        (try? SpruceEngine.call("fs.recursive_size", SpruceEngine.PathArg(path: url.path))) ?? 0
    }
}

enum RemovalService {
    struct MoveResult: Sendable {
        let moved: [RemovalRecordItem]
        let skipped: [String]
    }

    nonisolated private struct TrashItemArg: Encodable, Sendable {
        let path: String
        let size: Int64?
    }

    nonisolated private struct MoveArgs: Encodable, Sendable {
        let items: [TrashItemArg]
        let trashDir: String?
    }

    nonisolated private struct MovedDTO: Decodable, Sendable {
        let originalPath: String
        let trashPath: String
        let size: Int64
    }

    nonisolated private struct MoveDTO: Decodable, Sendable {
        let moved: [MovedDTO]
        let skipped: [String]
    }

    private static func move(_ items: [TrashItemArg], trashDirectory: URL?) async -> MoveResult {
        let args = MoveArgs(items: items, trashDir: trashDirectory?.path)
        guard let dto: MoveDTO = try? await SpruceEngine.run("removal.move_to_trash", args) else {
            return MoveResult(moved: [], skipped: items.map(\.path))
        }
        return MoveResult(
            moved: dto.moved.map { .init(originalPath: $0.originalPath, trashPath: $0.trashPath, size: $0.size) },
            skipped: dto.skipped
        )
    }

    static func moveToTrash(_ files: [RelatedFile], trashDirectory: URL? = nil) async -> MoveResult {
        let selected = files.filter { $0.isSelected && !$0.isProtected }
        return await move(selected.map { TrashItemArg(path: $0.url.path, size: $0.size) }, trashDirectory: trashDirectory)
    }

    /// Plain-URL variant for callers whose selectable item type isn't `RelatedFile` (junk
    /// cleaner, duplicates, privacy). Callers have already filtered to selected URLs.
    static func moveToTrash(urls: [URL], trashDirectory: URL? = nil) async -> MoveResult {
        await move(urls.map { TrashItemArg(path: $0.path, size: nil) }, trashDirectory: trashDirectory)
    }

    /// Permanently empties `~/.Trash`. There is no recovery step afterwards — the caller has
    /// already confirmed this with the user.
    static func emptyTrash(trashDirectory: URL? = nil) async -> Bool {
        nonisolated struct Args: Encodable, Sendable { let trashDir: String? }
        return (try? await SpruceEngine.run("removal.empty_trash", Args(trashDir: trashDirectory?.path))) ?? false
    }

    /// One duplicate set as decided in the UI: copies to keep, copies to move to the Trash.
    struct DuplicateSet: Sendable {
        let keep: [URL]
        let remove: [URL]
    }

    struct DuplicateMoveResult: Sendable {
        let moved: [RemovalRecordItem]
        let skipped: [String]
        /// Sets the engine left alone because no kept copy was left on disk.
        let protectedSets: Int
    }

    nonisolated private struct DuplicateSetArg: Encodable, Sendable {
        let keep: [String]
        let remove: [String]
    }

    nonisolated private struct DuplicateRemoveArgs: Encodable, Sendable {
        let groups: [DuplicateSetArg]
        let trashDir: String?
    }

    nonisolated private struct DuplicateRemoveDTO: Decodable, Sendable {
        let moved: [MovedDTO]
        let skipped: [String]
        let protectedGroups: Int
    }

    /// Moves the unwanted copies of each set, and only of sets where the engine confirms a kept
    /// copy still exists on disk. The engine is the final guard for "never remove the last copy".
    static func removeDuplicates(_ sets: [DuplicateSet], trashDirectory: URL? = nil) async -> DuplicateMoveResult {
        let args = DuplicateRemoveArgs(
            groups: sets.map { DuplicateSetArg(keep: $0.keep.map(\.path), remove: $0.remove.map(\.path)) },
            trashDir: trashDirectory?.path
        )
        guard let dto: DuplicateRemoveDTO = try? await SpruceEngine.run("duplicates.remove", args) else {
            return DuplicateMoveResult(moved: [], skipped: sets.flatMap { $0.remove.map(\.path) }, protectedSets: 0)
        }
        return DuplicateMoveResult(
            moved: dto.moved.map { .init(originalPath: $0.originalPath, trashPath: $0.trashPath, size: $0.size) },
            skipped: dto.skipped,
            protectedSets: dto.protectedGroups
        )
    }

    static func deletePermanently(_ record: UninstallRecord) async -> [String] {
        nonisolated struct Args: Encodable, Sendable { let trashPaths: [String] }
        let paths = record.items.map(\.trashPath)
        return (try? await SpruceEngine.run("removal.delete_permanently", Args(trashPaths: paths))) ?? paths
    }

    static func restore(_ record: UninstallRecord) async -> [String] {
        nonisolated struct Item: Encodable, Sendable {
            let originalPath: String
            let trashPath: String
        }
        nonisolated struct Args: Encodable, Sendable { let items: [Item] }
        let items = record.items.map { Item(originalPath: $0.originalPath, trashPath: $0.trashPath) }
        return (try? await SpruceEngine.run("removal.restore", Args(items: items))) ?? record.items.map(\.originalPath)
    }
}

/// The "don't suggest again" list. It lives in the engine (so scheduled scans and the CLI obey it
/// too); this is only the typed door to it.
enum ExclusionService {
    static func list() async -> [String] {
        (try? await SpruceEngine.run("exclusions.list")) ?? []
    }

    /// Returns the updated list, or nil when the engine refused the path.
    static func add(_ path: String) async -> [String]? {
        try? await SpruceEngine.run("exclusions.add", SpruceEngine.PathArg(path: path))
    }

    static func remove(_ path: String) async -> [String]? {
        try? await SpruceEngine.run("exclusions.remove", SpruceEngine.PathArg(path: path))
    }

    /// Mirrors the engine's rule (case-insensitive, the entry and everything under it) so the
    /// UI can drop what was just excluded without waiting for a rescan.
    nonisolated static func covers(_ excluded: [String], path: String) -> Bool {
        let candidate = path.lowercased()
        return excluded.contains { entry in
            var key = entry.lowercased()
            while key.hasSuffix("/") { key.removeLast() }
            return candidate == key || candidate.hasPrefix(key + "/")
        }
    }
}

// History is app state rather than engine work: it is the Codable UI model written as-is.
enum HistoryPersistence {
    /// How many removals are remembered. Older ones stay in the Trash but can no longer be
    /// restored from Spruce.
    static let limit = 30

    private static var defaultHistoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appending(path: "Spruce", directoryHint: .isDirectory)
            .appending(path: "history.json")
    }

    static func load(from url: URL? = nil) -> [UninstallRecord] {
        #if DEBUG
        if url == nil, DemoData.isEnabled { return DemoHistory.records }
        #endif
        let url = url ?? defaultHistoryURL
        guard let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder().decode([UninstallRecord].self, from: data) else { return [] }
        return records
    }

    static func save(_ records: [UninstallRecord], to url: URL? = nil) {
        #if DEBUG
        if url == nil, DemoData.isEnabled { return }
        #endif
        let url = url ?? defaultHistoryURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Array(records.prefix(limit)))
            try data.write(to: url, options: .atomic)
        } catch {
            // History is a recovery convenience; uninstalling remains usable if persistence fails.
        }
    }
}

enum HomebrewCatalog {
    nonisolated private struct PackageDTO: Decodable, Sendable {
        let id: String
        let name: String
        let kind: String
        let version: String
        let installedOnRequest: Bool
        let path: String
        let size: Int64

        var package: HomebrewPackage {
            HomebrewPackage(
                id: id,
                name: name,
                kind: kind == "cask" ? .cask : .formula,
                version: version,
                installedOnRequest: installedOnRequest,
                path: URL(fileURLWithPath: path, isDirectory: true),
                size: size
            )
        }
    }

    nonisolated private struct BrewArgs: Encodable, Sendable {
        let brewPath: String?
    }

    /// GUI apps don't inherit the shell `PATH`, so `brew` is located by absolute path.
    nonisolated static func locateBrewExecutable() -> URL? {
        let path: String? = try? SpruceEngine.call("homebrew.locate")
        return path.map { URL(fileURLWithPath: $0) }
    }

    static func loadPackages(brewExecutable: URL? = nil) async -> [HomebrewPackage] {
        let dtos: [PackageDTO] = (try? await SpruceEngine.run("homebrew.load_packages", BrewArgs(brewPath: brewExecutable?.path))) ?? []
        return dtos.map(\.package)
    }

    /// Exposed so tests can feed a fixture without shelling out to a real `brew`.
    nonisolated static func parse(_ data: Data, brewExecutable: URL) -> [HomebrewPackage] {
        struct Args: Encodable {
            let json: String
            let brewPath: String
        }
        let dtos: [PackageDTO] = (try? SpruceEngine.call(
            "homebrew.parse",
            Args(json: String(decoding: data, as: UTF8.self), brewPath: brewExecutable.path)
        )) ?? []
        return dtos.map(\.package)
    }
}

enum HomebrewService {
    static func uninstall(_ package: HomebrewPackage, zap: Bool, brewExecutable: URL? = nil) async -> Bool {
        nonisolated struct Args: Encodable, Sendable {
            let kind: String
            let name: String
            let zap: Bool
            let brewPath: String?
        }
        let args = Args(kind: package.kind.rawValue, name: package.name, zap: zap, brewPath: brewExecutable?.path)
        return (try? await SpruceEngine.run("homebrew.uninstall", args)) ?? false
    }
}
