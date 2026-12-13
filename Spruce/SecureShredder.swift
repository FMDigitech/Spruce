import Foundation

struct ShredItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let url: URL
    let size: Int64

    nonisolated init(id: UUID = UUID(), url: URL, size: Int64) {
        self.id = id
        self.url = url
        self.size = size
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

/// Overwrite-and-delete runs in the Rust engine (`SpruceCore/src/shredder.rs`). Scoped to
/// ordinary user-writable regular files: symlinks (leaf or ancestor), directories and
/// anything under a protected root are refused rather than extending the privileged helper.
enum SecureShredder {
    nonisolated private struct Args: Encodable, Sendable {
        let paths: [String]
        let passes: Int
    }

    nonisolated private struct ResultDTO: Decodable, Sendable {
        let succeeded: [String]
        let failed: [String]
    }

    static func shred(_ urls: [URL], passes: Int) async -> (succeeded: [URL], failed: [URL]) {
        let args = Args(paths: urls.map(\.path), passes: max(1, passes))
        guard let dto: ResultDTO = try? await SpruceEngine.run("shredder.shred", args) else {
            return ([], urls)
        }
        let succeeded = Set(dto.succeeded)
        return (urls.filter { succeeded.contains($0.path) }, urls.filter { !succeeded.contains($0.path) })
    }

    nonisolated static func isSafeCandidate(_ url: URL) -> Bool {
        (try? SpruceEngine.call("shredder.is_safe_candidate", SpruceEngine.PathArg(path: url.path))) ?? false
    }
}
