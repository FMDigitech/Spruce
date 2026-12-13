import Foundation

struct SpaceLensEntry: Identifiable, Sendable {
    let id: UUID
    let url: URL
    let name: String
    let size: Int64
    let isDirectory: Bool

    nonisolated init(id: UUID = UUID(), url: URL, name: String, size: Int64, isDirectory: Bool = false) {
        self.id = id
        self.url = url
        self.name = name
        self.size = size
        self.isDirectory = isDirectory
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

struct SpaceLensResult: Sendable {
    var homeEntries: [SpaceLensEntry]
    var volumeTotalSize: Int64
    var volumeFreeSize: Int64

    var volumeUsedSize: Int64 { max(0, volumeTotalSize - volumeFreeSize) }
    var homeTotalSize: Int64 { homeEntries.reduce(0) { $0 + $1.size } }

    var formattedVolumeTotalSize: String { ByteCountFormatter.string(fromByteCount: volumeTotalSize, countStyle: .file) }
    var formattedVolumeFreeSize: String { ByteCountFormatter.string(fromByteCount: volumeFreeSize, countStyle: .file) }
    var formattedVolumeUsedSize: String { ByteCountFormatter.string(fromByteCount: volumeUsedSize, countStyle: .file) }
}

/// One folder the user has drilled into, with its children loaded on demand and kept so that
/// going back up is instant.
struct SpaceLensLevel: Identifiable, Sendable {
    let folder: SpaceLensEntry
    var children: [SpaceLensEntry]
    var isLoading: Bool

    var id: UUID { folder.id }
    var totalSize: Int64 { children.reduce(0) { $0 + $1.size } }
}
