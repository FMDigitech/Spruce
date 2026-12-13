import AppKit
import SwiftUI

struct OptimizationView: View {
    @Environment(AppStore.self) private var store
    @Environment(PrivilegedHelperManager.self) private var privilegedHelper

    var body: some View {
        VStack(spacing: 0) {
            if store.isScanningLoginItems && store.loginItems.isEmpty {
                ToolStateView(
                    title: "Checking startup apps",
                    message: "Finding applications that open automatically when you sign in.",
                    systemImage: "person.crop.circle.badge.clock",
                    isLoading: true
                )
            } else if store.loginItems.isEmpty {
                ToolStateView(
                    title: "No startup apps found",
                    message: "Nothing in the scanned locations is set to open automatically at login.",
                    systemImage: "checkmark.shield.fill",
                    tint: Palette.green
                )
            } else {
                content
            }
        }
    }

    private var content: some View {
        let count = store.loginItems.lazy.filter(\.isSelected).count
        return VStack(spacing: 0) {
            PageHeader(
                title: "Startup apps",
                subtitle: "Approve expected startup apps, or select the ones you want to remove.",
                systemImage: "person.crop.circle.badge.clock"
            ) {
                Button {
                    store.scanLoginItems()
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(store.isScanningLoginItems)
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.loginItems) { item in
                        LoginItemRow(item: item, isHelperAvailable: privilegedHelper.isInstalled)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }

            BottomActionBar {
                Label("Approved apps are ignored by future Smart Care scans", systemImage: "checkmark.shield")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Palette.secondary)
            } trailing: {
                Button {
                    store.removeSelectedLoginItems()
                } label: {
                    if store.isRemovingLoginItems {
                        ProgressView().controlSize(.small).frame(width: 170)
                    } else {
                        Text(count > 1 ? "Remove \(count) from Login Items" : "Remove from Login Items")
                            .frame(minWidth: 170)
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(count == 0 || store.isRemovingLoginItems)
            }
        }
    }
}

private struct LoginItemRow: View {
    @Environment(AppStore.self) private var store
    let item: LoginItem
    var isHelperAvailable: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(
                get: { item.isSelected },
                set: { store.updateLoginItem(item, selected: $0, helperAvailable: isHelperAvailable) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(item.isSystemScope && !isHelperAvailable)
            .accessibilityLabel("Select \(item.label)")

            if let iconURL = item.applicationURL ?? item.programURL {
                AppIcon(url: iconURL, size: 32)
            } else {
                IconChip(systemName: "app.dashed", size: 32, iconSize: 16)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(item.displayPath)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.isSystemScope ? (isHelperAvailable ? "System" : "System · Protected") : "At login")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .help(item.displayPath)
            Spacer(minLength: 4)
            Button {
                store.setLoginItemApproved(item, approved: !item.isApproved)
            } label: {
                Label(
                    item.isApproved ? "Approved" : "Approve",
                    systemImage: item.isApproved ? "checkmark.circle.fill" : "checkmark.circle"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(item.isApproved ? Palette.green : Palette.purple)
            }
            .buttonStyle(.bordered)
            .fixedSize()
            .help(item.isApproved ? "Include this app in future Smart Care reviews" : "Keep this app at startup")
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Palette.secondary)
            }
            .buttonStyle(.plain)
            .help("Show in Finder")
            .accessibilityLabel("Show \(item.label) in Finder")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(item.isSelected ? Palette.purpleSoft : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .bottom) { Divider().padding(.leading, 44).opacity(0.55) }
    }
}

#Preview {
    OptimizationView()
        .environment(AppStore())
        .environment(PrivilegedHelperManager())
        .frame(width: 900, height: 700)
        .preferredColorScheme(.dark)
}
