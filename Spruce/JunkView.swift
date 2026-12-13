import AppKit
import SwiftUI

struct JunkView: View {
    @Environment(AppStore.self) private var store
    @Environment(PrivilegedHelperManager.self) private var privilegedHelper
    @State private var expandedCategories: Set<JunkCategory> = Set(JunkCategory.allCases)
    @State private var isConfirmingEmptyTrash = false

    var body: some View {
        VStack(spacing: 0) {
            if store.isScanningJunk && store.junkScanResult == nil {
                ToolStateView(
                    title: "Scanning for system junk",
                    message: "Checking caches, logs, temporary files, and other safe-to-remove data.",
                    systemImage: "externaldrive",
                    isLoading: true
                )
            } else if let result = store.junkScanResult {
                content(for: result)
            } else {
                ToolStateView(
                    title: "Ready for a Smart Care scan",
                    message: "Run Smart Care to find safe, reclaimable files across your Mac.",
                    systemImage: "externaldrive"
                )
            }
        }
    }

    @ViewBuilder
    private func content(for result: JunkScanResult) -> some View {
        let count = result.items.lazy.filter(\.isSelected).count
        let itemsByCategory = Dictionary(grouping: result.items, by: \.category)
        let presentCategories = JunkCategory.allCases.filter { itemsByCategory[$0] != nil }

        VStack(spacing: 0) {
            ScrollView {
                ResponsiveMetricHeader {
                    SpruceGauge(
                        value: result.items.isEmpty ? 0 : Double(count) / Double(result.items.count),
                        lineWidth: 10,
                        diameter: 96
                    ) {
                        Text(result.formattedTotalFoundSize)
                            .font(.callout.weight(.semibold))
                            .multilineTextAlignment(.center)
                    }
                } content: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Clean up junk files")
                            .font(.title2.weight(.semibold))
                        Text("Nothing is removed until you choose \"Move to Trash\".")
                            .foregroundStyle(Palette.secondary)
                    }
                } action: {
                    Button {
                        store.scanJunk()
                    } label: {
                        Label("Rescan", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isScanningJunk)
                }
                .padding(.top, 24)
                .padding(.bottom, 8)
                .padding(.horizontal, 24)

                if result.trashSize > 0 {
                    HStack(spacing: 16) {
                        IconChip(systemName: "trash", tint: Palette.amber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Trash").font(.system(size: 14, weight: .semibold))
                            Text("\(result.formattedTrashSize) waiting to be permanently deleted")
                                .font(.callout)
                                .foregroundStyle(Palette.secondary)
                        }
                        Spacer()
                        Button("Empty Trash", role: .destructive) { isConfirmingEmptyTrash = true }
                    }
                    .padding(16)
                    .sprucedCard()
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                }

                if presentCategories.isEmpty {
                    ToolStateView(
                        title: "No system junk found",
                        message: "There isn't any reclaimable system junk right now.",
                        systemImage: "checkmark.shield.fill",
                        tint: Palette.green
                    )
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(presentCategories) { category in
                            JunkCategorySection(
                                category: category,
                                items: itemsByCategory[category] ?? [],
                                isExpanded: expandedCategories.contains(category),
                                toggleExpanded: {
                                    if expandedCategories.contains(category) {
                                        expandedCategories.remove(category)
                                    } else {
                                        expandedCategories.insert(category)
                                    }
                                },
                                onToggleCategory: { category, selected in
                                    store.updateJunkCategory(category, selected: selected, helperAvailable: privilegedHelper.isInstalled)
                                },
                                onToggleItem: { item, selected in
                                    store.updateJunkItem(item, selected: selected, helperAvailable: privilegedHelper.isInstalled)
                                },
                                isHelperAvailable: privilegedHelper.isInstalled
                            )
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }
            }

            if !presentCategories.isEmpty {
                BottomActionBar {
                    Label("Recoverable until Trash is emptied", systemImage: "shield.checkered")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Palette.secondary)
                } trailing: {
                    Button {
                        store.removeSelectedJunk()
                    } label: {
                        if store.isRemovingJunk {
                            ProgressView().controlSize(.small).frame(width: 170)
                        } else {
                            Text(count == 1 ? "Move 1 item to Trash" : "Move \(count) items to Trash")
                                .frame(minWidth: 170)
                        }
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(count == 0 || store.isRemovingJunk)
                }
            }
        }
        .confirmationDialog(
            "Permanently empty the Trash?",
            isPresented: $isConfirmingEmptyTrash,
            titleVisibility: .visible
        ) {
            Button("Empty Trash", role: .destructive) { store.emptyTrash() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
    }
}

private struct JunkCategorySection: View {
    let category: JunkCategory
    let items: [JunkItem]
    let isExpanded: Bool
    let toggleExpanded: () -> Void
    let onToggleCategory: (JunkCategory, Bool) -> Void
    let onToggleItem: (JunkItem, Bool) -> Void
    var isHelperAvailable: Bool = false

    private var selectedCount: Int { items.lazy.filter(\.isSelected).count }
    private var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
    private var allSelectableSelected: Bool {
        let selectable = items.filter { !$0.isProtected || isHelperAvailable }
        return !selectable.isEmpty && selectable.allSatisfy(\.isSelected)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { allSelectableSelected },
                    set: { onToggleCategory(category, $0) }
                ))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(items.allSatisfy { $0.isProtected && !isHelperAvailable })
                .accessibilityLabel("Select all in \(category.rawValue)")

                IconChip(systemName: category.symbolName)

                VStack(alignment: .leading, spacing: 2) {
                    Text(category.rawValue).font(.headline)
                    Text(category.explanation).font(.callout).foregroundStyle(Palette.secondary)
                }

                Spacer()
                Text("\(selectedCount)/\(items.count)")
                    .font(.callout.weight(.medium).monospacedDigit())
                    .foregroundStyle(Palette.tertiary)
                Text(ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file))
                    .font(.body.weight(.medium).monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 76, alignment: .trailing)
                Button(action: toggleExpanded) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Collapse" : "Expand")
            }
            .padding(16)
            .contentShape(Rectangle())
            .onTapGesture(perform: toggleExpanded)

            if isExpanded {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        JunkItemRow(item: item, onToggle: { onToggleItem(item, $0) }, isHelperAvailable: isHelperAvailable)
                    }
                }
                .background(Palette.purpleSoft.opacity(0.42), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }

            Divider().padding(.horizontal, 12)
        }
    }
}

