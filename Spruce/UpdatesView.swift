import AppKit
import Observation
import SwiftUI

/// State for the App Updates tool. Which casks are outdated, and the upgrade itself, run in the
/// Rust engine (`SpruceCore/src/updates.rs`, which shells out to `brew` with fixed arguments);
/// this type only shapes the results for the UI. Nothing is upgraded without a click on that
/// specific app, or on "Update All" followed by a confirmation that lists the apps.
@MainActor
@Observable
final class UpdatesModel {
    struct UpdateApp: Identifiable, Sendable, Equatable {
        let token: String
        let name: String
        let installedVersion: String
        let latestVersion: String
        let autoUpdates: Bool
        let appPath: String?

        var id: String { token }
    }

    nonisolated private struct CaskDTO: Decodable, Sendable {
        let token: String
        let name: String
        let installedVersion: String
        let latestVersion: String
        let autoUpdates: Bool
        let appPath: String?
    }

    nonisolated private struct ScanDTO: Decodable, Sendable {
        let brewFound: Bool
        let casks: [CaskDTO]
    }

    nonisolated private struct UpgradeArgs: Encodable, Sendable {
        let token: String
    }

    nonisolated private struct UpgradeDTO: Decodable, Sendable {
        let token: String
        let success: Bool
        let output: String
    }

    var apps: [UpdateApp] = []
    var isScanning = false
    var hasScanned = false
    var isBrewMissing = false
    var scanError: String?
    var upgradingToken: String?
    /// brew's own output for each upgrade that failed, keyed by cask token.
    var failures: [String: String] = [:]
    var notice: String?

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var upgradeTask: Task<Void, Never>?

    var isBusy: Bool { isScanning || upgradingToken != nil }

    static func isRunning(_ app: UpdateApp) -> Bool {
        guard let path = app.appPath else { return false }
        return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == path }
    }

    /// Apps "Update All" would touch: everything that isn't running right now.
    var bulkCandidates: [UpdateApp] { apps.filter { !Self.isRunning($0) } }

    func scan() {
        guard !isBusy else { return }
        guard HomebrewCatalog.locateBrewExecutable() != nil else {
            apps = []
            isBrewMissing = true
            hasScanned = true
            return
        }
        isBrewMissing = false
        scanError = nil
        isScanning = true
        scanTask = Task {
            do {
                let dto: ScanDTO = try await SpruceEngine.run("updates.scan", priority: .utility)
                isBrewMissing = !dto.brewFound
                apps = dto.casks.map {
                    UpdateApp(
                        token: $0.token, name: $0.name, installedVersion: $0.installedVersion,
                        latestVersion: $0.latestVersion, autoUpdates: $0.autoUpdates, appPath: $0.appPath
                    )
                }
                failures = failures.filter { failed in apps.contains { $0.token == failed.key } }
                hasScanned = true
            } catch {
                // A cancelled scan says nothing about the apps, so it must not look like "all up to date".
                if !Task.isCancelled {
                    scanError = error.localizedDescription
                    hasScanned = true
                }
            }
            isScanning = false
        }
    }

    func cancelScan() { scanTask?.cancel() }

    /// Stops the running upgrade (and the rest of an "Update All"). brew is terminated.
    func cancelUpgrade() { upgradeTask?.cancel() }

    func upgrade(_ app: UpdateApp) {
        guard !isBusy, !Self.isRunning(app) else { return }
        notice = nil
        upgradeTask = Task {
            upgradingToken = app.token
            await performUpgrade(app)
            upgradingToken = nil
        }
    }

    /// One `brew upgrade --cask <token>` per app, in order; a failure doesn't stop the rest.
    func upgradeAll(_ list: [UpdateApp]) {
        guard !isBusy else { return }
        notice = nil
        upgradeTask = Task {
            var updated = 0
            for app in list {
                if Task.isCancelled { break }
                // Re-checked per app: it may have been opened since the dialog was shown.
                if Self.isRunning(app) { continue }
                upgradingToken = app.token
                if await performUpgrade(app) { updated += 1 }
            }
            upgradingToken = nil
            if updated > 0 { notice = "\(updated) app\(updated == 1 ? "" : "s") updated." }
        }
    }

    @discardableResult
    private func performUpgrade(_ app: UpdateApp) async -> Bool {
        failures[app.token] = nil
        do {
            let result: UpgradeDTO = try await SpruceEngine.run("updates.upgrade", UpgradeArgs(token: app.token), priority: .utility)
            if result.success {
                apps.removeAll { $0.token == app.token }
                notice = "\(app.name) updated to \(app.latestVersion)."
                return true
            }
            failures[app.token] = result.output.isEmpty ? "Homebrew reported a failure without any details." : result.output
        } catch {
            failures[app.token] = error.localizedDescription
        }
        return false
    }
}

struct UpdatesView: View {
    @Environment(AppStore.self) private var store
    @State private var isConfirmingAll = false
    /// Frozen when the dialog opens, so the list the user confirmed is the list that runs.
    @State private var confirmedApps: [UpdatesModel.UpdateApp] = []

