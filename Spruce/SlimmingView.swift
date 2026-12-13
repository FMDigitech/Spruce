import AppKit
import Observation
import SwiftUI

/// State for the App Slimming tool. The scan and the changes run in the Rust engine
/// (`SpruceCore/src/slimming.rs`); this type only shapes them for the UI.
@MainActor
@Observable
final class SlimmingModel {
    struct SlimApp: Identifiable, Sendable {
        let path: String
        let name: String
        let bundleID: String
        let size: Int64
        let languageBytes: Int64
        let languagePaths: [String]
        let archBytes: Int64
        let archPaths: [String]
        let archNames: [String]
        var removeLanguages: Bool
        var thinArchitectures: Bool

        var id: String { path }
        var selectedBytes: Int64 {
            (removeLanguages ? languageBytes : 0) + (thinArchitectures ? archBytes : 0)
        }
    }

    nonisolated private struct ScanArgs: Encodable, Sendable {
        let keepLanguages: [String]
    }

    nonisolated private struct AppDTO: Decodable, Sendable {
        let path: String
        let name: String
        let bundleId: String
        let size: Int64
        let languageBytes: Int64
        let languagePaths: [String]
        let archBytes: Int64
        let archPaths: [String]
        let archNames: [String]
    }

    nonisolated private struct ScanDTO: Decodable, Sendable {
        let apps: [AppDTO]
        let skipped: Int
        let hostArch: String
    }

    nonisolated private struct ApplyArgs: Encodable, Sendable {
        let languagePaths: [String]
        let thinPaths: [String]
    }

    nonisolated private struct MovedDTO: Decodable, Sendable {
        let size: Int64
    }

    nonisolated private struct ThinnedDTO: Decodable, Sendable {
        let saved: Int64
    }

    nonisolated private struct ApplyDTO: Decodable, Sendable {
        let languagesRemoved: [MovedDTO]
        let thinned: [ThinnedDTO]
        let failed: [String]
    }

    var apps: [SlimApp] = []
    var skippedCount = 0
    var hostArch = ""
    var isScanning = false
    var isApplying = false
    var hasScanned = false
    var resultMessage: String?

    var runningBundleIDs: Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    /// Running apps are never changed, so their choices don't count towards the total.
    var selectedBytes: Int64 {
        let running = runningBundleIDs
        return apps.filter { !running.contains($0.bundleID) }.reduce(0) { $0 + $1.selectedBytes }
    }

    var selectedAppCount: Int {
        let running = runningBundleIDs
        return apps.filter { $0.selectedBytes > 0 && !running.contains($0.bundleID) }.count
    }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        Task {
            let args = ScanArgs(keepLanguages: Locale.preferredLanguages)
            if let dto: ScanDTO = try? await SpruceEngine.run("slimming.scan", args) {
                apps = dto.apps.map {
                    SlimApp(
                        path: $0.path, name: $0.name, bundleID: $0.bundleId, size: $0.size,
                        languageBytes: $0.languageBytes, languagePaths: $0.languagePaths,
                        archBytes: $0.archBytes, archPaths: $0.archPaths, archNames: $0.archNames,
                        removeLanguages: $0.languageBytes > 0, thinArchitectures: false
                    )
                }
                skippedCount = dto.skipped
                hostArch = dto.hostArch
            }
            isScanning = false
            hasScanned = true
        }
    }

    /// "Don't suggest again": the engine remembers the app and leaves it out of every later scan.
    func exclude(_ app: SlimApp) {
        apps.removeAll { $0.id == app.id }
        Task { _ = await ExclusionService.add(app.path) }
    }

    func setLanguages(_ app: SlimApp, _ on: Bool) {
        guard let i = apps.firstIndex(where: { $0.id == app.id }) else { return }
        apps[i].removeLanguages = on
    }

    func setArchitectures(_ app: SlimApp, _ on: Bool) {
        guard let i = apps.firstIndex(where: { $0.id == app.id }) else { return }
        apps[i].thinArchitectures = on
    }

    func apply() {
        guard !isApplying else { return }
        let running = runningBundleIDs
        let chosen = apps.filter { $0.selectedBytes > 0 && !running.contains($0.bundleID) }
        guard !chosen.isEmpty else { return }
        isApplying = true
        let args = ApplyArgs(
            languagePaths: chosen.filter(\.removeLanguages).flatMap(\.languagePaths),
            thinPaths: chosen.filter(\.thinArchitectures).flatMap(\.archPaths)
        )
        Task {
            if let dto: ApplyDTO = try? await SpruceEngine.run("slimming.apply", args) {
                let freed = dto.languagesRemoved.reduce(0) { $0 + $1.size } + dto.thinned.reduce(0) { $0 + $1.saved }
                var message = "Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)). Everything removed is in the Trash."
                if !dto.failed.isEmpty { message += " \(dto.failed.count) item(s) could not be changed." }
                resultMessage = message
            } else {
                resultMessage = "The Spruce engine is unavailable."
            }
            isApplying = false
            hasScanned = false
            scan()
        }
    }
}

