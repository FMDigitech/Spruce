import SwiftUI

/// What a finished Smart Care scan found, reduced to the figures the results list shows.
private struct SmartCareFindings {
    var junkBytes: Int64 = 0
    var junkItemCount = 0
    var junkUncheckedBytes: Int64 = 0
    var trashBytes: Int64 = 0
    var duplicateBytes: Int64 = 0
    var duplicateGroupCount = 0

    @MainActor init(store: AppStore) {
        if let junk = store.junkScanResult {
            junkBytes = junk.selectedSize
            junkItemCount = junk.selectedItems.count
            junkUncheckedBytes = max(0, junk.totalFoundSize - junk.selectedSize)
            trashBytes = junk.trashSize
        }
        let groups = store.duplicateGroups.filter { $0.selectedCount > 0 }
        duplicateGroupCount = groups.count
        duplicateBytes = groups.reduce(0) { $0 + $1.reclaimableSize }
    }
}

struct DashboardView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cleanupBytes: Int64?
    @State private var findings: SmartCareFindings?

    var body: some View {
        let progress = store.smartCareScanProgress
        let scanning = store.isRunningSmartCare
        let complete = !scanning && progress == 1
        let revision = store.hasScannedJunk && store.hasScannedDuplicates ? store.cleanupRevision : nil
        GeometryReader { proxy in
            let compact = proxy.size.width < 600 || proxy.size.height < 548
            let inset: CGFloat = compact ? 28 : min(88, proxy.size.width * 0.09)
            let landscapeHeight = min(proxy.size.height * 0.46, proxy.size.width * 0.42)

            if complete {
                results(compact: compact, inset: inset, landscapeHeight: min(landscapeHeight, 112))
                    .frame(width: proxy.size.width, height: proxy.size.height)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: compact ? 12 : 16) {
                        Text(headline(progress: progress, scanning: scanning))
                            .font(.system(size: compact ? 30 : 40, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text(detail(progress: progress, scanning: scanning))
                            .font(.title3)
                            .foregroundStyle(Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 430, alignment: .leading)

                        if scanning {
                            VStack(alignment: .leading, spacing: 16) {
                                HStack(spacing: 12) {
                                    ProgressView(value: progress)
                                        .progressViewStyle(.linear)
                                        .accessibilityLabel("Smart Care")
                                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: progress)
                                    Text(progress.formatted(.percent)).monospacedDigit()
                                        .frame(width: 46, alignment: .trailing)
                                        .accessibilityHidden(true)
                                }
                                .frame(minHeight: 24)
                                scanSteps
                            }
                            .frame(maxWidth: 430)
                            .padding(.top, 4)
                        } else {
                            Button(action: store.runSmartCare) {
                                Label("Scan Now", systemImage: "magnifyingglass")
                                    .frame(minWidth: 122, minHeight: 28)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .accessibilityHint("Checks system junk, duplicates, storage, app updates and startup apps")
                            .padding(.top, 6)
                        }
                    }
                    .padding(.horizontal, inset)
                    .padding(.top, compact ? 20 : 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                    SpruceLandscape()
                        .frame(height: landscapeHeight)
                        .accessibilityHidden(true)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .task(id: revision) {
            cleanupBytes = nil
            findings = nil
            guard revision != nil else { return }
            let bytes = await store.smartCareReclaimableBytes()
            guard !Task.isCancelled else { return }
            cleanupBytes = bytes
            findings = SmartCareFindings(store: store)
        }
    }

    // MARK: - Scanning

    private var scanSteps: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(scanStepList, id: \.title) { step in
                HStack(spacing: 8) {
                    Group {
                        if step.done {
                            Image(systemName: "checkmark").foregroundStyle(Palette.green)
                        } else if step.active {
                            ProgressView().controlSize(.small).scaleEffect(0.6)
                        } else {
                            Image(systemName: "circle").foregroundStyle(Palette.tertiary)
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16, height: 16)
                    Text(step.title)
                        .font(.callout)
                        .foregroundStyle(step.done ? Palette.secondary : Color.primary)
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scan steps")
        .accessibilityValue(scanStepList.filter(\.done).map(\.title).formatted(.list(type: .and)) + " finished")
    }

    private var scanStepList: [(title: String, done: Bool, active: Bool)] {
        [
            ("System junk", store.hasScannedJunk, store.isScanningJunk),
            ("Duplicates", store.hasScannedDuplicates, store.isScanningDuplicates),
            ("Storage", store.hasScannedSpaceLens, store.isScanningSpaceLens),
            ("App updates", store.updates.hasScanned, store.updates.isScanning),
            ("Startup apps", store.hasScannedLoginItems, store.isScanningLoginItems)
        ]
    }

    private func headline(progress: Double, scanning: Bool) -> String {
        scanning ? "Scanning your Mac" : "Scan your Mac"
    }

    private func detail(progress: Double, scanning: Bool) -> String {
        guard scanning else {
            return "Find system junk and duplicates, check storage and app updates, and review startup apps."
        }
        var active: [String] = []
        if store.isScanningJunk { active.append("system junk") }
        if store.isScanningDuplicates { active.append("duplicates") }
        if store.isScanningSpaceLens { active.append("storage") }
        if store.updates.isScanning { active.append("app updates") }
        if store.isScanningLoginItems { active.append("startup apps") }
        return active.isEmpty ? "Finishing up…" : "Checking \(active.formatted(.list(type: .and)))…"
    }

    // MARK: - Results

    private func results(compact: Bool, inset: CGFloat, landscapeHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(resultHeadline)
                            .font(.system(size: compact ? 28 : 36, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text(resultDetail)
                            .font(.title3)
                            .foregroundStyle(Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 0) {
                        let rows = findingRows
                        ForEach(rows.indices, id: \.self) { index in
                            FindingRowView(row: rows[index])
                            if index < rows.count - 1 {
                                Divider().padding(.leading, 52)
                            }
                        }
                    }
                    .background(Palette.canvasRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line.opacity(0.6)))

                    HStack(spacing: 12) {
                        if let primary = primaryReview {
                            Button(action: primary.action) {
                                Text(primary.title).frame(minHeight: 28).padding(.horizontal, 8)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Button("Scan Again", systemImage: "arrow.clockwise", action: store.runSmartCare)
                            .buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, inset)
                .padding(.top, compact ? 24 : 40)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            SpruceLandscape()
                .frame(height: landscapeHeight)
                .accessibilityHidden(true)
        }
    }

    private var resultHeadline: String {
        guard let cleanupBytes else { return "Scan complete" }
        if cleanupBytes > 0 {
            return "\(ByteCountFormatter.string(fromByteCount: cleanupBytes, countStyle: .file)) can be cleaned"
        }
        return needsAttentionCount > 0 ? "A few things need a look" : "Your Mac looks good"
    }

    private var resultDetail: String {
        var parts: [String] = []
        if let cleanupBytes {
            parts.append(cleanupBytes > 0
                ? "Nothing is removed until you review it, and removed files go to the Trash."
                : "No files are selected for cleanup.")
        } else {
            parts.append("Calculating total size…")
        }
        return parts.joined(separator: " ")
    }

    private var needsAttentionCount: Int {
        findingRows.filter(\.attention).count
    }

    private var primaryReview: (title: String, action: () -> Void)? {
        if let findings, findings.junkBytes > 0 { return ("Review System Junk", store.showJunk) }
        if let findings, findings.duplicateGroupCount > 0 { return ("Review Duplicates", store.showDuplicates) }
        if !store.updates.apps.isEmpty { return ("Review Updates", store.showUpdates) }
        if store.unreviewedLoginCount > 0 { return ("Review Startup Apps", store.showOptimization) }
        return nil
    }

    private var findingRows: [FindingRow] {
        var rows: [FindingRow] = []
        let size = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

        if let findings {
            var junkDetail = findings.junkItemCount == 0
                ? "Nothing selected for removal"
                : "\(findings.junkItemCount) \(findings.junkItemCount == 1 ? "item" : "items") selected"
            if findings.junkUncheckedBytes > 0 { junkDetail += " · \(size(findings.junkUncheckedBytes)) more to review" }
            if findings.trashBytes > 0 { junkDetail += " · \(size(findings.trashBytes)) in Trash" }
            rows.append(FindingRow(
                symbol: "externaldrive", title: "System Junk",
                value: findings.junkBytes > 0 ? size(findings.junkBytes) : nil,
                detail: junkDetail, action: store.showJunk
            ))
            rows.append(FindingRow(
                symbol: "square.on.square", title: "Duplicates",
                value: findings.duplicateBytes > 0 ? size(findings.duplicateBytes) : nil,
                detail: findings.duplicateGroupCount == 0
                    ? "No duplicate files found"
                    : "\(findings.duplicateGroupCount) \(findings.duplicateGroupCount == 1 ? "group" : "groups") with extra copies",
                action: store.showDuplicates
            ))
        }

        if let volume = store.spaceLensResult, volume.volumeTotalSize > 0 {
            let used = Double(volume.volumeUsedSize) / Double(volume.volumeTotalSize)
            let low = Double(volume.volumeFreeSize) / Double(volume.volumeTotalSize) < 0.15
            var detail = "\(volume.formattedVolumeUsedSize) used of \(volume.formattedVolumeTotalSize)"
            if let biggest = volume.homeEntries.max(by: { $0.size < $1.size }), biggest.size > 0 {
                detail += " · Largest in Home: \(biggest.name) (\(biggest.formattedSize))"
            }
            rows.append(FindingRow(
                symbol: "chart.pie", title: low ? "Storage is almost full" : "Storage",
                value: "\(volume.formattedVolumeFreeSize) free", detail: detail,
                attention: low, fill: used, action: store.showSpaceLens
            ))
        }

        let updates = store.updates
        if updates.isBrewMissing {
            rows.append(FindingRow(
                symbol: "arrow.down.circle", title: "App Updates", value: nil,
                detail: "Homebrew isn't installed, so app updates can't be checked", action: store.showUpdates
            ))
        } else if updates.scanError != nil {
            rows.append(FindingRow(
                symbol: "arrow.down.circle", title: "App Updates", value: nil,
                detail: "Couldn't check for updates", attention: true, action: store.showUpdates
            ))
        } else {
            let names = updates.apps.prefix(3).map(\.name).formatted(.list(type: .and))
            rows.append(FindingRow(
                symbol: "arrow.down.circle", title: "App Updates",
                value: updates.apps.isEmpty ? nil : "\(updates.apps.count)",
                detail: updates.apps.isEmpty
                    ? "All Homebrew apps are up to date"
                    : (updates.apps.count > 3 ? "\(names) and \(updates.apps.count - 3) more" : names),
                attention: !updates.apps.isEmpty, action: store.showUpdates
            ))
        }

        let pending = store.unreviewedLoginCount
        rows.append(FindingRow(
            symbol: "person.crop.circle.badge.clock", title: "Startup Apps",
            value: pending > 0 ? "\(pending)" : nil,
            detail: pending == 0
                ? "Every startup app has been reviewed"
                : (pending == 1 ? "1 startup app needs review" : "\(pending) startup apps need review"),
            attention: pending > 0, action: store.showOptimization
        ))
        return rows
    }
}

private struct FindingRow {
    let symbol: String
    let title: String
    let value: String?
    let detail: String
    var attention = false
    /// 0...1 share of a disk that is used; draws a thin bar under the detail.
    var fill: Double?
    let action: () -> Void
}

private struct FindingRowView: View {
    let row: FindingRow
    @State private var hovering = false

    var body: some View {
        Button(action: row.action) {
            HStack(spacing: 12) {
                Image(systemName: row.symbol)
                    .font(.system(size: 16))
                    .foregroundStyle(row.attention ? Palette.amber : Palette.secondary)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title).font(.system(size: 14, weight: .medium))
                    Text(row.detail)
                        .font(.callout)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let fill = row.fill {
                        ProgressView(value: min(max(fill, 0), 1))
                            .progressViewStyle(.linear)
                            .tint(row.attention ? Palette.amber : Palette.purple)
                            .frame(maxWidth: 240)
                            .padding(.top, 4)
                            .accessibilityHidden(true)
                    }
                }
                Spacer(minLength: 12)
                if let value = row.value {
                    Text(value)
                        .font(.system(size: 14, weight: .medium))
                        .monospacedDigit()
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.tertiary)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Color.primary.opacity(0.04) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(row.title)")
    }
}

/// Each silhouette is constructed once in a shared coordinate space. Resizing
/// scales the paths without regenerating the tree line or running a drawing loop.
private struct SpruceLandscape: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 900, y: size.height / 320)
            let dark = scheme == .dark
            let ink = dark ? Color(red: 0.61, green: 0.53, blue: 0.92) : Palette.purple
            context.fill(Self.ridge, with: .color(ink.opacity(dark ? 0.16 : 0.10)))
            context.fill(Self.far, with: .color(ink.opacity(dark ? 0.21 : 0.16)))
            context.fill(Self.middle, with: .color(ink.opacity(dark ? 0.34 : 0.30)))
            context.fill(Self.near, with: .color(dark ? Color(red: 0.19, green: 0.16, blue: 0.33) : ink.opacity(0.82)))
        }
    }

    private static let ridge = Path { path in
        path.move(to: CGPoint(x: 0, y: 145))
        for point: CGPoint in [
            .init(x: 124, y: 89), .init(x: 156, y: 108), .init(x: 190, y: 101),
            .init(x: 286, y: 148), .init(x: 450, y: 69), .init(x: 481, y: 73),
            .init(x: 554, y: 30), .init(x: 643, y: 92), .init(x: 668, y: 88),
            .init(x: 789, y: 164), .init(x: 900, y: 108), .init(x: 900, y: 320),
            .init(x: 0, y: 320)
        ] { path.addLine(to: point) }
        path.closeSubpath()
    }

    private static let far = forest(step: 5, height: 24) { x in
        178 + 32 * sin((x - 154) / 118) + 8 * sin(x / 39)
    }
    private static let middle = forest(step: 11, height: 66) { x in
        229 + 35 * sin((x - 326) / 114) + 10 * sin(x / 57)
    }
    private static let near = forest(step: 26, height: 148) { x in
        291 + 51 * sin((x - 74) / 149)
    }

    private static func forest(step: CGFloat, height: CGFloat, baseline: (CGFloat) -> CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 320))
        for x in stride(from: CGFloat.zero, through: 900 + step, by: step) {
            let y = baseline(x)
            let h = height * (0.72 + 0.25 * sin(x * 1.27) + 0.16 * sin(x * 0.38))
            let w = h * 0.19
            path.addLine(to: CGPoint(x: x - w, y: y))
            for side: CGFloat in [-1, 1] {
                for tier in 0..<5 {
                    let t = CGFloat(side < 0 ? 5 - tier : tier + 1) / 5
                    let outer = CGPoint(x: x + side * w * t, y: y - h * (1 - t))
                    let inner = CGPoint(x: x + side * w * (t - 0.2) * 0.54, y: y - h * (1.24 - t))
                    path.addLine(to: side < 0 ? outer : inner)
                    path.addLine(to: side < 0 ? inner : outer)
                }
            }
        }
        path.addLine(to: CGPoint(x: 900, y: 320))
        path.closeSubpath()
        return path
    }
}
