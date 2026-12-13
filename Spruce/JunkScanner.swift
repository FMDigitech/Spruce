import Foundation

/// Scanning runs in the Rust engine (`SpruceCore/src/junk.rs`).
enum JunkScanner {
    nonisolated private struct Args: Encodable, Sendable {
        let deepScan: Bool
        let developer: Bool
        let orphans: Bool
        let storage: Bool
    }

    nonisolated private struct ItemDTO: Decodable, Sendable {
        let path: String
        let category: String
        let size: Int64
        let reason: String
        let isProtected: Bool
        let isSelected: Bool
    }

    nonisolated private struct ResultDTO: Decodable, Sendable {
        let items: [ItemDTO]
        let trashSize: Int64
    }

    static func scan(deepScan: Bool, developer: Bool = true, orphans: Bool = true, storage: Bool = true) async -> JunkScanResult {
        let args = Args(deepScan: deepScan, developer: developer, orphans: orphans, storage: storage)
        guard let dto: ResultDTO = try? await SpruceEngine.run("junk.scan", args) else {
            return JunkScanResult(items: [], trashSize: 0)
        }
        let items = dto.items.map { item in
            JunkItem(
                url: URL(fileURLWithPath: item.path),
                category: JunkCategory(rawValue: item.category) ?? .appCaches,
                size: item.size,
                reason: item.reason,
                isProtected: item.isProtected,
                isSelected: item.isSelected
            )
        }
        return JunkScanResult(items: items, trashSize: dto.trashSize)
    }
}
