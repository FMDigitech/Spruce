import Foundation

struct PrivilegedMoveRequestItem: Codable, Sendable {
    let originalPath: String
    let size: Int64
}

struct PrivilegedMoveRequest: Codable, Sendable {
    let items: [PrivilegedMoveRequestItem]
}

struct PrivilegedMoveResultItem: Codable, Sendable {
    let originalPath: String
    let stagedPath: String
    let size: Int64
}

struct PrivilegedMoveResponse: Codable, Sendable {
    let moved: [PrivilegedMoveResultItem]
    let skipped: [String]
}

struct PrivilegedRestoreRequestItem: Codable, Sendable {
    let originalPath: String
    let stagedPath: String
}

struct PrivilegedRestoreRequest: Codable, Sendable {
    let items: [PrivilegedRestoreRequestItem]
}

struct PrivilegedRestoreResponse: Codable, Sendable {
    let failedOriginalPaths: [String]
}

struct PrivilegedDeleteRequest: Codable, Sendable {
    let stagedPaths: [String]
}

struct PrivilegedDeleteResponse: Codable, Sendable {
    let failedStagedPaths: [String]
}

/// Fixed maintenance operations exposed by the helper. This intentionally carries no path,
/// executable, or arguments from the client, keeping the root surface closed to arbitrary
/// command execution.
enum PrivilegedMaintenanceAction: String, Codable, Sendable {
    case rebuildSpotlight
    case flushDNSCache
    case thinLocalSnapshots
}

struct PrivilegedMaintenanceRequest: Codable, Sendable {
    let action: PrivilegedMaintenanceAction
}

struct PrivilegedMaintenanceResponse: Codable, Sendable {
    let succeeded: Bool
    let errorMessage: String?
}
