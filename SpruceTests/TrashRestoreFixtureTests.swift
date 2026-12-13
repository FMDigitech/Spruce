import Foundation
import Testing
@testable import Spruce

struct TrashRestoreFixtureTests {
    private func makeFixtureRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SpruceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func moveToTrashRelocatesSelectedWritableFiles() async throws {
        let root = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceDir = root.appendingPathComponent("source", isDirectory: true)
        let trashDir = root.appendingPathComponent("trash", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)

        let fileURL = sourceDir.appendingPathComponent("leftover.plist")
        try Data("fixture".utf8).write(to: fileURL)

        let candidate = RelatedFile(
            url: fileURL,
            category: .preferences,
            size: 8,
            confidence: .high,
            score: 100,
            reason: "test fixture",
            isProtected: false,
            isSelected: true
        )

        let outcome = await RemovalService.moveToTrash([candidate], trashDirectory: trashDir)

        #expect(outcome.moved.count == 1)
        #expect(outcome.skipped.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        #expect(FileManager.default.fileExists(atPath: outcome.moved[0].trashPath))
    }

    @Test func moveToTrashSkipsUnselectedAndProtectedFiles() async throws {
        let root = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceDir = root.appendingPathComponent("source", isDirectory: true)
        let trashDir = root.appendingPathComponent("trash", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)

        let unselectedURL = sourceDir.appendingPathComponent("unselected.plist")
        let protectedURL = sourceDir.appendingPathComponent("protected.plist")
        try Data("a".utf8).write(to: unselectedURL)
        try Data("b".utf8).write(to: protectedURL)

        let files = [
            RelatedFile(url: unselectedURL, category: .preferences, size: 1, confidence: .low, score: 10, reason: "", isProtected: false, isSelected: false),
            RelatedFile(url: protectedURL, category: .preferences, size: 1, confidence: .high, score: 100, reason: "", isProtected: true, isSelected: true)
        ]

        let outcome = await RemovalService.moveToTrash(files, trashDirectory: trashDir)

        #expect(outcome.moved.isEmpty)
        #expect(FileManager.default.fileExists(atPath: unselectedURL.path))
        #expect(FileManager.default.fileExists(atPath: protectedURL.path))
    }

    @Test func restoreReturnsFileToOriginalPath() async throws {
        let root = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceDir = root.appendingPathComponent("source", isDirectory: true)
        let trashDir = root.appendingPathComponent("trash", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)

        let fileURL = sourceDir.appendingPathComponent("leftover.plist")
        try Data("fixture".utf8).write(to: fileURL)

        let candidate = RelatedFile(url: fileURL, category: .preferences, size: 8, confidence: .high, score: 100, reason: "", isProtected: false, isSelected: true)
        let outcome = await RemovalService.moveToTrash([candidate], trashDirectory: trashDir)
        #expect(outcome.moved.count == 1)

        let record = UninstallRecord(
            id: UUID(),
            applicationName: "Fixture App",
            bundleIdentifier: "com.example.fixture",
            date: Date(),
            items: outcome.moved,
            skippedPaths: []
        )

        let failures = await RemovalService.restore(record)
        #expect(failures.isEmpty)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test func deletePermanentlyRemovesTrashedCopy() async throws {
        let root = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceDir = root.appendingPathComponent("source", isDirectory: true)
        let trashDir = root.appendingPathComponent("trash", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)

        let fileURL = sourceDir.appendingPathComponent("leftover.plist")
        try Data("fixture".utf8).write(to: fileURL)

        let candidate = RelatedFile(url: fileURL, category: .preferences, size: 8, confidence: .high, score: 100, reason: "", isProtected: false, isSelected: true)
        let outcome = await RemovalService.moveToTrash([candidate], trashDirectory: trashDir)
        #expect(outcome.moved.count == 1)

        let record = UninstallRecord(
            id: UUID(),
            applicationName: "Fixture App",
            bundleIdentifier: "com.example.fixture",
            date: Date(),
            items: outcome.moved,
            skippedPaths: []
        )

        let failures = await RemovalService.deletePermanently(record)
        #expect(failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: outcome.moved[0].trashPath))
    }

    @Test func emptyTrashReportsInvalidTrashLocation() async throws {
        let root = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appendingPathComponent("not-a-directory")
        try Data("fixture".utf8).write(to: fileURL)

        let succeeded = await RemovalService.emptyTrash(trashDirectory: fileURL)

        #expect(!succeeded)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
    }
}
