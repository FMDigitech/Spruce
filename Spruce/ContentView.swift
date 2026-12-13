import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var store: AppStore

    private var currentItem: SidebarRow? {
        sidebarRows.first { $0.key == store.sidebarKey }
    }

    private var title: String {
        switch store.route {
        case let .readingApplication(url): url.lastPathComponent
        case let .analyzing(app): app.name
        case let .analyzingMultiple(apps): "\(apps.count) apps"
        case let .review(result): result.application.name
        case let .multiReview(results): results.count == 1 ? "1 app selected" : "\(results.count) apps selected"
        case .completed, .multiCompleted: "Uninstall complete"
        default: currentItem?.title ?? "Spruce"
        }
    }

    @ViewBuilder private var detail: some View {
        switch store.route {
        case .dashboard:
            DashboardView()
        case .home:
            UninstallerView()
        case let .readingApplication(url):
            ToolStateView(title: "Reading application details", message: url.lastPathComponent,
                          systemImage: "app.dashed", isLoading: true)
        case let .analyzing(application):
            AnalyzingView(application: application)
        case let .analyzingMultiple(applications):
            AnalyzingMultipleView(applications: applications)
        case let .review(result):
            ReviewView(result: result)
        case let .multiReview(results):
            MultiReviewView(results: results)
        case let .completed(record):
            CompletionView(record: record)
        case let .multiCompleted(records):
            MultiCompletionView(records: records)
        case .history:
            HistoryView()
        case .settings:
            SettingsView()
        case .homebrew:
            HomebrewView()
        case .junk:
            JunkView()
        case .duplicates:
            DuplicatesView()
        case .spaceLens:
            SpaceLensView()
        case .optimization:
            OptimizationView()
        case .privacy:
            PrivacyView()
        case .maintenance:
            MaintenanceView()
        case .shredder:
            ShredderView()
        case .activity:
            ActivityView()
        case .slimming:
            SlimmingView()
        case .updates:
            UpdatesView()
        }
    }

    private var showsSetupBanner: Bool {
        switch store.route {
        case .dashboard, .home: true
        default: false
        }
    }

    private var isAnalyzing: Bool {
        switch store.route {
        case .readingApplication, .analyzing, .analyzingMultiple: true
        default: false
        }
    }

    private var isReviewing: Bool {
        switch store.route {
        case .review, .multiReview: true
        default: false
        }
    }

    private var showsUninstallerActions: Bool {
        if case .home = store.route { return true }
        return isReviewing
    }

    @ToolbarContentBuilder private var actions: some ToolbarContent {
        if isAnalyzing || isReviewing {
            ToolbarItem(placement: .navigation) {
                Button("Back", systemImage: "chevron.backward", action: store.goHome)
                    .help("Back to Uninstaller")
                    .keyboardShortcut("[", modifiers: .command)
            }
        }
        if showsUninstallerActions {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Homebrew", systemImage: "mug", action: store.showHomebrew)
                Button("History", systemImage: "clock.arrow.circlepath") { store.route = .history }
                Button("Settings", systemImage: "gearshape") { store.route = .settings }
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            // During minimum-size negotiation macOS can propose zero width.
            // Wrapped detail text must not inflate the entire split view's height.
            detail
                .safeAreaInset(edge: .top, spacing: 0) {
                    if showsSetupBanner { StartupSetupBanner() }
                }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .background(Palette.canvas)
                .navigationTitle(title)
                .toolbar { actions }
        }
        .navigationSplitViewStyle(.balanced)
        .environment(store)
        .environment(store.privilegedHelper)
        .environment(store.trashMonitor)
        // Keep controls usable without forcing a desktop-only 1040 x 760 window, while still
        // stretching to fill however large the (now properly resizable) window grows.
        // The split view can collapse its sidebar when the detail column needs room.
        .frame(minWidth: 720, maxWidth: .infinity, minHeight: 520, maxHeight: .infinity)
        .alert("Spruce", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
        .alert(
            "\(store.pendingRunningApplication?.name ?? "This app") is running",
            isPresented: Binding(
                get: { store.pendingRunningApplication != nil },
                set: { if !$0 { store.cancelRunningWarning() } }
            )
        ) {
            Button("Cancel", role: .cancel) { store.cancelRunningWarning() }
            Button("Quit and Continue") { store.quitAndContinue() }
        } message: {
            Text("The app must close before its files can be moved to Trash.")
        }
        .alert(
            "\(store.pendingRunningApplications.count) apps are running",
            isPresented: Binding(
                get: { !store.pendingRunningApplications.isEmpty },
                set: { if !$0 { store.cancelMultiRunningWarning() } }
            )
        ) {
            Button("Cancel", role: .cancel) { store.cancelMultiRunningWarning() }
            Button("Quit and Continue") { store.quitAndContinueMultiple() }
        } message: {
            Text("These apps must close before their files can be moved to Trash: \(store.pendingRunningApplications.map(\.name).joined(separator: ", "))")
        }
        .sheet(isPresented: $store.showsFullDiskAccessExplanation) {
            FullDiskAccessExplanationView()
                .environment(store)
        }
        .alert(
            "You moved \(store.trashMonitor.detectedApplication?.name ?? "an app") to Trash",
            isPresented: Binding(
                get: { store.trashMonitor.detectedApplication != nil },
                set: { if !$0 { store.dismissTrashedApplicationDetection() } }
            )
        ) {
            Button("Ignore", role: .cancel) { store.dismissTrashedApplicationDetection() }
            Button("Find Leftover Files") {
                if let application = store.trashMonitor.detectedApplication {
                    store.inspectTrashedApplication(application)
                }
            }
        } message: {
            Text("Spruce can also find and remove its remaining preferences, caches, and other data.")
        }
        .onOpenURL { url in
            store.inspectFromExternalRequest(url)
        }
    }
}

