import Foundation
import Observation

struct SystemStats: Sendable {
    let cpuUsage: Double
    let memoryUsedFraction: Double
    let memoryUsedBytes: UInt64
    let memoryTotalBytes: UInt64
    let diskFreeBytes: Int64
    let diskTotalBytes: Int64

    var formattedDiskFree: String { ByteCountFormatter.string(fromByteCount: diskFreeBytes, countStyle: .file) }
    var formattedDiskTotal: String { ByteCountFormatter.string(fromByteCount: diskTotalBytes, countStyle: .file) }
    var diskUsedFraction: Double { diskTotalBytes > 0 ? 1 - Double(diskFreeBytes) / Double(diskTotalBytes) : 0 }

    var formattedMemoryUsed: String { ByteCountFormatter.string(fromByteCount: Int64(memoryUsedBytes), countStyle: .memory) }
    var formattedMemoryTotal: String { ByteCountFormatter.string(fromByteCount: Int64(memoryTotalBytes), countStyle: .memory) }
}

/// Shared by the two samplers. A quick reopen keeps the original deadline.
/// Take a short second reading to establish CPU deltas, including after sleep.
@MainActor
final class SamplingLoop {
    private let interval: Duration
    private var subscribers = 0
    private var task: Task<Void, Never>?
    private var lastSample: ContinuousClock.Instant?
    private var nextSample: ContinuousClock.Instant?
    var isSampling: Bool { task != nil }

    init(interval: Duration) {
        self.interval = interval
    }

    func record(at now: ContinuousClock.Instant = .now) -> Bool {
        let hasDelta = lastSample.map { now - $0 <= interval * 2 } ?? false
        lastSample = now
        nextSample = now + (hasDelta ? interval : .milliseconds(500))
        return hasDelta
    }

    func start(sample: @escaping @MainActor () async -> Void) {
        subscribers += 1
        guard task == nil else { return }
        task = Task(priority: .utility) { [weak self] in
            while let self, !Task.isCancelled {
                if let deadline = self.nextSample, deadline > .now {
                    try? await Task.sleep(until: deadline, clock: .continuous)
                    continue
                }
                // Retry at the normal cadence if the engine fails to return a sample.
                self.nextSample = .now + self.interval
                await sample()
            }
        }
    }

    func stop() {
        guard subscribers > 0 else { return }
        subscribers -= 1
        guard subscribers == 0 else { return }
        task?.cancel()
        task = nil
    }
}

@MainActor
@Observable
final class SystemMonitor {
    private(set) var stats: SystemStats?
    private(set) var hasCPUSample = false

    private let loop = SamplingLoop(interval: .seconds(2))
    var isSampling: Bool { loop.isSampling }

    func start() {
        loop.start { [weak self] in await self?.sample() }
    }

    func stop() { loop.stop() }

    nonisolated private struct StatsDTO: Decodable, Sendable {
        let cpuUsage: Double
        let memoryUsedFraction: Double
        let memoryUsedBytes: UInt64
        let memoryTotalBytes: UInt64
        let diskFreeBytes: Int64
        let diskTotalBytes: Int64
    }

    /// CPU, memory and disk counters are read by the Rust engine (`SpruceCore/src/monitor.rs`),
    /// which keeps the previous CPU tick snapshot itself.
    private func sample() async {
        guard let dto: StatsDTO = try? await SpruceEngine.run("monitor.system", priority: .utility), !Task.isCancelled else { return }
        hasCPUSample = loop.record()
        stats = SystemStats(
            cpuUsage: dto.cpuUsage,
            memoryUsedFraction: dto.memoryUsedFraction,
            memoryUsedBytes: dto.memoryUsedBytes,
            memoryTotalBytes: dto.memoryTotalBytes,
            diskFreeBytes: dto.diskFreeBytes,
            diskTotalBytes: dto.diskTotalBytes
        )
    }
}

extension SystemStats {
    func healthScore(hasItems: Bool) -> Int {
        var score = 100.0
        score -= max(0, cpuUsage - 0.75) * 32
        score -= max(0, memoryUsedFraction - 0.82) * 42
        score -= max(0, diskUsedFraction - 0.88) * 54
        if hasItems { score -= 7 }
        return Int(max(0, min(100, score)).rounded())
    }
}