private struct JunkItemRow: View {
    @Environment(AppStore.self) private var store
    let item: JunkItem
    let onToggle: (Bool) -> Void
    var isHelperAvailable: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { item.isSelected }, set: onToggle))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(item.isProtected && !isHelperAvailable)
                .accessibilityLabel("Select \(item.displayName)")

            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(item.reason)
                    .font(.subheadline)
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
            }
            Spacer()
            if item.isProtected && !isHelperAvailable {
                Text("Protected")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.secondary)
            }
            Text(item.formattedSize)
                .font(.callout.monospacedDigit())
                .foregroundStyle(Palette.secondary)
                .frame(width: 72, alignment: .trailing)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Palette.secondary)
            }
            .buttonStyle(.plain)
            .help("Show in Finder")
            .accessibilityLabel("Show \(item.url.lastPathComponent) in Finder")
            Menu {
                // A project's build folders belong to the project, so that is what to exclude.
                if item.category == .projectArtifacts {
                    Button("Don't Suggest This Project Again") { store.exclude(item.url.deletingLastPathComponent()) }
                }
                Button(item.category == .projectArtifacts ? "Don't Suggest This Folder Again" : "Don't Suggest Again") {
                    store.exclude(item.url)
                }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(Palette.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")
            .accessibilityLabel("More actions for \(item.displayName)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Divider().padding(.leading, 44).opacity(0.55) }
    }
}

#Preview {
    JunkView()
        .environment(AppStore())
        .environment(PrivilegedHelperManager())
        .frame(width: 900, height: 700)
        .preferredColorScheme(.dark)
}
