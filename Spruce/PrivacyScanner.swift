import Foundation

/// Browser cache discovery runs in the Rust engine (`SpruceCore/src/privacy.rs`). Scoped to
/// cache folders only: browsers rebuild them, whereas cookies and history are live databases.
enum PrivacyScanner {
    nonisolated private struct ItemDTO: Decodable, Sendable {
        let browserName: String
        let path: String
        let size: Int64
        let isSelected: Bool
    }

    static func scan() async -> [BrowserDataItem] {
        let items: [ItemDTO] = (try? await SpruceEngine.run("privacy.scan")) ?? []
        return items.map {
            BrowserDataItem(browserName: $0.browserName, url: URL(fileURLWithPath: $0.path, isDirectory: true), size: $0.size, isSelected: $0.isSelected)
        }
    }
}