private struct SidebarRow: Identifiable {
    let key: String
    let title: String
    let symbolName: String
    let action: (AppStore) -> Void
    var id: String { key }
}

private struct SidebarSection: Identifiable {
    let title: String?
    let rows: [SidebarRow]
    var id: String { title ?? rows.first?.key ?? "section" }
}

private let sidebarSections: [SidebarSection] = [
    .init(title: nil, rows: [
        .init(key: "dashboard", title: "Smart Care", symbolName: "tree", action: { $0.showDashboard() })
    ]),
    .init(title: "Cleanup", rows: [
        .init(key: "junk", title: "System Junk", symbolName: "externaldrive", action: { $0.showJunk() }),
        .init(key: "duplicates", title: "Duplicates", symbolName: "square.on.square", action: { $0.showDuplicates() }),
        .init(key: "spaceLens", title: "Space Lens", symbolName: "chart.pie", action: { $0.showSpaceLens() }),
        .init(key: "privacy", title: "Privacy", symbolName: "hand.raised", action: { $0.showPrivacy() })
    ]),
    .init(title: "Performance", rows: [
        .init(key: "activity", title: "Activity", symbolName: "chart.line.uptrend.xyaxis", action: { $0.showActivity() }),
        .init(key: "optimization", title: "Startup Apps", symbolName: "person.crop.circle.badge.clock", action: { $0.showOptimization() }),
        .init(key: "maintenance", title: "Maintenance", symbolName: "wrench.and.screwdriver", action: { $0.showMaintenance() })
    ]),
    .init(title: "Apps & Files", rows: [
        .init(key: "uninstaller", title: "Uninstaller", symbolName: "trash", action: { $0.goHome() }),
        .init(key: "homebrew", title: "Homebrew", symbolName: "mug", action: { $0.showHomebrew() }),
        .init(key: "updates", title: "App Updates", symbolName: "arrow.down.circle", action: { $0.showUpdates() }),
        .init(key: "slimming", title: "App Slimming", symbolName: "arrow.down.right.and.arrow.up.left", action: { $0.showSlimming() }),
        .init(key: "shredder", title: "Shredder", symbolName: "flame", action: { $0.showShredder() })
    ]),
    .init(title: nil, rows: [
        .init(key: "history", title: "History", symbolName: "clock.arrow.circlepath", action: { $0.route = .history }),
        .init(key: "settings", title: "Settings", symbolName: "gearshape", action: { $0.route = .settings })
    ])
]

private let sidebarRows = sidebarSections.flatMap(\.rows)

private struct SidebarView: View {
    @Environment(AppStore.self) private var store

