import Foundation

struct DuplicateFile: Identifiable, Hashable, Sendable {
    let id: UUID
    let url: URL
    let size: Int64
    let modificationDate: Date?
    var isSelected: Bool

    nonisolated init(id: UUID = UUID(), url: URL, size: Int64, modificationDate: Date?, isSelected: Bool) {
        self.id = id
        self.url = url
        self.size = size
        self.modificationDate = modificationDate
        self.isSelected = isSelected
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

struct DuplicateGroup: Identifiable, Sendable {
    let id: UUID
    var files: [DuplicateFile]

    nonisolated init(id: UUID = UUID(), files: [DuplicateFile]) {
        self.id = id
        self.files = files
    }

    nonisolated var unitSize: Int64 { files.first?.size ?? 0 }
    nonisolated var selectedCount: Int { files.lazy.filter(\.isSelected).count }
    nonisolated var reclaimableSize: Int64 { unitSize * Int64(selectedCount) }

    var formattedUnitSize: String {
        ByteCountFormatter.string(fromByteCount: unitSize, countStyle: .file)
    }

    var formattedReclaimableSize: String {
        ByteCountFormatter.string(fromByteCount: reclaimableSize, countStyle: .file)
    }
}
