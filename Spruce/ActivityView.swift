import SwiftUI

struct ActivityView: View {
    @Environment(SystemMonitor.self) private var systemMonitor
    @Environment(ProcessMonitor.self) private var processMonitor

    @State private var sortKey: ProcessMonitor.Metric = .memory
    @State private var pendingTermination: ProcessSample?
    @State private var terminationError: String?

    private var stats: SystemStats? { systemMonitor.stats }
    private var peakUsage: Double {
        max(stats?.cpuUsage ?? 0, stats?.memoryUsedFraction ?? 0, stats?.diskUsedFraction ?? 0)
    }

    private var healthTint: Color {
        if peakUsage > 0.9 { return .red }
        if peakUsage > 0.75 { return Palette.amber }
        return Palette.green
    }

    private var healthTitle: String {
        if peakUsage > 0.9 { return "High resource usage" }
        if peakUsage > 0.75 { return "Elevated resource usage" }
        return "Normal resource usage"
    }

    private var healthDetail: String {
        if peakUsage > 0.9 { return "A process may need your attention." }
        if peakUsage > 0.75 { return "Review CPU, memory and disk usage below" }
        return "CPU, memory and disk usage are at or below 75%"
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if stats != nil {
                        healthSummary
                        resourceOverview
                    } else {
                        ProgressView("Reading system activity…").frame(maxWidth: .infinity)
                    }
                    processSection
                }
                .frame(maxWidth: 900)
                .padding(.horizontal, 24)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
        }
        .monitorWhileVisible()
        .confirmationDialog(
            "End \(pendingTermination?.name ?? "process")?",
            isPresented: Binding(
                get: { pendingTermination != nil },
                set: { if !$0 { pendingTermination = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Quit Process", role: .destructive) {
                terminatePendingProcess(mode: .graceful)
            }
            Button("Force Quit", role: .destructive) {
                terminatePendingProcess(mode: .force)
            }
            Button("Cancel", role: .cancel) { pendingTermination = nil }
        } message: {
            Text("Quit lets the process close safely. Force Quit stops it immediately and may discard unsaved work. Some background services may restart automatically.")
        }
        .alert(
            "Couldn't end process",
            isPresented: Binding(
                get: { terminationError != nil },
                set: { if !$0 { terminationError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { terminationError = nil }
        } message: {
            Text(terminationError ?? "")
        }
    }

    private var healthSummary: some View {
        HStack(spacing: 16) {
            Image(systemName: peakUsage > 0.75 ? "exclamationmark.triangle" : "checkmark.circle")
                .font(.title)
                .foregroundStyle(healthTint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(healthTitle)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                Text(healthDetail)
                    .font(.body)
                    .foregroundStyle(Palette.secondary)
            }

            Spacer(minLength: 12)
            StatusLabel(
                title: peakUsage > 0.75 ? "Review" : "Normal",
                systemImage: peakUsage > 0.75 ? "waveform.path.ecg" : "checkmark.circle.fill",
                tint: healthTint
            )
        }
        .padding(16)
        .sprucedCard()
    }

    private var resourceOverview: some View {
        VStack(spacing: 0) {
            ActivityMetricRow(
                title: "CPU",
                value: stats?.cpuUsage ?? 0,
                valueText: "\(Int((stats?.cpuUsage ?? 0) * 100))%",
                detail: "across all cores",
                systemImage: "cpu"
            )
            Divider().opacity(0.58)
            ActivityMetricRow(
                title: "Memory",
                value: stats?.memoryUsedFraction ?? 0,
                valueText: "\(Int((stats?.memoryUsedFraction ?? 0) * 100))%",
                detail: "\(stats?.formattedMemoryUsed ?? "—") of \(stats?.formattedMemoryTotal ?? "—")",
                systemImage: "memorychip"
            )
            Divider().opacity(0.58)
            ActivityMetricRow(
                title: "Disk",
                value: stats?.diskUsedFraction ?? 0,
                valueText: "\(Int((stats?.diskUsedFraction ?? 0) * 100))%",
                detail: "\(stats?.formattedDiskFree ?? "—") free of \(stats?.formattedDiskTotal ?? "—")",
                systemImage: "internaldrive"
            )
        }
        .padding(.horizontal, 16)
        .sprucedCard()
    }

    private var processSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    processTitle
                    Spacer()
                    sortPicker
                }

                VStack(alignment: .leading, spacing: 8) {
                    processTitle
                    sortPicker
                }
            }

            if processMonitor.processes.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading processes…")
                        .font(.body)
                        .foregroundStyle(Palette.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .sprucedCard()
            } else {
                let top = processMonitor.ranked(by: sortKey).prefix(40)
                LazyVStack(spacing: 0) {
                    ForEach(top) { process in
                        ProcessRow(
                            process: process,
                            emphasis: sortKey,
                            onRequestTermination: { pendingTermination = process }
                        )
                        if process.id != top.last?.id {
                            Divider().padding(.leading, 48).opacity(0.52)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .sprucedCard()
            }
        }
    }

    private var processTitle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Top processes")
                .font(.system(size: 16, weight: .semibold))
            Text("Up to 40 processes, highest usage first")
                .font(.callout)
                .foregroundStyle(Palette.secondary)
        }
    }

    private var sortPicker: some View {
        Picker("Sort by", selection: $sortKey) {
            ForEach(ProcessMonitor.Metric.allCases) { key in
                Text(key.rawValue).tag(key)
            }
        }
        .pickerStyle(.menu)
        .frame(width: 138)
    }

    private func terminatePendingProcess(mode: ProcessTerminationMode) {
        guard let process = pendingTermination else { return }
        pendingTermination = nil

        do {
            try ProcessTerminator.terminate(process, mode: mode)
            Task {
                try? await Task.sleep(for: .milliseconds(850))
                await processMonitor.refresh()
            }
        } catch {
            terminationError = error.localizedDescription
        }
    }
}