    private var selection: Binding<String?> {
        Binding(
            get: { store.sidebarKey },
            set: { key in
                guard let key, key != store.sidebarKey else { return }
                sidebarRows.first { $0.key == key }?.action(store)
            }
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 630
            VStack(alignment: .leading, spacing: 0) {
                if !compact {
                    HStack(spacing: 8) {
                        Image("SpruceLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 28, height: 28)
                            .accessibilityHidden(true)
                        Text("Spruce").font(.title3.weight(.semibold))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }

                List(selection: selection) {
                    // macOS sets the row height from System Settings. Omit
                    // headings on short windows, keeping rows at their native size.
                    ForEach(sidebarSections) { section in
                        Section {
                            ForEach(section.rows) { row in
                                Label(row.title, systemImage: row.symbolName)
                                    .lineLimit(1)
                                    .tag(row.key)
                            }
                        } header: {
                            if !compact, let title = section.title {
                                Text(title).textCase(nil).foregroundStyle(Palette.tertiary)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                .clipped()
                .padding(.top, 6)
            }
        }
        .navigationSplitViewColumnWidth(min: 184, ideal: 216, max: 280)
    }
}

private struct FullDiskAccessExplanationView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "lock.shield")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(Palette.purple)

            Text("Full Disk Access")
                .font(.system(size: 20, weight: .semibold))

            Text("Full Disk Access allows the app to check protected Library folders for leftovers. It is optional and can be removed at any time.")
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Not Now") { dismiss() }
                Button("Open Settings") {
                    store.openFullDiskAccessSettings()
                    dismiss()
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(28)
        .frame(minWidth: 320, idealWidth: 420, maxWidth: 480)
    }
}

struct StartupSetupBanner: View {
    @Environment(AppStore.self) private var store
    @Environment(PrivilegedHelperManager.self) private var privilegedHelper

    private var needsHelperAction: Bool {
        if case .installed = privilegedHelper.status { return false }
        return true
    }

    private var helperStatusText: String {
        switch privilegedHelper.status {
        case .notInstalled: "The privileged helper isn't installed yet. Protected system files will be skipped instead of removed."
        case .requiresApproval: "The privileged helper needs approval in System Settings to activate."
        case let .unavailable(message): "The privileged helper couldn't start: \(message)"
        case .installed: ""
        }
    }

    private var helperActionTitle: String {
        if case .requiresApproval = privilegedHelper.status { return "Open Settings" }
        return "Install"
    }

    private func performHelperAction() {
        if case .requiresApproval = privilegedHelper.status {
            privilegedHelper.openLoginItemsSettings()
        } else {
            privilegedHelper.install()
        }
    }

    var body: some View {
        if !store.isSetupBannerDismissed, needsHelperAction || !store.hasFullDiskAccess {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Finish setup for full access", systemImage: "checklist")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                    Spacer()
                    Button {
                        store.isSetupBannerDismissed = true
                    } label: {
                        Image(systemName: "xmark")
                            .foregroundStyle(Palette.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }

                if needsHelperAction {
                    setupRow(icon: "lock.shield", text: helperStatusText, actionTitle: helperActionTitle, action: performHelperAction)
                }
                if !store.hasFullDiskAccess {
                    setupRow(
                        icon: "externaldrive.badge.checkmark",
                        text: "Full Disk Access is off. Without it Spruce cannot check protected Library folders. Turn it on, then reopen Spruce.",
                        actionTitle: "Open Settings",
                        action: store.openFullDiskAccessSettings
                    )
                }
            }
            .padding(16)
            .background(Palette.canvasRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.line, lineWidth: 1))
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .transition(.opacity)
            .onAppear { store.refreshSetupStatus() }
        }
    }

    @ViewBuilder
    private func setupRow(icon: String, text: String, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(Palette.purple)
                .frame(width: 20)
            Text(text)
                .font(.callout)
                .foregroundStyle(Palette.secondary)
            Spacer()
            Button(actionTitle, action: action)
                .buttonStyle(.link)
                .font(.callout.weight(.medium))
        }
    }
}

private struct AnalyzingView: View {
    let application: ApplicationItem

    var body: some View {
        VStack(spacing: 16) {
            AppIcon(url: application.url, size: 80)
            Text("Looking for related files").font(.title2.weight(.semibold))
            Text("Checking app data, preferences and file safety. Nothing will be removed yet.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)
            ProgressView().accessibilityLabel("Inspecting \(application.name)")
        }
        .multilineTextAlignment(.center)
        .padding(24)
    }
}

private struct AnalyzingMultipleView: View {
    let applications: [ApplicationItem]

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: -16) {
                ForEach(applications.prefix(6)) { application in
                    AppIcon(url: application.url, size: 56)
                }
            }
            Text("Looking for related files").font(.title2.weight(.semibold))
            Text("Inspecting \(applications.count) applications. Nothing will be removed yet.")
                .foregroundStyle(.secondary)
            ProgressView().accessibilityLabel("Inspecting applications")
        }
        .multilineTextAlignment(.center)
        .padding(24)
    }
}

private struct ReviewLayout<Summary: View, Rows: View, Action: View>: View {
    let size: Int64
    let selection: String
    @ViewBuilder var summary: () -> Summary
    @ViewBuilder var rows: () -> Rows
    @ViewBuilder var action: () -> Action

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 800
            HStack(spacing: 0) {
                if !compact {
                    ScrollView { overview.padding(20) }
                        .frame(width: 240)
                        .background(Palette.canvasRaised)
                    Divider()
                }
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            if compact {
                                overview
                                Divider()
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Review selected files").font(.title2.weight(.semibold))
                                Text("Every match includes a reason. Uncertain files start unselected.")
                                    .foregroundStyle(.secondary)
                                Text(selection).font(.callout).monospacedDigit()
                            }
                            rows()
                        }
                        .padding(compact ? 16 : 24)
                    }
                    BottomActionBar {
                        Label("Recoverable until Trash is emptied", systemImage: "shield.checkered")
                            .foregroundStyle(.secondary)
                    } trailing: {
                        action()
                    }
                }
            }
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 16) {
            summary()
            VStack(alignment: .leading, spacing: 4) {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    .font(.title.weight(.medium)).monospacedDigit()
                Text("Selected to move").foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { legend }
                VStack(alignment: .leading, spacing: 8) { legend }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var legend: some View {
        ConfidenceLegend(color: Palette.green, text: "Safe to remove")
        ConfidenceLegend(color: Palette.purple, text: "Likely related")
        ConfidenceLegend(color: Palette.amber, text: "Review first")
    }
}

private struct ReviewView: View {
    @Environment(AppStore.self) private var store
    @Environment(PrivilegedHelperManager.self) private var privilegedHelper
    let result: AnalysisResult
    @State private var expandedCategories: Set<FileCategory> = [.application, .appData, .filesToReview]

    var body: some View {
        // Grouped once per body evaluation instead of filtering `result.files` per category
        // (was O(categories × files); deep scans can produce hundreds of candidates).
        let filesByCategory = Dictionary(grouping: result.files, by: \.category)
        let presentCategories = FileCategory.allCases.filter { filesByCategory[$0] != nil }

        let count = result.selectedFiles.count
        ReviewLayout(size: result.selectedSize, selection: "\(count) of \(result.files.count) selected") {
            HStack(spacing: 12) {
                AppIcon(url: result.application.url, size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.application.name).font(.headline)
                    Text("Version \(result.application.version)").foregroundStyle(.secondary)
                    Text(result.application.developer).font(.callout).foregroundStyle(.secondary)
                }
            }
            if !result.inaccessibleLocations.isEmpty {
                Label("\(result.inaccessibleLocations.count) locations could not be checked", systemImage: "lock")
                    .foregroundStyle(.secondary)
                Button("Grant access…") { store.openFullDiskAccessSettings() }
                    .buttonStyle(.link)
            }
            if result.application.hasReceipt {
                Label("This app was installed using an installer package. Some components may be shared or installed outside the application folder.", systemImage: "shippingbox")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } rows: {
            ForEach(presentCategories) { category in
                CategorySection(
                    category: category,
                    files: filesByCategory[category] ?? [],
                    isExpanded: expandedCategories.contains(category),
                    toggleExpanded: {
                        if expandedCategories.contains(category) {
                            expandedCategories.remove(category)
                        } else {
                            expandedCategories.insert(category)
                        }
                    },
                    onToggleCategory: { category, selected in
                        store.updateCategory(category, selected: selected, helperAvailable: privilegedHelper.isInstalled)
                    },
                    onToggleFile: { file, selected in
                        store.updateFile(file, selected: selected, helperAvailable: privilegedHelper.isInstalled)
                    },
                    isHelperAvailable: privilegedHelper.isInstalled
                )
            }
        } action: {
            Button {
                store.requestRemoval()
            } label: {
                if store.isRemoving {
                    ProgressView().controlSize(.small).frame(width: 170)
                } else {
                    Text(count == 1 ? "Move 1 item to Trash" : "Move \(count) items to Trash")
                        .frame(minWidth: 170)
                }
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(count == 0 || store.isRemoving || result.application.isSystemApplication)
        }
    }
}

private struct ConfidenceLegend: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.callout.weight(.medium)).foregroundStyle(Palette.secondary)
        }
    }
}