    private var model: UpdatesModel { store.updates }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "App Updates",
                subtitle: "Homebrew apps with a newer version. Nothing updates until you click Update",
                systemImage: "arrow.down.circle"
            ) {
                Button { model.scan() } label: { Label("Check Again", systemImage: "arrow.clockwise") }
                    .buttonStyle(.bordered)
                    .disabled(model.isBusy)
            }
            content
        }
        .onAppear { if !model.hasScanned && !model.isBusy { model.scan() } }
        .onDisappear { model.cancelScan() }
        .confirmationDialog(
            "Update \(confirmedApps.count) app\(confirmedApps.count == 1 ? "" : "s")?",
            isPresented: $isConfirmingAll,
            titleVisibility: .visible
        ) {
            Button("Update \(confirmedApps.count) App\(confirmedApps.count == 1 ? "" : "s")") { model.upgradeAll(confirmedApps) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmedApps.map { "\($0.name)  \($0.installedVersion) → \($0.latestVersion)" }.joined(separator: "\n")
                + "\n\nHomebrew downloads each update from its publisher and replaces the app. Apps that are open are skipped.")
        }
    }

    @ViewBuilder private var content: some View {
        if model.isBrewMissing {
            ToolStateView(
                title: "Homebrew not found",
                message: "Spruce checked /opt/homebrew and /usr/local but couldn't find an installation. App Updates only works with apps installed through Homebrew.",
                systemImage: "mug.fill",
                tint: Palette.amber
            )
        } else if model.isScanning && model.apps.isEmpty {
            ToolStateView(
                title: "Checking for updates",
                message: "Asking Homebrew which of your apps have a newer version. This can take a minute.",
                systemImage: "arrow.down.circle",
                isLoading: true
            )
        } else if let error = model.scanError, model.apps.isEmpty {
            ToolStateView(
                title: "Couldn't check for updates",
                message: error,
                systemImage: "exclamationmark.triangle.fill",
                tint: Palette.amber
            )
        } else if model.hasScanned && model.apps.isEmpty {
            ToolStateView(
                title: "Everything is up to date",
                message: model.notice ?? "Every app installed through Homebrew is on its latest version.",
                systemImage: "checkmark.shield.fill",
                tint: Palette.green
            )
        } else {
            list
            bottomBar
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if let notice = model.notice {
                    Label(notice, systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 12)
                }
                if let error = model.scanError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Palette.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 12)
                }
                ForEach(model.apps) { app in
                    UpdateRow(
                        app: app,
                        isRunning: UpdatesModel.isRunning(app),
                        isUpgrading: model.upgradingToken == app.token,
                        isDisabled: model.isBusy,
                        failure: model.failures[app.token],
                        update: { model.upgrade(app) },
                        cancel: { model.cancelUpgrade() }
                    )
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }

    private var bottomBar: some View {
        BottomActionBar {
            Label("Each update runs only after you ask for it", systemImage: "hand.tap")
                .font(.body.weight(.medium))
                .foregroundStyle(Palette.secondary)
        } trailing: {
            let candidates = model.bulkCandidates
            Button {
                confirmedApps = candidates
                isConfirmingAll = true
            } label: {
                Text("Update All (\(candidates.count))…").frame(minWidth: 150)
            }
            .buttonStyle(.bordered).controlSize(.large)
            .disabled(candidates.isEmpty || model.isBusy)
        }
    }
}

private struct UpdateRow: View {
    let app: UpdatesModel.UpdateApp
    let isRunning: Bool
    let isUpgrading: Bool
    let isDisabled: Bool
    let failure: String?
    let update: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.headline)
                    Text("\(app.installedVersion) → \(app.latestVersion)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                    Text("brew upgrade --cask \(app.token)")
                        .font(.caption.monospaced())
                        .foregroundStyle(Palette.tertiary)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 12)
                if isUpgrading {
                    ProgressView().controlSize(.small)
                    Button("Cancel", action: cancel).buttonStyle(.bordered)
                } else {
                    Button("Update", action: update)
                        .buttonStyle(.borderedProminent)
                        .disabled(isDisabled || isRunning)
                        .accessibilityLabel("Update \(app.name)")
                }
            }
            if isRunning {
                Label("Running. Quit \(app.name) first, then update", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Palette.amber)
            }
            if isUpgrading {
                Text("Homebrew is downloading and installing the update…")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            } else if app.autoUpdates {
                Text("This app can also update itself.")
                    .font(.caption)
                    .foregroundStyle(Palette.tertiary)
            }
            if let failure {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Update failed. Homebrew said:", systemImage: "xmark.octagon.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    Text(failure)
                        .font(.caption.monospaced())
                        .foregroundStyle(Palette.secondary)
                        .textSelection(.enabled)
                        .lineLimit(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(Palette.canvasRaised, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Divider().opacity(0.55) }
    }

    @ViewBuilder private var icon: some View {
        if let path = app.appPath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: 24))
                .foregroundStyle(Palette.tertiary)
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
        }
    }
}
