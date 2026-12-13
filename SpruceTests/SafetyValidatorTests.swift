import Foundation
import Testing
@testable import Spruce

struct SafetyValidatorTests {
    @Test func blocksSystemRoots() {
        let paths = [
            "/System", "/System/Library", "/bin", "/sbin/init", "/usr/bin",
            "/Library/Apple/App Store", "/etc/hosts", "/tmp/scratch",
            "/private/var/db/receipts", "/var/db/receipts", "/private/var/root", "/private/var/log"
        ]
        for path in paths {
            #expect(SafetyValidator.isBlocked(URL(fileURLWithPath: path)), "expected \(path) to be blocked")
        }
    }

    @Test func allowsUserTemporaryDirectory() {
        // /private/var/folders/... is the sanctioned per-user temp/cache space and is
        // deliberately excluded from the /var canonicalization collapse; it must stay usable.
        #expect(!SafetyValidator.isBlocked(FileManager.default.temporaryDirectory))
    }

    @Test func blocksHomeRelativeSensitiveFolders() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for name in ["Mail", "Messages", "Photos", "Keychains"] {
            #expect(SafetyValidator.isBlocked(URL(fileURLWithPath: home + "/Library/" + name + "/Envelope Index")))
        }
    }

    @Test func blocksHomeDirectoryItself() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(SafetyValidator.isBlocked(home))
    }

    @Test func blocksRootPath() {
        #expect(SafetyValidator.isBlocked(URL(fileURLWithPath: "/")))
    }

    @Test func allowsOrdinaryLibraryPaths() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(!SafetyValidator.isBlocked(URL(fileURLWithPath: home + "/Library/Application Support/SomeApp")))
        #expect(!SafetyValidator.isBlocked(URL(fileURLWithPath: home + "/Library/Caches/com.example.app")))
    }

    @Test func helperAllowlistAcceptsOnlyKnownGlobalRoots() {
        #expect(SafetyValidator.isAllowedForHelper(URL(fileURLWithPath: "/Library/Application Support/SomeApp")))
        #expect(SafetyValidator.isAllowedForHelper(URL(fileURLWithPath: "/Library/LaunchDaemons/com.example.helper.plist")))
        #expect(!SafetyValidator.isAllowedForHelper(URL(fileURLWithPath: "/Library/Preferences/../../System/Library")))
        #expect(!SafetyValidator.isAllowedForHelper(URL(fileURLWithPath: "/Applications/Safari.app")))

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(!SafetyValidator.isAllowedForHelper(URL(fileURLWithPath: home + "/Library/Application Support/SomeApp")))
    }
}