private struct MultiReviewView: View {
    @Environment(AppStore.self) private var store
    let results: [AnalysisResult]
    @State private var expandedApplications: Set<ApplicationItem.ID>

    init(results: [AnalysisResult]) {
        self.results = results
        _expandedApplications = State(initialValue: Set(results.map(\.application.id)))
    }

    private var totalSelectedSize: Int64 {
        results.reduce(0) { $0 + $1.selectedSize }
    }

    private var totalSelectedCount: Int {
        results.reduce(0) { $0 + $1.selectedFiles.count }
    }

    var body: some View {
        let count = totalSelectedCount
        ReviewLayout(size: totalSelectedSize, selection: count == 1 ? "1 item selected" : "\(count) items selected") {
            Text(results.count == 1 ? "1 application ready to review" : "\(results.count) applications ready to review").font(.headline)
        } rows: {
            ForEach(results, id: \.application.id) { result in
                AppReviewCard(
                    result: result,
                    isExpanded: expandedApplications.contains(result.application.id),
                    toggleExpanded: {
                        if expandedApplications.contains(result.application.id) {
                            expandedApplications.remove(result.application.id)
                        } else {
                            expandedApplications.insert(result.application.id)
                        }
                    },
                    onRemoveApp: { store.removeFromMultiReview(result.application) }
                )
            }
        } action: {
            Button {
                store.requestMultiRemoval()
            } label: {
                if store.isRemoving {
                    ProgressView().controlSize(.small).frame(width: 240)
                } else {
                    Text("Move \(count) \(count == 1 ? "item" : "items") from \(results.count) \(results.count == 1 ? "app" : "apps") to Trash")
                        .frame(minWidth: 240)
                }
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(count == 0 || store.isRemoving)
        }
    }
}

private struct AppReviewCard: View {
    @Environment(AppStore.self) private var store
    @Environment(PrivilegedHelperManager.self) private var privilegedHelper
    let result: AnalysisResult
    let isExpanded: Bool
    let toggleExpanded: () -> Void
    let onRemoveApp: () -> Void
    @State private var expandedCategories: Set<FileCategory> = [.application, .appData, .filesToReview]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                AppIcon(url: result.application.url, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.application.name).font(.system(size: 15, weight: .semibold))
                    Text("\(result.selectedFiles.count) of \(result.files.count) selected")
                        .font(.callout)
                        .foregroundStyle(Palette.secondary)
                }
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: result.selectedSize, countStyle: .file))
                    .font(.body.weight(.medium).monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                Button(action: onRemoveApp) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Palette.tertiary)
                }
                .buttonStyle(.plain)
                .help("Remove \(result.application.name) from this batch")
                .accessibilityLabel("Remove \(result.application.name) from this batch")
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
                // Grouped only while expanded, matching the original lazy evaluation --
                // collapsed cards in a large multi-app batch skip this work entirely.
                let filesByCategory = Dictionary(grouping: result.files, by: \.category)
                let presentCategories = FileCategory.allCases.filter { filesByCategory[$0] != nil }

                VStack(spacing: 0) {
                    ForEach(presentCategories) { category in
                        CategorySection(
                            category: category,
                            files: filesByCategory[category] ?? [],
                            isExpanded: expandedCategories.contains(category),
                            toggleExpanded: {
                                if expandedCategories.contains(category) {
                                    expandedCategories.remove(category)
                                } else {
                                    expandedCategories.insert(category)
                                }
                            },
                            onToggleCategory: { category, selected in
                                store.updateCategory(category, in: result.application, selected: selected, helperAvailable: privilegedHelper.isInstalled)
                            },
                            onToggleFile: { file, selected in
                                store.updateFile(file, in: result.application, selected: selected, helperAvailable: privilegedHelper.isInstalled)
                            },
                            isHelperAvailable: privilegedHelper.isInstalled
                        )
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
            }
        }
        .sprucedCard()
    }
}

