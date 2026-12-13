import Foundation

struct BrowserDataItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let browserName: String
    let url: URL
    let size: Int64
    var isSelected: Bool

    nonisolated init(id: UUID = UUID(), browserName: String, url: URL, size: Int64, isSelected: Bool) {
        self.id = id
        self.browserName = browserName
        self.url = url
        self.size = size
        self.isSelected = isSelected
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}
