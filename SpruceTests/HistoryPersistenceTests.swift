import Foundation
import Testing
@testable import Spruce

struct HistoryPersistenceTests {
    private func makeFixtureURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("SpruceTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("history.json")
    }

    private func makeRecord(_ name: String) -> UninstallRecord {
        UninstallRecord(
            id: UUID(),
            applicationName: name,
            bundleIdentifier: "com.example.\(name)",
            date: Date(),
            items: [RemovalRecordItem(originalPath: "/tmp/\(name)", trashPath: "/tmp/trash/\(name)", size: 42)],
            skippedPaths: []
        )
    }

    @Test func roundTripsRecords() throws {
        let url = makeFixtureURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let records = [makeRecord("one"), makeRecord("two")]
        HistoryPersistence.save(records, to: url)

        let loaded = HistoryPersistence.load(from: url)
        #expect(loaded.count == 2)
        #expect(loaded.map(\.applicationName) == ["one", "two"])
    }

    @Test func truncatesToTheMostRecent() throws {
        let url = makeFixtureURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let records = (0..<(HistoryPersistence.limit + 5)).map { makeRecord("app\($0)") }
        HistoryPersistence.save(records, to: url)

        let loaded = HistoryPersistence.load(from: url)
        #expect(loaded.count == HistoryPersistence.limit)
        #expect(loaded.first?.applicationName == "app0", "the newest entries are the ones kept")
    }

    @Test func historyWrittenBeforeCleanupsWereRecordedStillLoadsAsUninstalls() throws {
        // The shape of a record from an older build: no "kind" key at all.
        let legacy = """
        [{"id":"\(UUID().uuidString)","applicationName":"Old App","bundleIdentifier":"com.old.app",
          "date":700000000,"items":[{"originalPath":"/a","trashPath":"/t/a","size":5}],"skippedPaths":["/b"]}]
        """
        let url = makeFixtureURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try Data(legacy.utf8).write(to: url)

        let loaded = HistoryPersistence.load(from: url)
        #expect(loaded.count == 1)
        #expect(loaded[0].kind == .uninstall)
        #expect(loaded[0].skippedPaths == ["/b"])
    }

    @Test func cleanupRecordsKeepTheirKindAndWhatWasSkipped() throws {
        let url = makeFixtureURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let record = UninstallRecord.cleanup(
            .duplicates,
            items: [RemovalRecordItem(originalPath: "/x/copy.txt", trashPath: "/t/copy.txt", size: 9)],
            skippedPaths: ["/x/locked.txt"]
        )
        HistoryPersistence.save([record], to: url)

        let loaded = try #require(HistoryPersistence.load(from: url).first)
        #expect(loaded.kind == .duplicates)
        #expect(loaded.applicationName == HistoryKind.duplicates.title)
        #expect(loaded.items.count == 1)
        #expect(loaded.skippedPaths == ["/x/locked.txt"])
    }

    @Test func replacingItemsKeepsTheRestOfTheEntry() {
        let record = UninstallRecord.cleanup(.junk, items: [
            RemovalRecordItem(originalPath: "/a", trashPath: "/t/a", size: 1),
            RemovalRecordItem(originalPath: "/b", trashPath: "/t/b", size: 2),
        ], skippedPaths: ["/c"])
        let trimmed = record.replacingItems([record.items[1]])
        #expect(trimmed.id == record.id)
        #expect(trimmed.kind == .junk)
        #expect(trimmed.skippedPaths == ["/c"])
        #expect(trimmed.totalSize == 2)
    }

    @Test func missingFileLoadsEmpty() {
        let loaded = HistoryPersistence.load(from: makeFixtureURL())
        #expect(loaded.isEmpty)
    }
}