private struct CategorySection: View {
    let category: FileCategory
    let files: [RelatedFile]
    let isExpanded: Bool
    let toggleExpanded: () -> Void
    let onToggleCategory: (FileCategory, Bool) -> Void
    let onToggleFile: (RelatedFile, Bool) -> Void
    var isHelperAvailable: Bool = false

    private var selectedCount: Int { files.lazy.filter(\.isSelected).count }
    private var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }
    private var allSelectableSelected: Bool {
        let selectable = files.filter { !$0.isProtected || isHelperAvailable }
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
                .disabled(files.allSatisfy { $0.isProtected && !isHelperAvailable })
                .accessibilityLabel("Select all in \(category.rawValue)")

                IconChip(systemName: category.symbolName, tint: category == .filesToReview ? Palette.amber : Palette.purple)

                VStack(alignment: .leading, spacing: 2) {
                    Text(category.rawValue).font(.headline)
                    Text(category.explanation).font(.callout).foregroundStyle(Palette.secondary)
                }

                Spacer()
                Text("\(selectedCount)/\(files.count)")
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
                    ForEach(files) { file in
                        RelatedFileRow(file: file, onToggle: { onToggleFile(file, $0) }, isHelperAvailable: isHelperAvailable)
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

private struct RelatedFileRow: View {
    let file: RelatedFile
    let onToggle: (Bool) -> Void
    var isHelperAvailable: Bool = false
    @State private var showsReason = false

    private var confidenceColor: Color {
        switch file.confidence {
        case .high: Palette.green
        case .medium: Palette.purple
        case .low: Palette.amber
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Toggle("", isOn: Binding(
                    get: { file.isSelected },
                    set: onToggle
                ))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(file.isProtected && !isHelperAvailable)
                .accessibilityLabel("Select \(file.url.lastPathComponent)")

                VStack(alignment: .leading, spacing: 4) {
                    Text(file.url.lastPathComponent)
                        .help(file.url.path(percentEncoded: false))
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(file.url.deletingLastPathComponent().path(percentEncoded: false))
                        .font(.subheadline.monospaced())
                        .foregroundStyle(Palette.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                HStack(spacing: 8) {
                    Circle().fill(confidenceColor).frame(width: 6, height: 6)
                    Text(file.isProtected && !isHelperAvailable ? "Protected" : file.confidence.shortLabel)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.secondary)
                .frame(width: 72, alignment: .leading)
                Text(file.formattedSize)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 72, alignment: .trailing)
                Button {
                    showsReason.toggle()
                } label: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(Palette.secondary)
                }
                .buttonStyle(.plain)
                .help("Why was this found?")
                .accessibilityLabel("Why was this found?")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if showsReason {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(confidenceColor)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Why was this found?").font(.callout.weight(.semibold))
                        Text(file.reason).font(.callout).foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                        .buttonStyle(.link)
                        .font(.subheadline)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
        }
        .overlay(alignment: .bottom) { Divider().padding(.leading, 44).opacity(0.55) }
    }
}

private struct CompletionView: View {
    @Environment(AppStore.self) private var store
    let record: UninstallRecord
    @State private var isConfirmingDelete = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 24) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(Palette.green)

                    VStack(spacing: 8) {
                        Text("\(record.applicationName) was moved to Trash")
                            .font(.title.weight(.semibold))
                        Text("Restore it, or delete it permanently, until the Trash is emptied.")
                            .foregroundStyle(Palette.secondary)
                    }

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 48) { completionMetrics }
                        VStack(spacing: 12) { completionMetrics }
                    }
                    .padding(.vertical, 20)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { completionActions }
                        VStack(spacing: 12) { completionActions }
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 400)
                .padding(24)
            }
        }
        .confirmationDialog(
            "Permanently delete \(record.applicationName)?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Permanently", role: .destructive) {
                store.deletePermanently(record)
                store.goHome()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
    }

    @ViewBuilder
    private var completionMetrics: some View {
        CompletionMetric(value: "\(record.items.count)", label: "items moved")
        CompletionMetric(value: ByteCountFormatter.string(fromByteCount: record.totalSize, countStyle: .file), label: "recoverable space")
        CompletionMetric(value: "\(record.skippedPaths.count)", label: "items skipped")
    }

    @ViewBuilder
    private var completionActions: some View {
        Button("Show in Trash") { store.showInTrash() }
        Button("Restore") { store.restore(record); store.goHome() }
        Button("Delete Permanently", role: .destructive) { isConfirmingDelete = true }
        Button("Uninstall Another App") { store.goHome() }
            .buttonStyle(.borderedProminent).controlSize(.large)
    }
}

private struct MultiCompletionView: View {
    @Environment(AppStore.self) private var store
    let records: [UninstallRecord]

    private var totalSize: Int64 { records.reduce(0) { $0 + $1.totalSize } }
    private var totalItems: Int { records.reduce(0) { $0 + $1.items.count } }
    private var totalSkipped: Int { records.reduce(0) { $0 + $1.skippedPaths.count } }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(Palette.green)

