import Foundation

struct ApplicationItem: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let version: String
    let bundleIdentifier: String
    let developer: String
    let size: Int64
    let lastUsed: Date?
    let isSystemApplication: Bool
    /// Apple Developer Team Identifier read from the bundle's code signature, when present.
    let teamIdentifier: String?
    /// App Group entitlement identifiers declared by the bundle, when present.
    let appGroupIdentifiers: Set<String>
    /// Whether an installer-package receipt exists for this app's bundle identifier.
    let hasReceipt: Bool

    var id: URL { url }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

enum FileCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case application = "Application"
    case appData = "App data"
    case preferences = "Preferences"
    case caches = "Caches"
    case logs = "Logs"
    case savedState = "Saved state"
    case backgroundItems = "Background items"
    case filesToReview = "Files to review"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .application: "app.dashed"
        case .appData: "folder"
        case .preferences: "slider.horizontal.3"
        case .caches: "archivebox"
        case .logs: "doc.text"
        case .savedState: "clock.arrow.circlepath"
        case .backgroundItems: "gearshape.2"
        case .filesToReview: "eye"
        }
    }

    var explanation: String {
        switch self {
        case .application: "The application itself"
        case .appData: "Documents and support data created by the app"
        case .preferences: "Settings and configuration files"
        case .caches: "Temporary data the app can recreate"
        case .logs: "Diagnostic files created by the app"
        case .savedState: "Windows and sessions saved by macOS"
        case .backgroundItems: "Items that may run when you sign in"
        case .filesToReview: "Possible matches that need your attention"
        }
    }
}

enum ConfidenceLevel: String, Codable, Sendable {
    case high
    case medium
    case low

    var label: String {
        switch self {
        case .high: "Safe to remove"
        case .medium: "Likely related"
        case .low: "Review first"
        }
    }

    var shortLabel: String {
        switch self {
        case .high: "Safe"
        case .medium: "Likely"
        case .low: "Review"
        }
    }
}

struct RelatedFile: Identifiable, Hashable, Sendable {
    let id: UUID
    let url: URL
    let category: FileCategory
    let size: Int64
    let confidence: ConfidenceLevel
    let score: Int
    let reason: String
    let isProtected: Bool
    var isSelected: Bool

    nonisolated init(
        id: UUID = UUID(),
        url: URL,
        category: FileCategory,
        size: Int64,
        confidence: ConfidenceLevel,
        score: Int,
        reason: String,
        isProtected: Bool = false,
        isSelected: Bool
    ) {
        self.id = id
        self.url = url
        self.category = category
        self.size = size
        self.confidence = confidence
        self.score = score
        self.reason = reason
        self.isProtected = isProtected
        self.isSelected = isSelected
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

struct AnalysisResult: Sendable {
    let application: ApplicationItem
    var files: [RelatedFile]
    let inaccessibleLocations: [String]

    var selectedFiles: [RelatedFile] {
        files.filter(\.isSelected)
    }

    var selectedSize: Int64 {
        selectedFiles.reduce(0) { $0 + $1.size }
    }
}

struct RemovalRecordItem: Codable, Hashable, Sendable {
    let originalPath: String
    let trashPath: String
    let size: Int64
    /// Whether this item was moved by the privileged helper into its staging area, rather
    /// than by the app into the user's Trash. Restore/delete must route it back through the
    /// helper accordingly.
    var isPrivileged: Bool = false

    nonisolated init(originalPath: String, trashPath: String, size: Int64, isPrivileged: Bool = false) {
        self.originalPath = originalPath
        self.trashPath = trashPath
        self.size = size
        self.isPrivileged = isPrivileged
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        originalPath = try container.decode(String.self, forKey: .originalPath)
        trashPath = try container.decode(String.self, forKey: .trashPath)
        size = try container.decode(Int64.self, forKey: .size)
        isPrivileged = try container.decodeIfPresent(Bool.self, forKey: .isPrivileged) ?? false
    }
}

/// What produced a history entry. An uninstall keeps the app's name as its title; a cleanup is
/// titled after the tool that ran it.
enum HistoryKind: String, Codable, Hashable, Sendable {
    case uninstall
    case junk
    case duplicates
    case privacy
    case loginItems

    var title: String {
        switch self {
        case .uninstall: "Uninstall"
        case .junk: "System Junk cleanup"
        case .duplicates: "Duplicate files cleanup"
        case .privacy: "Privacy cleanup"
        case .loginItems: "Startup items cleanup"
        }
    }

    var symbolName: String {
        switch self {
        case .uninstall: "app.badge.checkmark"
        case .junk: "sparkles"
        case .duplicates: "square.on.square"
        case .privacy: "hand.raised.fill"
        case .loginItems: "power"
        }
    }
}

/// One recorded removal: an app uninstall or a cleanup. Everything it moved is still in the
/// Trash (or the helper's staging area) until the user empties it, which is what makes it
/// restorable. The type keeps its original name so history files written before cleanups were
/// recorded still decode; they read as uninstalls.
struct UninstallRecord: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// Display title: the app's name for an uninstall, the tool's name for a cleanup.
    let applicationName: String
    let bundleIdentifier: String
    let date: Date
    let items: [RemovalRecordItem]
    let skippedPaths: [String]
    let kind: HistoryKind

    nonisolated init(
        id: UUID,
        applicationName: String,
        bundleIdentifier: String,
        date: Date,
        items: [RemovalRecordItem],
        skippedPaths: [String],
        kind: HistoryKind = .uninstall
    ) {
        self.id = id
        self.applicationName = applicationName
        self.bundleIdentifier = bundleIdentifier
        self.date = date
        self.items = items
        self.skippedPaths = skippedPaths
        self.kind = kind
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        applicationName = try container.decode(String.self, forKey: .applicationName)
        bundleIdentifier = try container.decode(String.self, forKey: .bundleIdentifier)
        date = try container.decode(Date.self, forKey: .date)
        items = try container.decode([RemovalRecordItem].self, forKey: .items)
        skippedPaths = try container.decode([String].self, forKey: .skippedPaths)
        kind = try container.decodeIfPresent(HistoryKind.self, forKey: .kind) ?? .uninstall
    }

    /// A cleanup entry, titled after its tool.
    nonisolated static func cleanup(
        _ kind: HistoryKind,
        items: [RemovalRecordItem],
        skippedPaths: [String],
        date: Date = Date()
    ) -> UninstallRecord {
        UninstallRecord(
            id: UUID(),
            applicationName: kind.title,
            bundleIdentifier: "",
            date: date,
            items: items,
            skippedPaths: skippedPaths,
            kind: kind
        )
    }

    /// The same entry with a different set of items, used when only part of it could be restored.
    nonisolated func replacingItems(_ items: [RemovalRecordItem]) -> UninstallRecord {
        UninstallRecord(
            id: id,
            applicationName: applicationName,
            bundleIdentifier: bundleIdentifier,
            date: date,
            items: items,
            skippedPaths: skippedPaths,
            kind: kind
        )
    }

    var totalSize: Int64 {
        items.reduce(0) { $0 + $1.size }
    }
}

struct HomebrewPackage: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case formula
        case cask
    }

    let id: String
    let name: String
    let kind: Kind
    let version: String
    /// Whether this was explicitly installed by the user rather than pulled in as a
    /// dependency of another formula. Always true for casks, which have no dependency concept.
    let installedOnRequest: Bool
    let path: URL
    var size: Int64

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}
