import Foundation

/// Launch-agent and daemon discovery runs in the Rust engine (`SpruceCore/src/optimization.rs`).
enum OptimizationScanner {
    nonisolated private struct ItemDTO: Decodable, Sendable {
        let path: String
        let label: String
        let programPath: String?
        let isSystemScope: Bool
        let size: Int64
    }

    static func scanLoginItems() async -> [LoginItem] {
        let items: [ItemDTO] = (try? await SpruceEngine.run("optimization.scan_login_items")) ?? []
        return items.map {
            LoginItem(
                url: URL(fileURLWithPath: $0.path),
                label: $0.label,
                programPath: $0.programPath,
                isSystemScope: $0.isSystemScope,
                size: $0.size,
                isSelected: false
            )
        }
    }
}
