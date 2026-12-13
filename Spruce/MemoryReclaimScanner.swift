import AppKit
import CoreGraphics
import Foundation

struct MemoryReclaimCandidate: Identifiable, Sendable, Hashable {
    let processIdentifier: pid_t
    let bundleURL: URL?
    let name: String
    let memoryBytes: UInt64

    var id: pid_t { processIdentifier }
    var formattedMemory: String { ByteCountFormatter.string(fromByteCount: Int64(memoryBytes), countStyle: .memory) }
}

/// The only way to genuinely return memory to the system without root is to quit something
/// that's holding onto it — forcing macOS's own compressor/pager to purge inactive pages
/// (the classic "RAM cleaner" trick) doesn't free anything an app still needs, and just makes
/// the next access to that data slower. So instead of pretending to "clean" memory, this finds
/// apps that are genuinely idle in the background and quits them automatically.
///
/// The selection rules (never the frontmost app, never anything with an on-screen window, only
/// apps holding enough memory to be worth the interruption) run in the Rust engine; this file
/// only gathers the AppKit / Quartz facts they need and performs the polite quit.
enum MemoryReclaimScanner {
    nonisolated private struct AppArg: Encodable, Sendable {
        let pid: Int32
        let name: String
        let bundlePath: String?
        let isRegular: Bool
    }

    nonisolated private struct MemoryArg: Encodable, Sendable {
        let pid: Int32
        let bytes: UInt64
    }

    nonisolated private struct Args: Encodable, Sendable {
        let apps: [AppArg]
        let memory: [MemoryArg]
        let visiblePids: [Int32]
        let frontmostPid: Int32?
        let ownPid: Int32
        let auto: Bool
    }

    nonisolated private struct CandidateDTO: Decodable, Sendable {
        let pid: Int32
        let name: String
        let bundlePath: String?
        let memoryBytes: UInt64
    }

    @MainActor
    private static func select(processes: [ProcessSample], auto: Bool) -> [MemoryReclaimCandidate] {
        let apps = NSWorkspace.shared.runningApplications.map {
            AppArg(
                pid: $0.processIdentifier,
                name: $0.localizedName ?? "Unknown",
                bundlePath: $0.bundleURL?.path,
                isRegular: $0.activationPolicy == .regular
            )
        }
        let args = Args(
            apps: apps,
            memory: processes.map { MemoryArg(pid: $0.pid, bytes: $0.memoryBytes) },
            visiblePids: auto ? Array(pidsWithVisibleWindows()) : [],
            frontmostPid: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            ownPid: ProcessInfo.processInfo.processIdentifier,
            auto: auto
        )
        let found: [CandidateDTO] = (try? SpruceEngine.call("memory.reclaim_candidates", args)) ?? []
        return found.map {
            MemoryReclaimCandidate(
                processIdentifier: $0.pid,
                bundleURL: $0.bundlePath.map { URL(fileURLWithPath: $0) },
                name: $0.name,
                memoryBytes: $0.memoryBytes
            )
        }
    }

    @MainActor
    static func candidates(processes: [ProcessSample]) -> [MemoryReclaimCandidate] {
        select(processes: processes, auto: false)
    }

    /// The automatic, no-picklist selection.
    @MainActor
    static func autoReclaimCandidates(processes: [ProcessSample]) -> [MemoryReclaimCandidate] {
        select(processes: processes, auto: true)
    }

    /// PIDs that own at least one normal, on-screen window right now. Layer 0 filters out menu
    /// extras, the Dock, and other system chrome so a background app with a stray utility
    /// window doesn't get excluded by accident. Doesn't need Screen Recording permission —
    /// that's only required to read window *titles* for other apps, not ownership/geometry.
    private static func pidsWithVisibleWindows() -> Set<pid_t> {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: AnyObject]] else { return [] }

        var pids: Set<pid_t> = []
        for window in windowList {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t else { continue }
            pids.insert(pid)
        }
        return pids
    }

    /// A plain (non-forced) terminate — the same request Cmd-Q sends, so an app with unsaved
    /// changes still gets to prompt the user instead of silently losing data.
    @MainActor
    @discardableResult
    static func quit(_ candidate: MemoryReclaimCandidate) -> Bool {
        guard let app = NSWorkspace.shared.runningApplications
            .first(where: { $0.processIdentifier == candidate.processIdentifier })
        else { return false }
        return app.terminate()
    }

    @MainActor
    @discardableResult
    static func quitAll(_ candidates: [MemoryReclaimCandidate]) -> UInt64 {
        var freedBytes: UInt64 = 0
        for candidate in candidates where quit(candidate) {
            freedBytes += candidate.memoryBytes
        }
        return freedBytes
    }
}