                VStack(spacing: 8) {
                    Text(records.count == 1 ? "1 app was moved to Trash" : "\(records.count) apps were moved to Trash")
                        .font(.title2.weight(.semibold))
                    Text("Restore or permanently delete each app until the Trash is emptied.")
                        .foregroundStyle(Palette.secondary)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 40) { completionMetrics }
                    VStack(spacing: 12) { completionMetrics }
                }
                .padding(.vertical, 8)

                LazyVStack(spacing: 8) {
                    ForEach(records) { record in
                        MultiCompletionRow(record: record)
                    }
                }
                .frame(maxWidth: 640)

                HStack(spacing: 12) {
                    Button("Show in Trash") { store.showInTrash() }
                    Button("Uninstall More Apps") { store.goHome() }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                }
                .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
    }

    @ViewBuilder
    private var completionMetrics: some View {
        CompletionMetric(value: "\(totalItems)", label: "items moved")
        CompletionMetric(value: ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file), label: "recoverable space")
        CompletionMetric(value: "\(totalSkipped)", label: "items skipped")
    }
}

private struct MultiCompletionRow: View {
    @Environment(AppStore.self) private var store
    let record: UninstallRecord
    @State private var isConfirmingDelete = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "app.badge.checkmark")
                .foregroundStyle(Palette.purple)
                .frame(width: 32, height: 32)
                .background(Palette.purpleSoft, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(record.applicationName).font(.body.weight(.medium))
                Text(ByteCountFormatter.string(fromByteCount: record.totalSize, countStyle: .file))
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            }
            Spacer()
            Button("Restore") { store.restore(record) }
                .buttonStyle(.link)
            Button("Delete Permanently") { isConfirmingDelete = true }
                .buttonStyle(.link)
                .foregroundStyle(.red)
        }
        .padding(8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
        .confirmationDialog(
            "Permanently delete \(record.applicationName)?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Permanently", role: .destructive) { store.deletePermanently(record) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
    }
}

private struct CompletionMetric: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 4) {
            Text(value).font(.system(size: 23, weight: .semibold).monospacedDigit())
            Text(label).font(.callout).foregroundStyle(Palette.secondary)
        }
        .frame(minWidth: 120)
    }
}

private struct HistoryView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            if store.history.isEmpty {
                ToolStateView(
                    title: "No history yet",
                    message: "Uninstalls and cleanups appear here, so you can review what was moved or skipped and restore it while it is still in the Trash.",
                    systemImage: "clock.arrow.circlepath"
                )
            } else {
                PageHeader(
                    title: "Recent activity",
                    subtitle: "See what each uninstall or cleanup moved or skipped, and restore anything that is still in the Trash.",
                    systemImage: "clock.arrow.circlepath"
                ) {
                    StatusLabel(title: "\(store.history.count) recorded", systemImage: "checkmark.circle.fill")
                }

                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(store.history) { record in
                            HistoryRow(record: record)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 28)
                }
            }
        }
    }
}

private struct HistoryRow: View {
    @Environment(AppStore.self) private var store
    let record: UninstallRecord
    @State private var isConfirmingDelete = false
    @State private var isExpanded = false
    /// Items that can still be put back: in the Trash right now, or held by the privileged helper.
    @State private var recoverable = 0

    private static let detailLimit = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    information
                    actions
                }
                VStack(alignment: .leading, spacing: 12) {
                    information
                    actions
                }
            }
            if !record.items.isEmpty || !record.skippedPaths.isEmpty {
                DisclosureGroup(isExpanded: $isExpanded) {
                    details.padding(.top, 8)
                } label: {
                    Text(isExpanded ? "Hide details" : "Show what was moved and skipped")
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondary)
                }
            }
        }
        .padding(16)
        .sprucedCard()
        .task(id: record) { recoverable = countRecoverable() }
        .confirmationDialog(
            "Permanently delete \(record.applicationName)?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Permanently", role: .destructive) { store.deletePermanently(record) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
    }

    private func countRecoverable() -> Int {
        record.items.filter {
            $0.isPrivileged || (try? FileManager.default.attributesOfItem(atPath: $0.trashPath)) != nil
        }.count
    }

    private var summary: String {
        var parts = ["\(record.items.count) moved"]
        if !record.skippedPaths.isEmpty { parts.append("\(record.skippedPaths.count) skipped") }
        if !record.items.isEmpty {
            parts.append(recoverable == record.items.count ? "all still in Trash" : "\(recoverable) still in Trash")
        }
        return parts.joined(separator: " · ")
    }

    private var information: some View {
        HStack(spacing: 16) {
            Image(systemName: record.kind.symbolName)
                .font(.system(size: 24))
                .foregroundStyle(Palette.purple)
                .frame(width: 42, height: 42)
                .background(Palette.purpleSoft, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(record.applicationName).fontWeight(.semibold)
                Text(record.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline).foregroundStyle(Palette.secondary)
                Text(summary)
                    .font(.subheadline).foregroundStyle(Palette.tertiary)
            }
            Spacer()
            Text(ByteCountFormatter.string(fromByteCount: record.totalSize, countStyle: .file))
                .font(.body.weight(.medium).monospacedDigit())
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if recoverable > 0 || record.items.isEmpty {
                Button(recoverable == record.items.count ? "Restore" : "Restore \(recoverable)") { store.restore(record) }
                    .buttonStyle(.bordered)
                    .disabled(recoverable == 0)
                Button("Delete Permanently", role: .destructive) { isConfirmingDelete = true }
                    .disabled(record.items.isEmpty)
            } else {
                // Nothing left to restore: the entry is only a record now.
                Button("Remove from History") { store.dismissHistory(record) }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(record.items.prefix(Self.detailLimit)), id: \.originalPath) { item in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(URL(fileURLWithPath: item.originalPath).lastPathComponent).lineLimit(1)
                        Text(URL(fileURLWithPath: item.originalPath).deletingLastPathComponent().path(percentEncoded: false))
                            .font(.caption.monospaced())
                            .foregroundStyle(Palette.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                }
            }
            if record.items.count > Self.detailLimit {
                Text("and \(record.items.count - Self.detailLimit) more")
                    .font(.caption).foregroundStyle(Palette.tertiary)
            }
            if !record.skippedPaths.isEmpty {
                Text("Skipped, left where they were (\(record.skippedPaths.count))")
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 6)
                Text("Protected, in use, or already gone.")
                    .font(.caption).foregroundStyle(Palette.tertiary)
                ForEach(Array(record.skippedPaths.prefix(Self.detailLimit)), id: \.self) { path in
                    Text(path)
                        .font(.caption.monospaced())
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if record.skippedPaths.count > Self.detailLimit {
                    Text("and \(record.skippedPaths.count - Self.detailLimit) more")
                        .font(.caption).foregroundStyle(Palette.tertiary)
                }
            }
        }
    }
}

