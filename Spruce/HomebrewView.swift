import SwiftUI

struct HomebrewView: View {
    @Environment(AppStore.self) private var store
    @State private var pendingUninstall: HomebrewPackage?

    var body: some View {
        VStack(spacing: 0) {
            if !store.isHomebrewAvailable {
                ToolStateView(
                    title: "Homebrew not found",
                    message: "Spruce checked /opt/homebrew and /usr/local but couldn't find an installation.",
                    systemImage: "mug.fill",
                    tint: Palette.amber
                )
            } else if store.isLoadingHomebrew {
                ToolStateView(
                    title: "Reading Homebrew packages",
                    message: "Loading installed formulae, casks, versions, and disk usage.",
                    systemImage: "mug.fill",
                    isLoading: true
                )
            } else if store.homebrewPackages.isEmpty {
                ToolStateView(
                    title: "No packages found",
                    message: "Homebrew is installed, but there are no formulae or casks to manage.",
                    systemImage: "checkmark.shield.fill",
                    tint: Palette.green
                )
            } else {
                let casks = store.homebrewPackages.filter { $0.kind == .cask }
                let formulae = store.homebrewPackages.filter { $0.kind == .formula }
                VStack(spacing: 0) {
                    PageHeader(
                        title: "Homebrew packages",
                        subtitle: "Review casks, formulae, dependencies and disk usage",
                        systemImage: "mug.fill"
                    ) {
                        StatusLabel(title: "\(store.homebrewPackages.count) installed", systemImage: "shippingbox.fill")
                    }

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            if !casks.isEmpty {
                                Text("Casks")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Palette.secondary)
                                LazyVStack(spacing: 8) {
                                    ForEach(casks) { package in
                                        HomebrewPackageRow(package: package) { pendingUninstall = package }
                                    }
                                }
                            }
                            if !formulae.isEmpty {
                                Text("Formulae")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Palette.secondary)
                                LazyVStack(spacing: 8) {
                                    ForEach(formulae) { package in
                                        HomebrewPackageRow(package: package) { pendingUninstall = package }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 28)
                    }
                }
            }
        }
        .onAppear {
            if store.homebrewPackages.isEmpty { store.loadHomebrewPackages() }
        }
        .confirmationDialog(
            "Uninstall \(pendingUninstall?.name ?? "")?",
            isPresented: Binding(
                get: { pendingUninstall != nil },
                set: { if !$0 { pendingUninstall = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Uninstall", role: .destructive) {
                if let package = pendingUninstall { store.uninstallHomebrewPackage(package, zap: false) }
                pendingUninstall = nil
            }
            // Zap uses the cask's own community-maintained cleanup list — a more thorough,
            // higher-trust removal of app support files than this app's own heuristics for
            // a regular /Applications app, so it's worth offering as a distinct action.
            if pendingUninstall?.kind == .cask {
                Button("Uninstall and Remove App Data", role: .destructive) {
                    if let package = pendingUninstall { store.uninstallHomebrewPackage(package, zap: true) }
                    pendingUninstall = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingUninstall = nil }
        } message: {
            Text("This removes the package immediately via Homebrew. It cannot be restored from Trash.")
        }
    }
}

private struct HomebrewPackageRow: View {
    let package: HomebrewPackage
    let onUninstall: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            IconChip(systemName: package.kind == .cask ? "app.badge" : "terminal", size: 36, iconSize: 18)

            VStack(alignment: .leading, spacing: 4) {
                Text(package.name).fontWeight(.semibold)
                HStack(spacing: 8) {
                    Text(package.version)
                    if package.kind == .formula, !package.installedOnRequest {
                        Text("Dependency")
                            .font(.subheadline)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
            }

            Spacer()

            Text(package.formattedSize)
                .font(.body.weight(.medium).monospacedDigit())
                .foregroundStyle(Palette.secondary)

            Button("Uninstall", role: .destructive, action: onUninstall)
        }
        .padding(16)
        .sprucedCard()
    }
}

#Preview {
    HomebrewView()
        .environment(AppStore())
        .frame(width: 900, height: 700)
        .preferredColorScheme(.dark)
}
