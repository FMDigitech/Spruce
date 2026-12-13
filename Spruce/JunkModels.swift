import Foundation

enum JunkCategory: String, CaseIterable, Identifiable, Sendable {
    case appCaches = "App Caches"
    case logs = "Logs"
    case systemCaches = "System Caches"
    case brokenLoginItems = "Broken Login Items"
    case oldInstallers = "Old Installers"
    case developerCaches = "Developer Caches"
    case projectArtifacts = "Project Artifacts"
    case orphanedLeftovers = "Orphaned Leftovers"
    case mailDownloads = "Mail Downloads"
    case iosBackups = "iOS Backups"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .appCaches: "archivebox"
        case .logs: "doc.text"
        case .systemCaches: "internaldrive"
        case .brokenLoginItems: "exclamationmark.triangle"
        case .oldInstallers: "shippingbox"
        case .developerCaches: "hammer"
        case .projectArtifacts: "folder.badge.gearshape"
        case .orphanedLeftovers: "questionmark.folder"
        case .mailDownloads: "envelope"
        case .iosBackups: "iphone"
        }
    }

    var explanation: String {
        switch self {
        case .appCaches: "Temporary data apps can recreate automatically."
        case .logs: "Diagnostic files that are safe to remove."
        case .systemCaches: "System-wide cache files (requires the privileged helper)."
        case .brokenLoginItems: "Login items pointing at programs that no longer exist."
        case .oldInstallers: "Disk images and installer packages older than 30 days in Downloads."
        case .developerCaches: "Xcode build data and package-manager caches. Each tool recreates what it needs."
        case .projectArtifacts: "node_modules, build folders and virtual environments inside your projects. Recently used ones are left unchecked."
        case .orphanedLeftovers: "Data left by apps that are no longer installed. Review before removing."
        case .mailDownloads: "Copies of attachments Mail saved when you opened them."
        case .iosBackups: "iPhone and iPad backups. Never selected automatically."
        }
    }
}

struct JunkItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let url: URL
    let category: JunkCategory
    let size: Int64
    let reason: String
    let isProtected: Bool
    var isSelected: Bool

    nonisolated init(
        id: UUID = UUID(),
        url: URL,
        category: JunkCategory,
        size: Int64,
        reason: String,
        isProtected: Bool = false,
        isSelected: Bool
    ) {
        self.id = id
        self.url = url
        self.category = category
        self.size = size
        self.reason = reason
        self.isProtected = isProtected
        self.isSelected = isSelected
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    /// Row title. A bare "node_modules", "cache" or "uv" says nothing, so project artifacts and
    /// developer caches lead with their parent folder ("admin › node_modules", "registry › cache").
    var displayName: String {
        switch category {
        case .projectArtifacts, .developerCaches:
            "\(url.deletingLastPathComponent().lastPathComponent) › \(url.lastPathComponent)"
        default:
            url.lastPathComponent
        }
    }
}

struct JunkScanResult: Sendable {
    var items: [JunkItem]
    /// Total size of everything already in `~/.Trash` — shown/emptied separately from the
    /// selectable `items` list above since emptying Trash is a permanent delete, not a Trash
    /// move, and needs its own confirmation rather than folding into "move selected to Trash".
    var trashSize: Int64

    var selectedItems: [JunkItem] { items.filter(\.isSelected) }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var totalFoundSize: Int64 { items.reduce(0) { $0 + $1.size } }

    var formattedTrashSize: String {
        ByteCountFormatter.string(fromByteCount: trashSize, countStyle: .file)
    }

    var formattedTotalFoundSize: String {
        ByteCountFormatter.string(fromByteCount: totalFoundSize, countStyle: .file)
    }
}
