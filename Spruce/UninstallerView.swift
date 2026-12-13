import SwiftUI
import UniformTypeIdentifiers

struct UninstallerView: View {
    @Environment(AppStore.self) private var store
    @State private var isChoosingApp = false
    @State private var isShowingLibrary = false
    @State private var isDropTargeted = false

    private var recentApplications: [ApplicationItem] {
        let includeSystem = store.includeSystemApplications
        return Array(store.applications.lazy.filter { includeSystem || !$0.isSystemApplication }.prefix(5))
    }

    private var heroApplication: ApplicationItem? {
        store.applications.first { $0.name == "App Store" }
            ?? store.applications.first { $0.name == "Xcode" }
            ?? recentApplications.first
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let recent = recentApplications
                let isCompact = proxy.size.width < 616
                let horizontalPadding: CGFloat = isCompact ? 20 : 24

                ScrollView {
                    VStack(spacing: 0) {
                        StartupSetupBanner()
                        Group {
                            if isCompact {
                                VStack(alignment: .leading, spacing: 16) {
                                    heroCopy
                                    dropTarget(isCompact: true)
                                }
                            } else {
                                HStack(spacing: 32) {
                                    heroCopy
                                    dropTarget(isCompact: false)
                                }
                            }
                        }
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity, minHeight: isCompact ? 0 : min(360, proxy.size.height * 0.48))

                        Rectangle()
                            .fill(Palette.line)
                            .frame(height: 1)
                            .padding(.horizontal, horizontalPadding)

                        VStack(alignment: .leading, spacing: 24) {
                            HStack {
                                Text("Recent applications")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Palette.secondary)
                                Spacer()
                                Button("View all") { isShowingLibrary = true }
                                    .buttonStyle(.plain)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Palette.purple)
                            }

                            if store.isLoadingApplications && recent.isEmpty {
                                HStack(spacing: 12) {
                                    ProgressView().controlSize(.small)
                                    Text("Finding applications on your Mac…")
                                        .foregroundStyle(Palette.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 128)
                            } else {
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: isCompact ? 112 : 120), spacing: 16)],
                                    spacing: 16
                                ) {
                                    ForEach(recent) { application in
                                        RecentApplicationTile(application: application) {
                                            store.inspect(application)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, horizontalPadding)
                        .padding(.top, 24)
                        .padding(.bottom, 32)
                    }
                    .frame(maxWidth: 1040)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .fileImporter(
            isPresented: $isChoosingApp,
            allowedContentTypes: [.applicationBundle],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                if let url = urls.first { store.inspect(url: url) }
            case let .failure(error):
                store.errorMessage = error.localizedDescription
            }
        }
        .sheet(isPresented: $isShowingLibrary) {
            ApplicationLibraryView()
                .environment(store)
        }
    }

    private var heroCopy: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review an app before removal")
                .font(.title.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text("Choose an app to find its related files. You decide what moves to Trash.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Choose App…") { isChoosingApp = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func dropTarget(isCompact: Bool) -> some View {
        DropTarget(
            application: heroApplication,
            isTargeted: isDropTargeted,
            isCompact: isCompact,
            choose: { isChoosingApp = true }
        )
        .frame(maxWidth: .infinity)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            store.inspect(url: url)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }
}

private struct DropTarget: View {
    let application: ApplicationItem?
    let isTargeted: Bool
    let isCompact: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 8) {
                if let application {
                    AppIcon(url: application.url, size: isCompact ? 56 : 88)
                } else {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 44))
                        .foregroundStyle(.secondary)
                }
                Label(isTargeted ? "Release to inspect" : "Drop an app here", systemImage: "arrow.down")
                    .font(.headline)
                Text("or choose from your Mac")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: isCompact ? 144 : 200)
            .background(isTargeted ? Palette.purpleSoft : Palette.canvasRaised, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isTargeted ? Palette.purple : Palette.secondary.opacity(0.5),
                                  style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Drop an application here or choose one from your Mac")
    }
}

private struct RecentApplicationTile: View {
    let application: ApplicationItem
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                AppIcon(url: application.url, size: 64)

                Text(application.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)

