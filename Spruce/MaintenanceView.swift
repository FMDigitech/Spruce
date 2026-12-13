import SwiftUI

struct MaintenanceView: View {
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "Maintenance scripts",
                subtitle: "Run a macOS maintenance task and review its result",
                systemImage: "wrench.and.screwdriver.fill"
            )

            ScrollView {
                LazyVStack(spacing: 8) {
                    FreeUpMemoryCard()

                    ForEach(MaintenanceAction.allCases) { action in
                        MaintenanceActionRow(action: action)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .monitorWhileVisible()
    }
}

private struct FreeUpMemoryCard: View {
    @Environment(SystemMonitor.self) private var systemMonitor
    @Environment(ProcessMonitor.self) private var processMonitor
    @State private var isOptimizing = false
    @State private var lastResult: String?

    private var candidates: [MemoryReclaimCandidate] {
        MemoryReclaimScanner.autoReclaimCandidates(processes: processMonitor.processes)
    }

    private var memorySubtitle: String {
        guard let stats = systemMonitor.stats else { return "Reading memory pressure…" }
        return "\(stats.formattedMemoryUsed) of \(stats.formattedMemoryTotal) in use (\(Int(stats.memoryUsedFraction * 100))%)"
    }

    private func candidateSummary(_ candidates: [MemoryReclaimCandidate]) -> String {
        let candidatesBytes = candidates.reduce(0) { $0 + $1.memoryBytes }
        guard !candidates.isEmpty else { return "Nothing idle enough to quit right now." }
        let total = ByteCountFormatter.string(fromByteCount: Int64(candidatesBytes), countStyle: .memory)
        let names = candidates.prefix(3).map(\.name).joined(separator: ", ")
        let suffix = candidates.count > 3 ? "…" : ""
        return "\(candidates.count) idle app\(candidates.count == 1 ? "" : "s") using \(total): \(names)\(suffix)"
    }

    var body: some View {
        let currentCandidates = candidates
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                IconChip(systemName: "memorychip", size: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Free Up Memory").font(.system(size: 14, weight: .semibold))
                    Text(memorySubtitle)
                        .font(.callout)
                        .foregroundStyle(Palette.secondary)
                }
                Spacer()
            }

            Text("Spruce asks idle background apps to quit. It skips the active app and apps with visible windows. macOS manages available memory automatically.")
                .font(.callout)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let lastResult {
                Text(lastResult)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Palette.green)
            }

            HStack {
                Text(candidateSummary(currentCandidates))
                    .font(.callout)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(2)
                Spacer(minLength: 12)
                Button {
                    optimize()
                } label: {
                    if isOptimizing {
                        ProgressView().controlSize(.small).frame(width: 140)
                    } else {
                        Text("Quit Idle Apps").frame(minWidth: 140)
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(isOptimizing || currentCandidates.isEmpty)
            }
        }
        .padding(16)
        .sprucedCard()
    }

    private func optimize() {
        let toQuit = candidates
        guard !toQuit.isEmpty else { return }
        isOptimizing = true
        lastResult = nil
        let freed = MemoryReclaimScanner.quitAll(toQuit)
        let formatted = ByteCountFormatter.string(fromByteCount: Int64(freed), countStyle: .memory)
        Task {
            await processMonitor.refresh()
            lastResult = freed > 0 ? "Requested quit for apps using \(formatted)" : "No apps accepted the quit request"
            isOptimizing = false
        }
    }
}

private struct MaintenanceActionRow: View {
    @Environment(AppStore.self) private var store
    let action: MaintenanceAction

    private var isRunning: Bool { store.runningMaintenanceActions.contains(action) }

    private var resultText: String? {
        switch store.maintenanceResults[action] {
        case .success: "Done."
        case let .failure(message): message
        case .none: nil
        }
    }

    private var resultIsFailure: Bool {
        if case .failure = store.maintenanceResults[action] { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 16) {
            IconChip(systemName: action.symbolName, size: 32)

            VStack(alignment: .leading, spacing: 4) {
                Text(action.rawValue).font(.system(size: 14, weight: .semibold))
                Text(action.explanation)
                    .font(.callout)
                    .foregroundStyle(Palette.secondary)
                if let resultText {
                    Text(resultText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(resultIsFailure ? .red : Palette.green)
                }
            }
            Spacer()
            Button {
                store.runMaintenanceAction(action)
            } label: {
                if isRunning {
                    ProgressView().controlSize(.small).frame(width: 60)
                } else {
                    Text("Run").frame(width: 60)
                }
            }
            .disabled(isRunning)
            .buttonStyle(.bordered)
            .help(
                action.privilegedAction != nil && !store.privilegedHelper.isInstalled
                    ? "Install and approve the Spruce helper in Settings first."
                    : "Run \(action.rawValue)"
            )
        }
        .padding(16)
        .sprucedCard()
    }
}

#Preview {
    MaintenanceView()
        .environment(AppStore())
        .environment(SystemMonitor())
        .environment(ProcessMonitor())
        .frame(width: 900, height: 700)
        .preferredColorScheme(.dark)
}
