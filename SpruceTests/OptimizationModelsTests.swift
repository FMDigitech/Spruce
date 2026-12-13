import Foundation
import Testing
@testable import Spruce

struct OptimizationModelsTests {
    @Test func derivesApplicationIdentityFromNestedExecutable() {
        let item = LoginItem(
            url: URL(fileURLWithPath: "/Users/test/Library/LaunchAgents/com.example.spruce.plist"),
            label: "com.example.spruce",
            programPath: "/Applications/Spruce.app/Contents/MacOS/Spruce",
            isSystemScope: false,
            size: 512,
            isSelected: false
        )

        #expect(item.applicationURL?.path == "/Applications/Spruce.app")
        #expect(item.displayName == "Spruce")
        #expect(item.displayPath == "/Applications/Spruce.app")
    }

    @Test func fallsBackToExecutableWhenNoApplicationBundleExists() {
        let item = LoginItem(
            url: URL(fileURLWithPath: "/Users/test/Library/LaunchAgents/com.example.worker.plist"),
            label: "com.example.worker",
            programPath: "/usr/local/bin/example-worker",
            isSystemScope: false,
            size: 256,
            isSelected: false
        )

        #expect(item.applicationURL == nil)
        #expect(item.displayName == "example-worker")
        #expect(item.displayPath == "/usr/local/bin/example-worker")
    }

    @Test func approvalKeyChangesWhenLaunchTargetChanges() {
        let original = LoginItem(
            url: URL(fileURLWithPath: "/Users/test/Library/LaunchAgents/com.example.worker.plist"),
            label: "com.example.worker",
            programPath: "/usr/local/bin/example-worker",
            isSystemScope: false,
            size: 256,
            isSelected: false
        )
        let changed = LoginItem(
            url: original.url,
            label: original.label,
            programPath: "/usr/local/bin/different-worker",
            isSystemScope: false,
            size: 256,
            isSelected: false
        )

        #expect(original.approvalKey != changed.approvalKey)
    }

    @Test func persistsApprovedStartupItems() throws {
        let suiteName = "OptimizationModelsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let expected: Set<String> = ["first-item", "second-item"]

        LoginItemApprovalPersistence.save(expected, to: defaults)

        #expect(LoginItemApprovalPersistence.load(from: defaults) == expected)
    }
}
