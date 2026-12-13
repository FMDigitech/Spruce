import Darwin
import Foundation
import Observation

/// Foreground-only Trash watcher: while Spruce is running, detects `.app` bundles the
/// user drags into `~/.Trash` directly from Finder (outside Spruce's own uninstall
/// flow) and surfaces them so leftovers can still be offered. Deliberately does not run as a
/// background/login-item agent — that would need its own launch agent target, which is out
/// of scope for this "simple" version (§5.3: still just detects and asks, never acts alone).
@MainActor
@Observable
final class TrashMonitor {
    private(set) var detectedApplication: ApplicationItem?

    private var source: DispatchSourceFileSystemObject?
    private var knownEntries: Set<String> = []
    private var selfMovedNames: Set<String> = []

    private var trashDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash", directoryHint: .isDirectory)
    }

    func start() {
        guard source == nil else { return }
        let descriptor = open(trashDirectory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }

        knownEntries = currentEntries()

        let newSource = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        newSource.setEventHandler { [weak self] in
            Task { @MainActor in self?.handleChange() }
        }
        newSource.setCancelHandler {
            close(descriptor)
        }
        newSource.resume()
        source = newSource
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    /// Call right after moving a file into `~/.Trash` ourselves, so the next directory-change
    /// event doesn't mistake our own move for a manual Finder drag.
    func noteSelfMove(_ trashFileName: String) {
        selfMovedNames.insert(trashFileName)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.selfMovedNames.remove(trashFileName)
        }
    }

    func dismissDetection() {
        detectedApplication = nil
    }

    private func currentEntries() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: trashDirectory.path)) ?? [])
    }

    private func handleChange() {
        let current = currentEntries()
        let newNames = Self.newApplicationEntries(previous: knownEntries, current: current, ignoring: selfMovedNames)
        knownEntries = current

        guard let name = newNames.first else { return }
        let url = trashDirectory.appendingPathComponent(name)
        detectedApplication = ApplicationCatalog.makeApplication(at: url)
    }

    /// Which `.app` bundles newly appeared. The diff lives in the Rust engine
    /// (`trash_watch.rs`) so it can be tested without a real `~/.Trash`.
    nonisolated static func newApplicationEntries(previous: Set<String>, current: Set<String>, ignoring: Set<String>) -> Set<String> {
        struct Args: Encodable {
            let previous: [String]
            let current: [String]
            let ignoring: [String]
        }
        let names: [String] = (try? SpruceEngine.call(
            "trash.new_application_entries",
            Args(previous: Array(previous), current: Array(current), ignoring: Array(ignoring))
        )) ?? []
        return Set(names)
    }
}
