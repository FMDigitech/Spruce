import AppKit
import SwiftUI

struct MenuBarContentView: View {
    @Environment(AppStore.self) private var store
    let openMainWindow: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image("SpruceMenuBarIcon").resizable().frame(width: 22, height: 22)
                    .accessibilityHidden(true)
                Text("Spruce").font(.title3.weight(.semibold))
                Spacer()
                Button("Settings", systemImage: "gearshape") {
                    store.route = .settings
                    openMainWindow()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .tint(Palette.secondary)
                .help("Settings")
            }
            MenuResources(hasItems: store.hasReclaimableItems)
            Divider()
            MenuProcesses {
                store.showActivity()
                openMainWindow()
            }
            Divider()
            Button {
                store.route = .history
                openMainWindow()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                    Text(store.history.first?.applicationName ?? "No recent cleanup")
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let record = store.history.first {
                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").font(.caption)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Cleanup history")
            if store.smartCareScanProgress == 1 && !store.isRunningSmartCare {
                Button("Review Smart Care Results") {
                    store.showDashboard()
                    openMainWindow()
                }
                .buttonStyle(.borderless)
                .tint(Palette.purple)
            }
            MenuActions()
            Divider()
            HStack {
                Button("Open Spruce") {
                    store.showDashboard()
                    openMainWindow()
                }
                Spacer()
                Button("Quit Spruce") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .tint(Palette.purple)
        }
        .padding(16)
        .frame(width: 348)
        .fixedSize(horizontal: false, vertical: true)
        .monitorWhileVisible()
    }
}

private struct MenuResources: View {
    @Environment(SystemMonitor.self) private var monitor
    let hasItems: Bool

    var body: some View {
        let stats = monitor.stats
        VStack(spacing: 8) {
            HStack {
                Text("System health").font(.headline)
                Spacer()
                if let stats, monitor.hasCPUSample {
                    let score = stats.healthScore(hasItems: hasItems)
                    Text("\(score) · \(score >= 90 ? "Excellent" : score >= 70 ? "Good" : "Needs attention")")
                        .monospacedDigit()
                        .foregroundStyle(score >= 90 ? Palette.green : score >= 70 ? Palette.amber : .red)
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            resource("CPU", monitor.hasCPUSample ? stats?.cpuUsage : nil)
            resource("Memory", stats?.memoryUsedFraction)
            resource("Disk", stats?.diskUsedFraction)
        }
    }

    private func resource(_ label: String, _ reading: Double?) -> some View {
        let fraction = reading.map { max(0, min(1, $0)) }
        let value = fraction?.formatted(.percent.precision(.fractionLength(0))) ?? "—"
        return HStack(spacing: 10) {
            Text(label).frame(width: 58, alignment: .leading)
            ProgressView(value: fraction ?? 0)
                .progressViewStyle(.linear)
                .controlSize(.small)
                .tint((fraction ?? 0) > 0.9 ? Palette.amber : Palette.purple)
            Text(value).monospacedDigit().frame(width: 42, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

private struct MenuProcesses: View {
    @Environment(ProcessMonitor.self) private var monitor
    @State private var metric: ProcessMonitor.Metric = .memory
    @State private var quitError: String?
    let showActivity: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Top processes").font(.headline)
                Spacer()
                Picker("Sort processes", selection: $metric) {
                    ForEach(ProcessMonitor.Metric.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .fixedSize()
            }
            HStack {
                Text("Process")
                Spacer()
                Text("CPU").frame(width: 52, alignment: .trailing)
                Text("Memory").frame(width: 76, alignment: .trailing)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            let rows = monitor.ranked(by: metric).prefix(4)
            VStack(spacing: 0) {
                if rows.isEmpty {
                    Text("Reading processes…").foregroundStyle(.secondary)
                }
                ForEach(rows) { process in
                    HStack(spacing: 6) {
                        Button(action: showActivity) {
                            HStack(spacing: 8) {
                                if let url = process.bundleURL {
                                    AppIcon(url: url, size: 18)
                                } else {
                                    Image(systemName: "gearshape.2").foregroundStyle(.secondary)
                                        .frame(width: 18).accessibilityHidden(true)
                                }
                                Text(process.name).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                Text(monitor.hasCPUSample ? process.formattedCPU : "—")
                                    .frame(width: 52, alignment: .trailing)
                                Text(process.formattedMemory)
                                    .frame(width: 76, alignment: .trailing)
                            }
                            .monospacedDigit()
                            .frame(height: 26)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(process.name)
                        quitButton(for: process)
                    }
                }
            }
            .frame(height: 104)
            if let quitError {
                Text(quitError).font(.caption).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("View All Processes", action: showActivity)
                .buttonStyle(.borderless)
                .tint(Palette.purple)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Quit with a click, Force Quit from the context menu. Protected processes show a lock.
    private func quitButton(for process: ProcessSample) -> some View {
        let reason = ProcessTerminator.protectionReason(for: process)
        return Button { end(process, mode: .graceful) } label: {
            Image(systemName: reason == nil ? "xmark.circle.fill" : "lock.circle")
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(reason != nil)
        .help(reason ?? "Quit \(process.name)")
        .accessibilityLabel(reason == nil ? "Quit \(process.name)" : "\(process.name) is protected")
        .contextMenu {
            if reason == nil {
                Button("Force Quit \(process.name)", role: .destructive) { end(process, mode: .force) }
            }
        }
    }

    private func end(_ process: ProcessSample, mode: ProcessTerminationMode) {
        do {
            try ProcessTerminator.terminate(process, mode: mode)
            quitError = nil
            Task {
                try? await Task.sleep(for: .milliseconds(850))
                await monitor.refresh()
            }
        } catch {
            quitError = error.localizedDescription
        }
    }
}

private struct MenuActions: View {
    @Environment(AppStore.self) private var store
    @Environment(ProcessMonitor.self) private var monitor
    @State private var memoryResult: String?

    var body: some View {
        let scanning = store.isRunningSmartCare
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if scanning {
                    HStack(spacing: 8) {
                        Text("Scanning")
                        ProgressView(value: store.smartCareScanProgress)
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                            .accessibilityLabel("Smart Care")
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    Button(action: store.runSmartCare) {
                        Text("Quick Scan").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button {
                    let candidates = MemoryReclaimScanner.autoReclaimCandidates(processes: monitor.processes)
                    let reclaimed = MemoryReclaimScanner.quitAll(candidates)
                    memoryResult = reclaimed > 0
                        ? "Requested \(ByteCountFormatter.string(fromByteCount: Int64(reclaimed), countStyle: .memory)) back from idle apps."
                        : "No idle apps need to be closed right now."
                } label: {
                    Label("Free Up RAM", systemImage: "memorychip").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!monitor.hasCPUSample || monitor.processes.isEmpty)
            }
            if let memoryResult {
                Text(memoryResult).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear { memoryResult = nil }
    }
}