                Label("Inspect", systemImage: "magnifyingglass")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Palette.purple)
                    .opacity(isHovered ? 1 : 0)
            }
            .frame(maxWidth: .infinity, minHeight: 132)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isHovered ? Color(nsColor: .controlBackgroundColor).opacity(0.75) : .clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isHovered ? Palette.line : .clear, lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered in
            isHovered = hovered
        }
        .accessibilityLabel("Inspect \(application.name)")
    }
}

private struct ApplicationLibraryView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var selection: ApplicationItem.ID?
    @State private var isMultiSelectMode = false
    @State private var multiSelection: Set<ApplicationItem.ID> = []

    private var filtered: [ApplicationItem] {
        guard !searchText.isEmpty else { return store.visibleApplications }
        return store.visibleApplications.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.developer.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Applications")
                        .font(.system(size: 24, weight: .semibold))
                    Text(isMultiSelectMode
                        ? "Select the apps you want to uninstall together."
                        : "Choose an app to inspect. Nothing will be removed yet.")
                        .foregroundStyle(Palette.secondary)
                }
                Spacer()
                Button(isMultiSelectMode ? "Cancel" : "Select Multiple") {
                    isMultiSelectMode.toggle()
                    if !isMultiSelectMode { multiSelection.removeAll() }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.purple)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(28)

            TextField("Search applications", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 28)
                .padding(.bottom, 16)

            let matches = filtered
            List(matches, selection: $selection) { application in
                HStack(spacing: 16) {
                    if isMultiSelectMode {
                        Toggle("", isOn: Binding(
                            get: { multiSelection.contains(application.id) },
                            set: { isOn in
                                if isOn { multiSelection.insert(application.id) } else { multiSelection.remove(application.id) }
                            }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .accessibilityLabel("Select \(application.name)")
                    }
                    AppIcon(url: application.url, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(application.name).fontWeight(.medium)
                        Text(application.developer)
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                    if application.isSystemApplication {
                        Text("System app")
                            .font(.subheadline)
                            .foregroundStyle(Palette.tertiary)
                    }
                    Text(application.formattedSize)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                }
                .padding(.vertical, 8)
                .tag(application.id)
                .modifier(MultiSelectTapModifier(isEnabled: isMultiSelectMode) {
                    if multiSelection.contains(application.id) {
                        multiSelection.remove(application.id)
                    } else {
                        multiSelection.insert(application.id)
                    }
                })
                .accessibilityLabel("Inspect \(application.name), \(application.formattedSize)")
            }
            .listStyle(.inset)
            .overlay {
                if matches.isEmpty {
                    if store.isLoadingApplications {
                        ProgressView("Finding applications…")
                    } else if searchText.isEmpty {
                        ContentUnavailableView("No applications found", systemImage: "app.dashed")
                    } else {
                        ContentUnavailableView.search(text: searchText)
                    }
                }
            }
            .onChange(of: selection) { _, selectedID in
                guard !isMultiSelectMode, let selectedID,
                      let application = store.applications.first(where: { $0.id == selectedID }) else { return }
                dismiss()
                Task { @MainActor in store.inspect(application) }
            }

            if isMultiSelectMode {
                HStack {
                    Text("\(multiSelection.count) selected")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Palette.secondary)
                    Spacer()
                    Button {
                        let apps = store.applications.filter { multiSelection.contains($0.id) }
                        dismiss()
                        Task { @MainActor in store.inspectMultiple(apps) }
                    } label: {
                        Text(multiSelection.count == 1 ? "Review 1 App" : "Review \(multiSelection.count) Apps")
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(multiSelection.isEmpty)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
                .background(Palette.canvas)
                .overlay(alignment: .top) { Divider() }
            }
        }
        .frame(minWidth: 440, idealWidth: 640, maxWidth: 900, minHeight: 320, idealHeight: 480, maxHeight: 800)
    }
}

/// Attaches a whole-row tap gesture only when `isEnabled`. Any `onTapGesture` — even one
/// that's a no-op when disabled — intercepts taps before they reach List's native
/// click-to-select handling, which is why this can't just be a `guard` inside the closure.
private struct MultiSelectTapModifier: ViewModifier {
    let isEnabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .contentShape(Rectangle())
                .onTapGesture(perform: action)
        } else {
            content
        }
    }
}

#Preview {
    UninstallerView()
        .environment(AppStore())
        .frame(width: 900, height: 700)
        .preferredColorScheme(.dark)
}
