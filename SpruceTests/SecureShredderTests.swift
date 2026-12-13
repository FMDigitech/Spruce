import Foundation
import Testing
@testable import Spruce

struct SecureShredderTests {
    @Test func rejectsLeafSymlinkWithoutChangingDestination() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpruceShredderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let destination = root.appendingPathComponent("destination.txt")
        let link = root.appendingPathComponent("selected-link.txt")
        let original = Data("keep this content".utf8)
        try original.write(to: destination)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)

        let outcome = await SecureShredder.shred([link], passes: 1)

        #expect(outcome.succeeded.isEmpty)
        #expect(outcome.failed == [link])
        #expect(try Data(contentsOf: destination) == original)
        #expect(FileManager.default.fileExists(atPath: link.path))
    }

    @Test func acceptsAndDeletesOrdinaryRegularFile() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpruceShredderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let file = root.appendingPathComponent("ordinary.txt")
        try Data("temporary content".utf8).write(to: file)

        let outcome = await SecureShredder.shred([file], passes: 1)

        #expect(outcome.succeeded == [file])
        #expect(outcome.failed.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func rejectsPathThroughAncestorSymlinkWithoutChangingDestination() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpruceShredderTests-\(UUID().uuidString)", isDirectory: true)
        let realDirectory = root.appendingPathComponent("real", isDirectory: true)
        let linkedDirectory = root.appendingPathComponent("linked", isDirectory: true)
        try FileManager.default.createDirectory(at: realDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let destination = realDirectory.appendingPathComponent("destination.txt")
        let selectedPath = linkedDirectory.appendingPathComponent("destination.txt")
        let original = Data("keep ancestor target".utf8)
        try original.write(to: destination)
        try FileManager.default.createSymbolicLink(at: linkedDirectory, withDestinationURL: realDirectory)

        let outcome = await SecureShredder.shred([selectedPath], passes: 1)

        #expect(outcome.succeeded.isEmpty)
        #expect(outcome.failed == [selectedPath])
        #expect(try Data(contentsOf: destination) == original)
    }
}
