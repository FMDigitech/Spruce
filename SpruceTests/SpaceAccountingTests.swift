import Foundation
import Testing
@testable import Spruce

struct SpaceAccountingTests {
    @Test func recursiveSizeIncludesHiddenFilesAndNestedPackages() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpruceSpaceTests-\(UUID().uuidString)", isDirectory: true)
        let package = root.appendingPathComponent("Library.photoslibrary/Originals", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data(repeating: 1, count: 4_096).write(to: package.appendingPathComponent("photo.bin"))
        try Data(repeating: 2, count: 4_096).write(to: root.appendingPathComponent(".hidden-cache"))

        #expect(LeftoverAnalyzer.recursiveSize(of: root) >= 8_192)
    }

    @Test func reclaimableSpaceDeduplicatesEqualAndNestedPaths() {
        let root = URL(fileURLWithPath: "/tmp/cache")
        let nested = root.appendingPathComponent("Browser")
        let separate = URL(fileURLWithPath: "/tmp/duplicate")
        let similarPrefix = URL(fileURLWithPath: "/tmp/cache-old")

        let total = ReclaimableSpaceCalculator.uniqueBytes(candidates: [
            (root, 1_000),
            (root, 900),
            (nested, 700),
            (separate, 500),
            (similarPrefix, 250),
            (similarPrefix.appendingPathComponent("nested"), 100)
        ])

        #expect(total == 1_750)
    }

    @Test func reclaimableSpaceHandlesLargeNestedTrees() {
        let candidates = (0..<25_000).map { index in
            (
                URL(fileURLWithPath: "/tmp/cache/\(index / 100)/item-\(index)"),
                Int64(1)
            )
        } + [
            (URL(fileURLWithPath: "/tmp/cache"), Int64(2_000_000))
        ]

        let total = ReclaimableSpaceCalculator.uniqueBytes(candidates: candidates)

        #expect(total == 2_000_000)
    }
}