private struct ActivityMetricRow: View {
    let title: String
    let value: Double
    let valueText: String
    let detail: String
    let systemImage: String

    private var tint: Color {
        if value > 0.9 { return .red }
        if value > 0.75 { return Palette.amber }
        return Palette.purple
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { metricContent }
            VStack(alignment: .leading, spacing: 12) { metricContent }
        }
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var metricContent: some View {
        HStack(spacing: 12) {
            IconChip(systemName: systemImage, tint: tint, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title).font(.body.weight(.semibold))
                    Text(value > 0.75 ? "Elevated" : "Good")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(value > 0.75 ? Palette.amber : Palette.green)
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
        }
        .frame(minWidth: 208, alignment: .leading)

        ProgressView(value: min(1, max(0, value)))
            .progressViewStyle(.linear)
            .tint(tint)
            .frame(maxWidth: .infinity)

        Text(valueText)
            .font(.system(size: 18, weight: .semibold).monospacedDigit())
            .foregroundStyle(Palette.ink)
            .frame(minWidth: 56, alignment: .trailing)
    }
}

private struct ProcessRow: View {
    let process: ProcessSample
    let emphasis: ProcessMonitor.Metric
    let onRequestTermination: () -> Void

    private var resourceName: String { emphasis == .memory ? "RAM" : "CPU" }
    private var resourceValue: String { emphasis == .memory ? process.formattedMemory : process.formattedCPU }

    var body: some View {
        HStack(spacing: 12) {
            if let bundleURL = process.bundleURL {
                AppIcon(url: bundleURL, size: 30)
            } else {
                IconChip(systemName: "app.dashed", size: 30, iconSize: 14)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(process.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text("PID \(String(process.pid))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Palette.tertiary)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 2) {
                Text(resourceValue)
                    .font(.body.weight(.semibold).monospacedDigit())
                Text(resourceName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.secondary)
            }

            processAction
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 12)
    }

    private var processAction: some View {
        let protectionReason = ProcessTerminator.protectionReason(for: process)

        return Button(action: onRequestTermination) {
            Image(systemName: protectionReason == nil ? "stop.circle" : "lock.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(protectionReason == nil ? Palette.amber : Palette.tertiary)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.055), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(protectionReason != nil)
        .help(protectionReason ?? "Quit or force quit \(process.name)")
        .accessibilityLabel(protectionReason == nil ? "End \(process.name)" : "\(process.name) is protected")
        .accessibilityHint(protectionReason ?? "Shows Quit and Force Quit options")
    }
}

#Preview {
    ActivityView()
        .environment(SystemMonitor())
        .environment(ProcessMonitor())
        .frame(width: 900, height: 700)
        .preferredColorScheme(.dark)
}
