import Foundation

struct LoginItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let url: URL
    let label: String
    let programPath: String?
    /// True for `/Library/LaunchAgents` and `/Library/LaunchDaemons` — system-scope items only
    /// the privileged helper can remove, exactly like a protected `RelatedFile`/`JunkItem`.
    let isSystemScope: Bool
    let size: Int64
    var isSelected: Bool
    var isApproved: Bool

    nonisolated init(
        id: UUID = UUID(),
        url: URL,
        label: String,
        programPath: String?,
        isSystemScope: Bool,
        size: Int64,
        isSelected: Bool,
        isApproved: Bool = false
    ) {
        self.id = id
        self.url = url
        self.label = label
        self.programPath = programPath
        self.isSystemScope = isSystemScope
        self.size = size
        self.isSelected = isSelected
        self.isApproved = isApproved
    }

    /// A stable fingerprint for the user's approval. Including the launch-agent path, label,
    /// and target program means a changed entry must be reviewed again.
    var approvalKey: String {
        [
            url.standardizedFileURL.path(percentEncoded: false),
            label,
            programPath ?? ""
        ].joined(separator: "\u{1F}")
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var programURL: URL? {
        guard let programPath, !programPath.isEmpty else { return nil }
        return URL(fileURLWithPath: programPath)
    }

    /// Most launch entries point to an executable nested inside an application bundle.
    /// Walking up to that bundle gives the UI a recognizable app name and native icon.
    var applicationURL: URL? {
        guard var candidate = programURL else { return nil }

        while candidate.path != "/" {
            if candidate.pathExtension.lowercased() == "app" {
                return candidate
            }
            candidate.deleteLastPathComponent()
        }

        return nil
    }

    var displayName: String {
        if let applicationURL {
            return applicationURL.deletingPathExtension().lastPathComponent
        }

        if let programURL {
            let executableName = programURL.deletingPathExtension().lastPathComponent
            if !executableName.isEmpty {
                return executableName
            }
        }

        return label
    }

    var displayPath: String {
        let path = (applicationURL ?? programURL ?? url).path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

enum LoginItemApprovalPersistence {
    nonisolated static let defaultsKey = "approvedStartupItemKeys"

    nonisolated static func load(from defaults: UserDefaults) -> Set<String> {
        Set(defaults.stringArray(forKey: defaultsKey) ?? [])
    }

    nonisolated static func save(_ keys: Set<String>, to defaults: UserDefaults) {
        defaults.set(keys.sorted(), forKey: defaultsKey)
    }
}
