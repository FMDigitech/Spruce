import Testing
@testable import Spruce

struct TrashMonitorTests {
    @Test func detectsNewlyAddedApp() {
        let result = TrashMonitor.newApplicationEntries(
            previous: ["Old Item.txt"],
            current: ["Old Item.txt", "Slack.app"],
            ignoring: []
        )
        #expect(result == ["Slack.app"])
    }

    @Test func ignoresNonAppEntries() {
        let result = TrashMonitor.newApplicationEntries(
            previous: [],
            current: ["Screenshot.png", "notes.txt"],
            ignoring: []
        )
        #expect(result.isEmpty)
    }

    @Test func suppressesSelfMovedEntries() {
        let result = TrashMonitor.newApplicationEntries(
            previous: [],
            current: ["Slack.app"],
            ignoring: ["Slack.app"]
        )
        #expect(result.isEmpty)
    }

    @Test func noChangeYieldsNoDetection() {
        let result = TrashMonitor.newApplicationEntries(
            previous: ["Slack.app"],
            current: ["Slack.app"],
            ignoring: []
        )
        #expect(result.isEmpty)
    }

    @Test func matchIsCaseInsensitive() {
        let result = TrashMonitor.newApplicationEntries(
            previous: [],
            current: ["Weird.APP"],
            ignoring: []
        )
        #expect(result == ["Weird.APP"])
    }
}
