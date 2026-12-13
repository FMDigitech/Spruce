import AppKit
import SwiftUI

struct DuplicatesView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            if store.isScanningDuplicates && store.duplicateGroups.isEmpty {
                ToolStateView(
                    title: "Finding duplicate files",
                    message: "Comparing Downloads, Documents, Desktop, and Pictures without uploading anything.",
                    systemImage: "square.on.square",
                    isLoading: true
                )
            } else if store.duplicateGroups.isEmpty {
                ToolStateView(
                    title: "No duplicates found",
                    message: "Downloads, Documents, Desktop, and Pictures contain no identical files.",
                    systemImage: "checkmark.shield.fill",
                    tint: Palette.green
                )
            } else {
                let totals = store.duplicateGroups.reduce(into: (files: 0, selected: 0, bytes: Int64(0))) { summary, group in
                    let count = group.selectedCount
                    summary.files += group.files.count
                    summary.selected += count
                    summary.bytes += group.unitSize * Int64(count)
                }
                ScrollView {
                    ResponsiveMetricHeader {
                        SpruceGauge(
                            value: totals.files == 0 ? 0 : Double(totals.selected) / Double(totals.files),
                            lineWidth: 10,
                            diameter: 96
                        ) {
                            Text(ByteCountFormatter.string(fromByteCount: totals.bytes, countStyle: .file))
                                .font(.callout.weight(.semibold))
                                .multilineTextAlignment(.center)
                        }
                    } content: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.duplicateGroups.count == 1 ? "1 duplicate set found" : "\(store.duplicateGroups.count) duplicate sets found")
                                .font(.title2.weight(.semibold))
                            Text("Pick the copy to keep in each set (the oldest by default). At least one copy of every set always stays. Nothing is removed until you choose \"Move to Trash\".")
                                .foregroundStyle(Palette.secondary)
                        }
                    } action: {
                        Button {
                            store.scanDuplicates()
                        } label: {
                            Label("Rescan", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .disabled(store.isScanningDuplicates)
                    }
                    .padding(.top, 24)
                    .padding(.bottom, 16)
                    .padding(.horizontal, 24)
                    LazyVStack(spacing: 16) {
                        ForEach(store.duplicateGroups) { group in
                            DuplicateGroupCard(group: group)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }

                BottomActionBar {
                    Label("Recoverable until Trash is emptied", systemImage: "shield.checkered")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Palette.secondary)
                } trailing: {
                    Button {
                        store.removeSelectedDuplicates()
                    } label: {
                        if store.isRemovingDuplicates {
                            ProgressView().controlSize(.small).frame(width: 220)
                        } else {
                            Text("Move \(totals.selected) \(totals.selected == 1 ? "file" : "files") (\(ByteCountFormatter.string(fromByteCount: totals.bytes, countStyle: .file))) to Trash")
                                .frame(minWidth: 220)
                        }
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(totals.selected == 0 || store.isRemovingDuplicates)
                }
            }
        }
    }
}

private struct DuplicateGroupCard: View {
    @Environment(AppStore.self) private var store
    let group: DuplicateGroup

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                IconChip(systemName: "doc.on.doc")
                Text("\(group.files.count) copies · \(group.formattedUnitSize) each")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("\(group.formattedReclaimableSize) reclaimable")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(16)

            LazyVStack(spacing: 0) {
                ForEach(group.files) { file in
                    DuplicateFileRow(file: file, group: group)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .sprucedCard()
    }
}

private struct DuplicateFileRow: View {
    @Environment(AppStore.self) private var store
    let file: DuplicateFile
    let group: DuplicateGroup

    /// True for the only copy left unselected: it cannot be ticked for removal.
    private var isLastKeptCopy: Bool {
        !file.isSelected && group.files.lazy.filter { !$0.isSelected }.count == 1
    }

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(
                get: { file.isSelected },
                set: { store.updateDuplicateFile(file, in: group, selected: $0) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(isLastKeptCopy)
            .help(isLastKeptCopy ? "At least one copy is always kept. Choose \"Keep this copy\" on another one to switch." : "Move this copy to the Trash")
            .accessibilityLabel("Select \(file.url.lastPathComponent) for removal")

            VStack(alignment: .leading, spacing: 4) {
                Text(file.url.lastPathComponent)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(file.url.deletingLastPathComponent().path(percentEncoded: false))
                    .font(.subheadline.monospaced())
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if file.isSelected {
                Button("Keep this copy") { store.keepDuplicate(file, in: group) }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
                    .foregroundStyle(Palette.purple)
            } else {
                Label("Kept", systemImage: "checkmark.shield.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.green)
            }
            if let date = file.modificationDate {
                Text(date.formatted(date: .abbreviated, time: .omitted))
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 90, alignment: .trailing)
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Palette.secondary)
            }
            .buttonStyle(.plain)
            .help("Show in Finder")
            .accessibilityLabel("Show \(file.url.lastPathComponent) in Finder")
            Menu {
                Button("Don't Suggest This Folder Again") { store.exclude(file.url.deletingLastPathComponent()) }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(Palette.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")
            .accessibilityLabel("More actions for \(file.url.lastPathComponent)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Palette.purpleSoft.opacity(0.32), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.vertical, 2)
    }
}

#Preview {
    DuplicatesView()
        .environment(AppStore())
        .frame(width: 900, height: 700)
        .preferredColorScheme(.dark)
}