/// The "don't suggest again" list: what the user excluded, with a way to take entries back.
private struct ExclusionsCard: View {
    @Environment(AppStore.self) private var store

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Exclude"
        panel.message = "Spruce will never suggest cleaning anything inside the folders you choose."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { store.exclude(url) }
    }

    var body: some View {
        SettingsCard(title: "Excluded from suggestions", systemImage: "nosign") {
            Text("Folders and projects you told Spruce to stop suggesting. Every scan skips them, including the weekly reminder.")
                .font(.callout)
                .foregroundStyle(Palette.secondary)
            if store.excludedPaths.isEmpty {
                Text("Nothing is excluded yet. Use the \u{22EF} menu next to a result to exclude it.")
                    .font(.callout)
                    .foregroundStyle(Palette.tertiary)
            } else {
                VStack(spacing: 0) {
                    ForEach(store.excludedPaths, id: \.self) { path in
                        HStack(spacing: 12) {
                            Image(systemName: "folder").foregroundStyle(Palette.secondary)
                            Text(path)
                                .font(.callout.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                store.removeExclusion(path)
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Suggest this again")
                            .accessibilityLabel("Stop excluding \(path)")
                        }
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) { Divider().opacity(0.55) }
                    }
                }
            }
            Button("Add Folder\u{2026}", action: addFolder)
                .buttonStyle(.bordered)
        }
        .task { store.loadExclusions() }
    }
}

private struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(PrivilegedHelperManager.self) private var privilegedHelper
    @Environment(UpdaterManager.self) private var updaterManager

    private var helperStatusText: String {
        switch privilegedHelper.status {
        case .notInstalled: "Not installed"
        case .requiresApproval: "Needs approval in System Settings"
        case .installed: "Active"
        case let .unavailable(message): message
        }
    }

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginItemMessage: String?
    private var hasFullDiskAccess: Bool { store.hasFullDiskAccess }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginItemMessage = nil
        } catch {
            loginItemMessage = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if enabled, SMAppService.mainApp.status == .requiresApproval {
            loginItemMessage = "Approve Spruce in System Settings › General › Login Items."
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func refreshSystemState() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        store.refreshSetupStatus()
    }

    private static let githubURL = URL(string: "https://github.com/FMDigitech/Spruce/issues")!
    private static let websiteURL = URL(string: "https://fmdigitech.com")!

    /// Xcode's MARKETING_VERSION, read from the bundle so there is no second copy to keep in sync.
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    var body: some View {
        @Bindable var store = store

        VStack(spacing: 0) {
            PageHeader(
                title: "Spruce settings",
                subtitle: "Choose how deeply Spruce scans, what it monitors, and how it stays up to date.",
                systemImage: "gearshape.fill"
            )

            ScrollView {
                LazyVStack(spacing: 16) {
                    SettingsCard(title: "Scanning", systemImage: "magnifyingglass") {
                        SettingsToggleRow(
                            title: "Deep scan",
                            detail: "Checks additional system-wide Library folders. Permission is requested only when removing protected items.",
                            isOn: Binding(get: { store.deepScan }, set: { store.setDeepScan($0) })
                        )
                        Divider().opacity(0.6)
                        SettingsToggleRow(
                            title: "Developer files",
                            detail: "Include Xcode and package-manager caches, plus node_modules and build folders in your projects.",
                            isOn: $store.scanDeveloperFiles
                        )
                        Divider().opacity(0.6)
                        SettingsToggleRow(
                            title: "Orphaned leftovers",
                            detail: "Look for data left behind by apps that are no longer installed. App containers are included only if Spruce has Full Disk Access.",
                            isOn: $store.scanOrphanedLeftovers
                        )
                        Divider().opacity(0.6)
                        SettingsToggleRow(
                            title: "Mail downloads and device backups",
                            detail: "List Mail attachment copies (needs Full Disk Access) and iPhone/iPad backups. Backups are never selected automatically.",
                            isOn: $store.scanLargeStorage
                        )
                        Divider().opacity(0.6)
                        SettingsToggleRow(
                            title: "Show system applications",
                            detail: "System apps can be inspected but are never selected for removal.",
                            isOn: $store.includeSystemApplications
                        )
                        Divider().opacity(0.6)
                        SettingsToggleRow(
                            title: "Detect apps moved to Trash",
                            detail: "Offer to find leftover files when you move an app to Trash yourself.",
                            isOn: Binding(get: { store.isTrashMonitorEnabled }, set: { store.setTrashMonitorEnabled($0) })
                        )
                    }

                    SettingsCard(title: "Reminders", systemImage: "bell.badge") {
                        SettingsToggleRow(
                            title: "Weekly reclaim reminder",
                            detail: "While Spruce runs in the menu bar, check once a week and notify you when over 2 GB is ready to review. Nothing is removed automatically.",
                            isOn: Binding(get: { store.reclaimReminderEnabled }, set: { store.setReclaimReminder($0) })
                        )
                    }

                    ExclusionsCard()

                    SettingsCard(title: "Privileged helper", systemImage: "lock.shield.fill") {
                        HStack(alignment: .center, spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(helperStatusText)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(privilegedHelper.isInstalled ? Palette.green : Palette.amber)
                                Text("Allows Spruce to remove selected system-owned files instead of skipping them.")
                                    .font(.callout)
                                    .foregroundStyle(Palette.secondary)
                            }
                            Spacer()
                            switch privilegedHelper.status {
                            case .notInstalled, .unavailable:
                                Button("Install") { privilegedHelper.install() }
                                    .buttonStyle(.bordered)
                            case .requiresApproval:
                                Button("Open Settings") { privilegedHelper.openLoginItemsSettings() }
                                    .buttonStyle(.bordered)
                            case .installed:
                                Button("Remove") { privilegedHelper.uninstall() }
                                    .buttonStyle(.bordered)
                            }
                        }
                        .onAppear { privilegedHelper.refreshStatus() }
                    }

                    SettingsCard(title: "Startup & permissions", systemImage: "power") {
                        SettingsToggleRow(
                            title: "Open Spruce at login",
                            detail: "Starts Spruce when you sign in, so the menu bar is always ready.",
                            isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin)
                        )
                        Divider().opacity(0.6)
                        SettingsToggleRow(
                            title: "Start in the menu bar only",
                            detail: "When Spruce opens at login, keep its window closed and hide the Dock icon. Open it from the menu bar when you need it.",
                            isOn: $store.startHiddenAtLogin
                        )
                        if let loginItemMessage {
                            Text(loginItemMessage).font(.subheadline).foregroundStyle(.red)
                        }
                        Divider().opacity(0.6)
                        HStack {
                            Label(
                                hasFullDiskAccess ? "Full Disk Access is on" : "Full Disk Access is off",
                                systemImage: hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
                            )
                            .font(.body.weight(.medium))
                            .foregroundStyle(hasFullDiskAccess ? Palette.green : Palette.amber)
                            Spacer()
                            if !hasFullDiskAccess {
                                Button("Open Settings") { store.openFullDiskAccessSettings() }
                                    .buttonStyle(.bordered)
                            }
                        }
                        Text("macOS remembers the access you grant to Spruce, including folders such as Desktop, Documents and Downloads, as long as the app keeps the same signature.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondary)
                    }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                        refreshSystemState()
                    }

                    SettingsCard(title: "Updates", systemImage: "arrow.triangle.2.circlepath") {
                        SettingsToggleRow(
                            title: "Automatically check for updates",
                            detail: "Receive new fixes and improvements when they become available.",
                            isOn: Binding(
                                get: { updaterManager.automaticallyChecksForUpdates },
                                set: { updaterManager.automaticallyChecksForUpdates = $0 }
                            )
                        )
                        HStack {
                            Label("Updates are signed and verified", systemImage: "checkmark.seal.fill")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Palette.secondary)
                            Spacer()
                            Button("Check Now") { updaterManager.checkForUpdates() }
                                .buttonStyle(.bordered)
                                .disabled(!updaterManager.canCheckForUpdates)
                        }
                        .padding(.top, 2)
                    }

                    SettingsCard(title: "Privacy", systemImage: "hand.raised.fill") {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 24) { privacyStatusLabels }
                            VStack(alignment: .leading, spacing: 8) { privacyStatusLabels }
                        }
                    }

                    SettingsCard(title: "About & Support", systemImage: "questionmark.circle.fill") {
                        HStack {
                            Text("Version")
                                .font(.body.weight(.medium))
                                .foregroundStyle(Palette.ink)
                            Spacer()
                            Text(appVersion)
                                .font(.body.monospacedDigit())
                                .foregroundStyle(Palette.secondary)
                                .textSelection(.enabled)
                        }
                        Divider().opacity(0.6)
                        HStack(spacing: 12) {
                            Link(destination: Self.githubURL) {
                                Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                            }
                            Link(destination: Self.websiteURL) {
                                Label("fmdigitech.com", systemImage: "globe")
                            }
                            Spacer()
                        }
                        .buttonStyle(.bordered)
                        Text("Report a bug or ask for help on GitHub, or reach the team through the website.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondary)
                    }
                }
                .frame(maxWidth: 760)
                .padding(.horizontal, 24)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private var privacyStatusLabels: some View {
        StatusLabel(title: "Local scans", systemImage: "internaldrive.fill")
        StatusLabel(title: "No telemetry", systemImage: "eye.slash.fill")
        StatusLabel(title: "No account", systemImage: "person.crop.circle.badge.xmark")
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.ink)
            content()
        }
        .padding(16)
        .sprucedCard()
    }
}

private struct SettingsToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Palette.ink)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 24)
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityLabel(title)
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    ContentView(store: AppStore())
        .frame(width: 1180, height: 820)
}
