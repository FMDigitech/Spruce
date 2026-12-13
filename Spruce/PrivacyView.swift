import SwiftUI

struct PrivacyView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            if store.isScanningPrivacy && store.browserDataItems.isEmpty {
                ToolStateView(
                    title: "Checking browser caches",
                    message: "Reviewing local, rebuildable data while leaving history, cookies, and passwords untouched.",
                    systemImage: "hand.raised.fill",
                    isLoading: true
                )
            } else if store.browserDataItems.isEmpty {
                ToolStateView(
                    title: "Nothing to clear",
                    message: "No cache data was found for Safari, Chrome, Firefox, Edge, or Brave.",
                    systemImage: "checkmark.shield.fill",
                    tint: Palette.green
                )
            } else {
                content
            }
        }
    }

    private var totalFoundBytes: Int64 { store.browserDataItems.reduce(0) { $0 + $1.size } }

    private var content: some View {
        let count = store.browserDataItems.lazy.filter(\.isSelected).count
        return VStack(spacing: 0) {
            ScrollView {
                ResponsiveMetricHeader {
                    SpruceGauge(
                        value: store.browserDataItems.isEmpty ? 0 : Double(count) / Double(store.browserDataItems.count),
                        lineWidth: 10,
                        diameter: 96
                    ) {
                        Text(ByteCountFormatter.string(fromByteCount: totalFoundBytes, countStyle: .file))
                            .font(.callout.weight(.semibold))
                            .multilineTextAlignment(.center)
                    }
                } content: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Browser cache")
                            .font(.title2.weight(.semibold))
                        Text("Only rebuildable cache data is listed here — cookies, history, and saved passwords are never touched.")
                            .foregroundStyle(Palette.secondary)
                        Label("All scans happen locally on your Mac", systemImage: "hand.raised")
                            .font(.callout)
                            .foregroundStyle(Palette.tertiary)
                            .padding(.top, 8)
                    }
                } action: {
                    Button {
                        store.scanPrivacy()
                    } label: {
                        Label("Rescan", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isScanningPrivacy)
                }
                .padding(.top, 24)
                .padding(.bottom, 16)
                .padding(.horizontal, 24)
                LazyVStack(spacing: 8) {
                    ForEach(store.browserDataItems) { item in
                        BrowserDataRow(item: item)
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
                    store.removeSelectedBrowserData()
                } label: {
                    if store.isRemovingPrivacy {
                        ProgressView().controlSize(.small).frame(width: 170)
                    } else {
                        Text(count == 1 ? "Move 1 item to Trash" : "Move \(count) items to Trash")
                            .frame(minWidth: 170)
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(count == 0 || store.isRemovingPrivacy)
            }
        }
    }
}

private struct BrowserDataRow: View {
    @Environment(AppStore.self) private var store
    let item: BrowserDataItem

    var body: some View {
        HStack(spacing: 16) {
            Toggle("", isOn: Binding(
                get: { item.isSelected },
                set: { store.updateBrowserDataItem(item, selected: $0) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel("Select \(item.browserName) cache")

            IconChip(systemName: "globe", size: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.browserName).font(.system(size: 14, weight: .semibold))
                Text("Cache").font(.subheadline).foregroundStyle(Palette.secondary)
            }
            Spacer()
            Text(item.formattedSize)
                .font(.body.weight(.medium).monospacedDigit())
                .foregroundStyle(Palette.secondary)
        }
        .padding(16)
        .sprucedCard()
    }
}

#Preview {
    PrivacyView()
        .environment(AppStore())
        .frame(width: 900, height: 700)
        .preferredColorScheme(.dark)
}
