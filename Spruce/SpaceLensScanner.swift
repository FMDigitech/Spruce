import Foundation

/// Parallel home-folder sizing runs in the Rust engine (`SpruceCore/src/scan.rs`).
enum SpaceLensScanner {
    nonisolated private struct EntryDTO: Decodable, Sendable {
        let path: String
        let name: String
        let size: Int64
        let isDir: Bool
    }

    nonisolated private struct ResultDTO: Decodable, Sendable {
        let homeEntries: [EntryDTO]
        let volumeTotalSize: Int64
        let volumeFreeSize: Int64
    }

    static func scan() async -> SpaceLensResult {
        guard let dto: ResultDTO = try? await SpruceEngine.run("space_lens.scan") else {
            return SpaceLensResult(homeEntries: [], volumeTotalSize: 0, volumeFreeSize: 0)
        }
        return SpaceLensResult(homeEntries: dto.homeEntries.map(entry), volumeTotalSize: dto.volumeTotalSize, volumeFreeSize: dto.volumeFreeSize)
    }

    /// One level below `url`, sized in the Rust engine. `nil` means the load failed or was cancelled.
    static func children(of url: URL) async -> [SpaceLensEntry]? {
        guard let dtos: [EntryDTO] = try? await SpruceEngine.run("space_lens.children", SpruceEngine.PathArg(path: url.path)) else {
            return nil
        }
        return dtos.map(entry)
    }

    nonisolated private static func entry(_ dto: EntryDTO) -> SpaceLensEntry {
        SpaceLensEntry(url: URL(fileURLWithPath: dto.path), name: dto.name, size: dto.size, isDirectory: dto.isDir)
    }
}