struct SlimmingView: View {
    @State private var model = SlimmingModel()
    @State private var isConfirming = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "App Slimming",
                subtitle: "Remove languages you don't use and code for processors this Mac doesn't have",
                systemImage: "arrow.down.right.and.arrow.up.left"
            ) {
                Button { model.scan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .buttonStyle(.bordered)
                    .disabled(model.isScanning || model.isApplying)
            }

            if model.isScanning && model.apps.isEmpty {
                ToolStateView(
                    title: "Looking inside your apps",
                    message: "Measuring language packs and universal binaries.",
                    systemImage: "app.dashed",
                    isLoading: true
                )
            } else if model.hasScanned && model.apps.isEmpty {
                ToolStateView(
                    title: "Nothing to slim",
                    message: "Your apps are already lean, or are managed by the App Store or Apple.",
                    systemImage: "checkmark.shield.fill",
                    tint: Palette.green
                )
            } else {
                list
                bottomBar
            }
        }
        .onAppear { if !model.hasScanned && !model.isScanning { model.scan() } }
        .confirmationDialog(
            "Slim \(model.selectedAppCount) app\(model.selectedAppCount == 1 ? "" : "s")?",
            isPresented: $isConfirming,
            titleVisibility: .visible
        ) {
            Button("Slim Apps") { model.apply() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Language folders and original executables are moved to the Trash, so you can put them back. Apps that update themselves may restore what was removed, and apps that check their own signature may ask you to reinstall.")
        }
    }

    private var list: some View {
        let running = model.runningBundleIDs
        return ScrollView {
            LazyVStack(spacing: 0) {
                if let message = model.resultMessage {
                    Label(message, systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 12)
                }
                ForEach(model.apps) { app in
                    SlimmingRow(
                        app: app,
                        hostArch: model.hostArch,
                        isRunning: running.contains(app.bundleID),
                        setLanguages: { model.setLanguages(app, $0) },
                        setArchitectures: { model.setArchitectures(app, $0) },
                        exclude: { model.exclude(app) }
                    )
                }
                if model.skippedCount > 0 {
                    Text("\(model.skippedCount) app\(model.skippedCount == 1 ? " is" : "s are") not listed because Apple, the App Store or file permissions protect them.")
                        .font(.footnote)
                        .foregroundStyle(Palette.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 12)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }

    private var bottomBar: some View {
        BottomActionBar {
            Label("Originals go to the Trash", systemImage: "shield.checkered")
                .font(.body.weight(.medium))
                .foregroundStyle(Palette.secondary)
        } trailing: {
            Button { isConfirming = true } label: {
                if model.isApplying {
                    ProgressView().controlSize(.small).frame(width: 170)
                } else {
                    Text("Slim \(ByteCountFormatter.string(fromByteCount: model.selectedBytes, countStyle: .file))")
                        .frame(minWidth: 170)
                }
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(model.selectedBytes == 0 || model.isApplying)
        }
    }
}

private struct SlimmingRow: View {
    let app: SlimmingModel.SlimApp
    let hostArch: String
    let isRunning: Bool
    let setLanguages: (Bool) -> Void
    let setArchitectures: (Bool) -> Void
    let exclude: () -> Void

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(app.name).font(.headline)
                    if isRunning {
                        Text("Running — quit it to slim")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Palette.amber)
                    }
                    Spacer()
                    Text(size(app.size)).font(.callout.monospacedDigit()).foregroundStyle(Palette.secondary)
                    Menu {
                        Button("Don't Suggest Again", action: exclude)
                    } label: {
                        Image(systemName: "ellipsis.circle").foregroundStyle(Palette.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("More actions")
                    .accessibilityLabel("More actions for \(app.name)")
                }
                if app.languageBytes > 0 {
                    Toggle(isOn: Binding(get: { app.removeLanguages && !isRunning }, set: setLanguages)) {
                        HStack {
                            Text("Unused languages (\(app.languagePaths.count))")
                            Spacer()
                            Text(size(app.languageBytes)).monospacedDigit().foregroundStyle(Palette.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .disabled(isRunning)
                }
                if app.archBytes > 0 {
                    Toggle(isOn: Binding(get: { app.thinArchitectures && !isRunning }, set: setArchitectures)) {
                        HStack {
                            Text("\(app.archNames.joined(separator: ", ")) code in \(app.archPaths.count) file\(app.archPaths.count == 1 ? "" : "s") — this Mac runs \(hostArch)")
                            Spacer()
                            Text(size(app.archBytes)).monospacedDigit().foregroundStyle(Palette.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .disabled(isRunning)
                }
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Divider().opacity(0.55) }
    }
}
