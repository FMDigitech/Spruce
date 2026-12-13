import Foundation
import Observation
import ServiceManagement

/// Installs/removes the privileged helper and talks to it over XPC. The helper is only
/// ever used for items the app itself cannot write to (§12) — everything else stays on the
/// unprivileged `RemovalService` path.
@MainActor
@Observable
final class PrivilegedHelperManager {
    enum Status: Equatable {
        case notInstalled
        case requiresApproval
        case installed
        case unavailable(String)
    }

    private(set) var status: Status = .notInstalled

    private let plistName = "fmdigitech.Spruce.Helper.plist"
    private var connection: NSXPCConnection?

    private var service: SMAppService { .daemon(plistName: plistName) }

    init() {
        refreshStatus()
    }

    var isInstalled: Bool { status == .installed }

    func refreshStatus() {
        switch service.status {
        case .notRegistered, .notFound: status = .notInstalled
        case .enabled: status = .installed
        case .requiresApproval: status = .requiresApproval
        @unknown default: status = .notInstalled
        }
    }

    func install() {
        do {
            try service.register()
            refreshStatus()
        } catch {
            status = .unavailable(error.localizedDescription)
        }
    }

    func uninstall() {
        do {
            try service.unregister()
            invalidateConnection()
            refreshStatus()
        } catch {
            status = .unavailable(error.localizedDescription)
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func moveToPrivilegedTrash(_ items: [PrivilegedMoveRequestItem]) async -> PrivilegedMoveResponse {
        guard !items.isEmpty else { return PrivilegedMoveResponse(moved: [], skipped: []) }
        guard let requestData = try? JSONEncoder().encode(PrivilegedMoveRequest(items: items)) else {
            return PrivilegedMoveResponse(moved: [], skipped: items.map(\.originalPath))
        }
        let fallback = PrivilegedMoveResponse(moved: [], skipped: items.map(\.originalPath))
        return await call(requestData: requestData, fallback: fallback) { proxy, data, reply in
            proxy.moveToPrivilegedTrash(requestData: data, reply: reply)
        }
    }

    func restore(_ items: [PrivilegedRestoreRequestItem]) async -> PrivilegedRestoreResponse {
        guard !items.isEmpty else { return PrivilegedRestoreResponse(failedOriginalPaths: []) }
        guard let requestData = try? JSONEncoder().encode(PrivilegedRestoreRequest(items: items)) else {
            return PrivilegedRestoreResponse(failedOriginalPaths: items.map(\.originalPath))
        }
        let fallback = PrivilegedRestoreResponse(failedOriginalPaths: items.map(\.originalPath))
        return await call(requestData: requestData, fallback: fallback) { proxy, data, reply in
            proxy.restore(requestData: data, reply: reply)
        }
    }

    func deletePermanently(_ stagedPaths: [String]) async -> PrivilegedDeleteResponse {
        guard !stagedPaths.isEmpty else { return PrivilegedDeleteResponse(failedStagedPaths: []) }
        guard let requestData = try? JSONEncoder().encode(PrivilegedDeleteRequest(stagedPaths: stagedPaths)) else {
            return PrivilegedDeleteResponse(failedStagedPaths: stagedPaths)
        }
        let fallback = PrivilegedDeleteResponse(failedStagedPaths: stagedPaths)
        return await call(requestData: requestData, fallback: fallback) { proxy, data, reply in
            proxy.deletePermanently(requestData: data, reply: reply)
        }
    }

    func runMaintenance(_ action: PrivilegedMaintenanceAction) async -> PrivilegedMaintenanceResponse {
        guard let requestData = try? JSONEncoder().encode(PrivilegedMaintenanceRequest(action: action)) else {
            return .init(succeeded: false, errorMessage: "The maintenance request could not be encoded.")
        }
        let fallback = PrivilegedMaintenanceResponse(
            succeeded: false,
            errorMessage: "The privileged helper did not respond."
        )
        return await call(requestData: requestData, fallback: fallback) { proxy, data, reply in
            proxy.runMaintenance(requestData: data, reply: reply)
        }
    }

    private func call<Response: Decodable>(
        requestData: Data,
        fallback: Response,
        retriesRemaining: Int = 1,
        invoke: @escaping (HelperXPCProtocol, Data, @escaping (Data) -> Void) -> Void
    ) async -> Response {
        await withCheckedContinuation { continuation in
            // The error handler and the reply closure can each fire from a different XPC
            // callback queue, and remoteObjectProxyWithErrorHandler isn't guaranteed to invoke
            // the handler asynchronously — so both this lock-guarded flag (to prevent resuming
            // the continuation twice) and hopping onto the actor before invalidating the
            // connection (so a retry never reuses an already-dead connection) are load-bearing.
            let resumeLock = NSLock()
            var didResume = false
            let resumeOnce: (Response) -> Void = { value in
                resumeLock.lock()
                let alreadyResumed = didResume
                didResume = true
                resumeLock.unlock()
                guard !alreadyResumed else { return }
                continuation.resume(returning: value)
            }

            let proxy = currentConnection().remoteObjectProxyWithErrorHandler { [weak self] _ in
                guard let self else {
                    resumeOnce(fallback)
                    return
                }
                Task { @MainActor in
                    self.invalidateConnection()
                    // The very first connection to an on-demand launchd service commonly gets
                    // one XPC_ERROR_CONNECTION_INTERRUPTED while the daemon cold-starts, even
                    // though the daemon comes up fine right after — so one retry on a fresh
                    // connection before giving up avoids surfacing a spurious failure to the UI.
                    guard retriesRemaining > 0 else {
                        resumeOnce(fallback)
                        return
                    }
                    let retryResult = await self.call(
                        requestData: requestData,
                        fallback: fallback,
                        retriesRemaining: retriesRemaining - 1,
                        invoke: invoke
                    )
                    resumeOnce(retryResult)
                }
            } as? HelperXPCProtocol
            guard let proxy else {
                resumeOnce(fallback)
                return
            }
            invoke(proxy, requestData) { data in
                let response = (try? JSONDecoder().decode(Response.self, from: data)) ?? fallback
                resumeOnce(response)
            }
        }
    }

    private func currentConnection() -> NSXPCConnection {
        if let connection { return connection }
        let newConnection = NSXPCConnection(machServiceName: helperMachServiceName, options: .privileged)
        newConnection.remoteObjectInterface = NSXPCInterface(with: HelperXPCProtocol.self)
        newConnection.invalidationHandler = { [weak self] in
            Task { @MainActor in self?.connection = nil }
        }
        newConnection.resume()
        connection = newConnection
        return newConnection
    }

    private func invalidateConnection() {
        connection?.invalidate()
        connection = nil
    }
}
