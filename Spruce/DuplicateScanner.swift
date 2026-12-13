import Foundation

/// Duplicate detection runs in the Rust engine (`SpruceCore/src/dupes.rs`): group by size,
/// then by a hash of the first 16 KiB, then by a full BLAKE3 hash. Memory stays flat no
/// matter how many files are scanned; the engine returns at most the 5,000 largest groups.
enum DuplicateScanner {
    nonisolated private struct FileDTO: Decodable, Sendable {
        let path: String
        let size: Int64
        let mtime: Double
    }

    nonisolated private struct GroupDTO: Decodable, Sendable {
        let files: [FileDTO]
    }

    nonisolated private struct ResultDTO: Decodable, Sendable {
        let groups: [GroupDTO]
    }

    nonisolated private struct Args: Encodable, Sendable {
        let roots: [String]?
    }

    /// Scans Downloads, Documents, Desktop and Pictures by default; pass `folders` to scan
    /// something else (used by tests).
    static func scan(folders: [URL]? = nil) async -> [DuplicateGroup] {
        let args = Args(roots: folders?.map(\.path))
        guard let dto: ResultDTO = try? await SpruceEngine.run("duplicates.scan", args) else { return [] }
        return dto.groups.map { group in
            // Files arrive oldest first: keep that copy as "the original" (unselected) and
            // default every newer duplicate to selected for removal.
            let files = group.files.enumerated().map { index, file in
                DuplicateFile(
                    url: URL(fileURLWithPath: file.path),
                    size: file.size,
                    modificationDate: Date(timeIntervalSince1970: file.mtime),
                    isSelected: index > 0
                )
            }
            return DuplicateGroup(files: files)
        }
    }
}
