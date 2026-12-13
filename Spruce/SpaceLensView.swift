import AppKit
import SwiftUI

struct SpaceLensView: View {
    @Environment(AppStore.self) private var store

    private static let categoryColors: [Color] = [
        Palette.purple, .teal, .indigo,
        .mint, .brown, .gray
    ]

    var body: some View {
        VStack(spacing: 0) {
            if store.isScanningSpaceLens && store.spaceLensResult == nil {
                ToolStateView(
                    title: "Mapping your storage",
                    message: "Measuring folders and files to show where your space is going.",
                    systemImage: "chart.pie.fill",
                    isLoading: true
                )
            } else if let result = store.spaceLensResult {
                if let level = store.spaceLensTrail.last {
                    levelView(level)
                } else {
                    resultsView(result)
                }
            } else {
                ToolStateView(
                    title: "See what fills your disk",
                    message: "Run Smart Care to build a visual breakdown of your home folder.",
                    systemImage: "chart.pie.fill"
                )
            }
        }
    }

    private func resultsView(_ result: SpaceLensResult) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                storageInsight(result)
                storageDistribution(result)
                largestItems(result)
                quickWin
            }
            .frame(maxWidth: 860)
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
    }

    private func storageInsight(_ result: SpaceLensResult) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 28) {
                storageRings(result, diameter: 176)
                insightCopy(result)
            }

            VStack(alignment: .leading, spacing: 20) {
                storageRings(result, diameter: 152)
                    .frame(maxWidth: .infinity)
                insightCopy(result)
            }
        }
        .padding(24)
        .sprucedCard()
    }

    private func storageRings(_ result: SpaceLensResult, diameter: CGFloat) -> some View {
        let total = result.homeTotalSize
        return ZStack {
            ForEach(Array(result.homeEntries.prefix(3).enumerated()), id: \.element.id) { index, entry in
                let fraction = total > 0 ? Double(entry.size) / Double(total) : 0
                let ringDiameter = diameter - CGFloat(index * 36)

                Circle()
                    .stroke(Palette.purpleSoft.opacity(0.72), lineWidth: 12)
                    .frame(width: ringDiameter, height: ringDiameter)

                Circle()
                    .trim(from: 0, to: min(1, max(0, fraction)))
                    .stroke(
                        Self.categoryColors[index % Self.categoryColors.count],
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )
                    .frame(width: ringDiameter, height: ringDiameter)
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Largest folders")
        .accessibilityValue(result.homeEntries.prefix(3).map { "\($0.name), \($0.formattedSize)" }.joined(separator: ", "))
    }

    private func insightCopy(_ result: SpaceLensResult) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(storageInsightTitle(result))
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Review the largest folders first to understand where space can be reclaimed.")
                    .font(.body)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().opacity(0.65)

            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(result.formattedVolumeUsedSize)
                    .font(.system(size: 29, weight: .semibold).monospacedDigit())
                Text("used")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Palette.secondary)
                Spacer(minLength: 12)
                Button {
                    store.scanSpaceLens()
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(store.isScanningSpaceLens)
            }

            Text("of \(result.formattedVolumeTotalSize) · \(result.formattedVolumeFreeSize) free")
                .font(.callout)
                .foregroundStyle(Palette.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func storageDistribution(_ result: SpaceLensResult) -> some View {
        let total = result.homeTotalSize
        return VStack(alignment: .leading, spacing: 16) {
            Text("Where your storage is used")
                .font(.system(size: 16, weight: .semibold))

            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(Array(result.homeEntries.prefix(6).enumerated()), id: \.element.id) { index, entry in
                        let fraction = total > 0 ? Double(entry.size) / Double(total) : 0
                        Rectangle()
                            .fill(Self.categoryColors[index % Self.categoryColors.count])
                            .frame(width: proxy.size.width * min(1, max(0, fraction)))
                    }
                }
            }
            .frame(height: 12)
            .background(Palette.line)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            VStack(spacing: 0) {
                ForEach(Array(result.homeEntries.prefix(6).enumerated()), id: \.element.id) { index, entry in
                    storageRow(entry, index: index, total: total)
                    if entry.id != result.homeEntries.prefix(6).last?.id {
                        Divider().opacity(0.52)
                    }
                }
            }
        }
        .padding(16)
        .sprucedCard()
    }

    private func storageRow(_ entry: SpaceLensEntry, index: Int, total: Int64) -> some View {
        let fraction = total > 0 ? Double(entry.size) / Double(total) : 0

        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Self.categoryColors[index % Self.categoryColors.count])
                .frame(width: 10, height: 10)

            Text(entry.name)
                .font(.body.weight(.medium))
                .lineLimit(1)
            Spacer()
            Text(entry.formattedSize)
                .font(.callout.weight(.medium).monospacedDigit())
                .foregroundStyle(Palette.secondary)
            Text(fraction, format: .percent.precision(.fractionLength(0)))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Palette.tertiary)
                .frame(width: 36, alignment: .trailing)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([entry.url])
            } label: {
                Image(systemName: "arrow.forward.circle")
                    .foregroundStyle(Palette.purple)
            }
            .buttonStyle(.plain)
            .help("Show \(entry.name) in Finder")
            .accessibilityLabel("Show \(entry.name) in Finder")
        }
        .padding(.vertical, 8)
    }

    private func largestItems(_ result: SpaceLensResult) -> some View {
        let entries = Array(result.homeEntries.prefix(25))
        let total = result.homeTotalSize
        return VStack(alignment: .leading, spacing: 16) {
            Text("Browse your home folder")
                .font(.system(size: 16, weight: .semibold))

            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    browserRow(entry, index: index, total: total)
                    if entry.id != entries.last?.id {
                        Divider().opacity(0.52)
                    }
                }
            }
        }
        .padding(16)
        .sprucedCard()
    }

    // MARK: Drill-down

    private func levelView(_ level: SpaceLensLevel) -> some View {
        let total = level.totalSize
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                breadcrumb

                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .lastTextBaseline, spacing: 8) {
                        Text(level.folder.name)
                            .font(.system(size: 20, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 12)
                        if !level.isLoading {
                            Text(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))
                                .font(.system(size: 20, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Palette.secondary)
                        }
                    }

                    if level.isLoading {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Measuring \(level.folder.name)…")
                                .font(.callout)
                                .foregroundStyle(Palette.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 120)
                    } else if level.children.isEmpty {
                        Text("Nothing here takes up space, or Spruce can't read this folder.")
                            .font(.callout)
                            .foregroundStyle(Palette.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(level.children.enumerated()), id: \.element.id) { index, entry in
                                browserRow(entry, index: index, total: total)
                                if entry.id != level.children.last?.id {
                                    Divider().opacity(0.52)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .sprucedCard()
            }
            .frame(maxWidth: 860)
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
    }

    private var breadcrumb: some View {
        let trail = store.spaceLensTrail
        return HStack(spacing: 8) {
            Button {
                store.navigateSpaceLens(to: trail.dropLast().last)
            } label: {
                Label("Back", systemImage: "chevron.left")
            }
            .buttonStyle(.bordered)
            .help("Back to \(trail.dropLast().last?.folder.name ?? "Home")")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button("Home") { store.navigateSpaceLens(to: nil) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.purple)
                    ForEach(trail) { level in
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Palette.tertiary)
                        if level.id == trail.last?.id {
                            Text(level.folder.name).fontWeight(.semibold).lineLimit(1)
                        } else {
                            Button(level.folder.name) { store.navigateSpaceLens(to: level) }
                                .buttonStyle(.plain)
                                .foregroundStyle(Palette.purple)
                                .lineLimit(1)
                        }
                    }
                }
                .font(.callout)
            }
        }
    }

    /// A row that opens folders in place and offers Finder for everything.
    private func browserRow(_ entry: SpaceLensEntry, index: Int, total: Int64) -> some View {
        let fraction = total > 0 ? Double(entry.size) / Double(total) : 0
        let tint = Self.categoryColors[index % Self.categoryColors.count]

        return HStack(spacing: 12) {
            Button {
                store.openSpaceLensFolder(entry)
            } label: {
                HStack(spacing: 12) {
                    IconChip(
                        systemName: entry.isDirectory ? "folder.fill" : "doc.fill",
                        tint: tint,
                        size: 32,
                        iconSize: 15
                    )
                    Text(entry.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Spacer()
                    Text(entry.formattedSize)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Palette.tertiary)
                        .frame(width: 36, alignment: .trailing)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.tertiary)
                        .opacity(entry.isDirectory ? 1 : 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!entry.isDirectory)
            .accessibilityLabel("\(entry.name), \(entry.formattedSize)")
            .accessibilityHint(entry.isDirectory ? "Opens the folder" : "")

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([entry.url])
            } label: {
                Image(systemName: "arrow.forward.circle")
                    .foregroundStyle(Palette.purple)
            }
            .buttonStyle(.plain)
            .help("Show \(entry.name) in Finder")
            .accessibilityLabel("Show \(entry.name) in Finder")
        }
        .padding(.vertical, 8)
    }

    private var quickWin: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                quickWinCopy
                Spacer(minLength: 18)
                Button("Open Applications") { store.goHome() }
                    .buttonStyle(.bordered)
            }

            VStack(alignment: .leading, spacing: 16) {
                quickWinCopy
                Button("Open Applications") { store.goHome() }
                    .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(Palette.purpleSoft.opacity(0.62), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Palette.purple.opacity(0.18), lineWidth: 1))
    }

    private var quickWinCopy: some View {
        HStack(spacing: 12) {
            IconChip(systemName: "lightbulb.fill", tint: Palette.purple, size: 36, iconSize: 17)
            VStack(alignment: .leading, spacing: 4) {
                Text("Unused applications").font(.body.weight(.semibold))
                Text("Review applications you no longer use.")
                    .font(.callout)
                    .foregroundStyle(Palette.secondary)
            }
        }
    }

    private func storageInsightTitle(_ result: SpaceLensResult) -> String {
        let names = result.homeEntries.prefix(2).map(\.name)
        switch names.count {
        case 2: return "\(names[0]) and \(names[1]) use the most space"
        case 1: return "\(names[0]) uses the most space"
        default: return "Storage overview"
        }
    }
}

#Preview {
    SpaceLensView()
        .environment(AppStore())
        .frame(width: 900, height: 700)
        .preferredColorScheme(.dark)
}
