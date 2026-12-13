import AppKit
import Foundation
import Observation

nonisolated struct ProcessSample: Identifiable, Sendable, Hashable {
    let pid: Int32
    let name: String
    let bundleURL: URL?
    /// Physical footprint (matches Activity Monitor's "Memory" column), not raw resident size —
    /// resident size double-counts pages shared across processes (frameworks, shared caches).
    let memoryBytes: UInt64
    /// Fraction of a single core, e.g. 1.5 = 150%. Not normalized by core count, matching
    /// Activity Monitor / `top` conventions, so multi-threaded processes can exceed 1.0.
    let cpuFraction: Double

    init(
        pid: Int32,
        name: String,
        bundleURL: URL? = nil,
        memoryBytes: UInt64,
        cpuFraction: Double
    ) {
        self.pid = pid
        self.name = name
        self.bundleURL = bundleURL
        self.memoryBytes = memoryBytes
        self.cpuFraction = cpuFraction
    }

    var id: Int32 { pid }

    var formattedMemory: String { ByteCountFormatter.string(fromByteCount: Int64(memoryBytes), countStyle: .memory) }
    var formattedCPU: String { String(format: "%.0f%%", cpuFraction * 100) }
}

enum ProcessTerminationMode: Sendable {
    case graceful
    case force
}

enum ProcessTerminationError: LocalizedError {
    case protected(String)
    case noLongerRunning
    case permissionDenied
    case requestRejected

    var errorDescription: String? {
        switch self {
        case let .protected(reason): reason
        case .noLongerRunning: "This process is no longer running."
        case .permissionDenied: "macOS did not allow Spruce to end this process."
        case .requestRejected: "The process did not accept the request. Try Force Quit if it remains active."
        }
    }
}

enum ProcessTerminationPolicy {
    nonisolated private struct Args: Encodable, Sendable {
        let pid: Int32
        let name: String
        let currentPid: Int32
    }

    /// The rules live in the Rust engine (`monitor.rs`); this only forwards the question.
    nonisolated static func protectionReason(
        for process: ProcessSample,
        currentPID: Int32
    ) -> String? {
        let reason: String?? = try? SpruceEngine.call(
            "process.protection_reason",
            Args(pid: process.pid, name: process.name, currentPid: currentPID)
        )
        return reason ?? nil
    }
}

@MainActor
enum ProcessTerminator {
    private enum Signal: String, Encodable, Sendable {
        case probe, term, kill
    }

    private struct SignalArgs: Encodable, Sendable {
        let pid: Int32
        let signal: Signal
    }

    static func protectionReason(for process: ProcessSample) -> String? {
        ProcessTerminationPolicy.protectionReason(
            for: process,
            currentPID: ProcessInfo.processInfo.processIdentifier
        )
    }

    /// Sends `signal` through the engine and maps its answer to the UI's error type.
    private static func send(_ signal: Signal, to pid: Int32) throws {
        let status: String = (try? SpruceEngine.call("process.signal", SignalArgs(pid: pid, signal: signal))) ?? "rejected"
        switch status {
        case "ok": return
        case "no_longer_running": throw ProcessTerminationError.noLongerRunning
        case "permission_denied": throw ProcessTerminationError.permissionDenied
        default: throw ProcessTerminationError.requestRejected
        }
    }

    static func terminate(_ process: ProcessSample, mode: ProcessTerminationMode) throws {
        if let reason = protectionReason(for: process) {
            throw ProcessTerminationError.protected(reason)
        }

        try send(.probe, to: process.pid)

        // Regular apps get the same request Cmd-Q sends, so they can still prompt about
        // unsaved work; that part needs AppKit and stays here.
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.processIdentifier == process.pid && !$0.isTerminated
        }) {
            let accepted = mode == .force ? app.forceTerminate() : app.terminate()
            guard accepted else { throw ProcessTerminationError.requestRejected }
            return
        }

        try send(mode == .force ? .kill : .term, to: process.pid)
    }
}

@MainActor
@Observable
final class ProcessMonitor {
    enum Metric: String, CaseIterable, Identifiable {
        case memory = "Memory"
        case cpu = "CPU"
        var id: String { rawValue }
    }

    private(set) var processes: [ProcessSample] = []
    private var byCPU: [ProcessSample] = []
    private(set) var hasCPUSample = false
    @ObservationIgnored private var request = 0

    func ranked(by metric: Metric) -> [ProcessSample] {
        metric == .memory ? processes : byCPU
    }

    private let loop = SamplingLoop(interval: .seconds(3))
    var isSampling: Bool { loop.isSampling }

    func start() {
        loop.start { [weak self] in await self?.sample() }
    }

    func stop() { loop.stop() }

    func refresh() async {
        await sample()
    }

    private func sample() async {
        request &+= 1
        let current = request
        guard let snapshot = await ProcessSampler.shared.read(), !Task.isCancelled,
              current == request else { return }
        hasCPUSample = loop.record()
        processes = snapshot.memory
        byCPU = snapshot.cpu
    }
}

/// Keep enumeration, application metadata and ranking off the UI thread.
/// Serial reads preserve the engine's CPU delta baseline across refreshes.
private actor ProcessSampler {
    static let shared = ProcessSampler()

    nonisolated private struct SampleDTO: Decodable, Sendable {
        let pid: Int32
        let name: String
        let memoryBytes: UInt64
        let cpuFraction: Double
    }

    func read() -> (memory: [ProcessSample], cpu: [ProcessSample])? {
        guard !Task.isCancelled,
              let raw: [SampleDTO] = try? SpruceEngine.call("monitor.processes"),
              !Task.isCancelled else { return nil }

        var apps: [pid_t: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications {
            apps[app.processIdentifier] = app
        }
        // monitor.processes already returns descending physical footprint.
        let memory = raw.map { entry in
            let app = apps[entry.pid]
            return ProcessSample(
                pid: entry.pid,
                name: app?.localizedName ?? entry.name,
                bundleURL: app?.bundleURL,
                memoryBytes: entry.memoryBytes,
                cpuFraction: entry.cpuFraction
            )
        }
        return (memory, memory.sorted { $0.cpuFraction > $1.cpuFraction })
    }
}
