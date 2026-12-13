// Runs the REAL Spruce scanners (compiled from the app sources) so timings reflect today's code.
import Foundation

@main
struct Bench {
    static func recursiveSize(of url: URL) -> Int64 {
        // Verbatim from LeftoverAnalyzer.recursiveSize (Services.swift)
        let resourceKeys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        if let values = try? url.resourceValues(forKeys: resourceKeys), values.isRegularFile == true {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(resourceKeys), options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            total += autoreleasepool {
                guard let values = try? fileURL.resourceValues(forKeys: resourceKeys), values.isRegularFile == true else { return 0 }
                return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            }
        }
        return total
    }

    static func main() async {
        let args = CommandLine.arguments
        let start = Date()
        if args[1] == "scan" {
            let root = URL(fileURLWithPath: args[2])
            let children = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
            var total: Int64 = 0; var n = 0
            for c in children { let s = recursiveSize(of: c); if s > 0 { total += s; n += 1 } }
            print("scan: \(n) entries, \(total) bytes, \(String(format: "%.3f", Date().timeIntervalSince(start)))s")
        } else {
            let groups = await DuplicateScanner.scan()
            let reclaim = groups.reduce(Int64(0)) { $0 + $1.unitSize * Int64($1.files.count - 1) }
            let files = groups.reduce(0) { $0 + $1.files.count }
            print("dupes: \(groups.count) groups, \(files) files, \(reclaim) reclaimable bytes, \(String(format: "%.3f", Date().timeIntervalSince(start)))s")
        }
    }
}
