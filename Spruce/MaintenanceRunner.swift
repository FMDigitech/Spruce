import Foundation

enum MaintenanceAction: String, CaseIterable, Identifiable, Sendable {
    case rebuildSpotlight = "Rebuild Spotlight Index"
    case flushDNSCache = "Flush DNS Cache"
    case thinSnapshots = "Delete Local Snapshots"
    case restartFinder = "Restart Finder"
    case restartDock = "Restart Dock"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .rebuildSpotlight: "magnifyingglass"
        case .flushDNSCache: "network"
        case .thinSnapshots: "clock.arrow.2.circlepath"
        case .restartFinder: "finder"
        case .restartDock: "dock.rectangle"
        }
    }

    var explanation: String {
        switch self {
        case .rebuildSpotlight: "Re-indexes the startup volume so search results are fresh."
        case .flushDNSCache: "Clears cached DNS lookups. Useful after network or VPN changes."
        case .thinSnapshots: "Deletes Time Machine's local snapshots from this Mac's disk. Your backup disk is untouched; macOS recreates snapshots as it needs them."
        case .restartFinder: "Relaunches Finder if it's acting up. Windows will reopen automatically."
        case .restartDock: "Relaunches the Dock if it's frozen or misbehaving."
        }
    }

    var privilegedAction: PrivilegedMaintenanceAction? {
        switch self {
        case .rebuildSpotlight: .rebuildSpotlight
        case .flushDNSCache: .flushDNSCache
        case .thinSnapshots: .thinLocalSnapshots
        case .restartFinder, .restartDock: nil
        }
    }
}

enum MaintenanceOutcome: Sendable {
    case success
    case failure(String)
}

enum MaintenanceRunner {
    nonisolated private struct Args: Encodable, Sendable {
        let action: String
    }

    nonisolated private struct OutcomeDTO: Decodable, Sendable {
        let ok: Bool
        let error: String?
    }

    /// User-session actions run in the Rust engine (`SpruceCore/src/maintenance.rs`);
    /// root-only ones go through the privileged helper instead.
    static func run(_ action: MaintenanceAction) async -> MaintenanceOutcome {
        let key: String
        switch action {
        case .rebuildSpotlight, .flushDNSCache, .thinSnapshots:
            return .failure("This action requires the privileged helper.")
        case .restartFinder: key = "restart_finder"
        case .restartDock: key = "restart_dock"
        }
        guard let dto: OutcomeDTO = try? await SpruceEngine.run("maintenance.run", Args(action: key)) else {
            return .failure("The Spruce engine is unavailable.")
        }
        return dto.ok ? .success : .failure(dto.error ?? "The action failed.")
    }
}
