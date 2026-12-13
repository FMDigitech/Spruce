import AppKit
import SwiftUI

enum Palette {
    static let canvas = adaptive(light: 0xF6F6F8, dark: 0x1C1C1E)
    static let canvasRaised = adaptive(light: 0xFFFFFF, dark: 0x28282B)
    static let ink = Color.primary
    static let secondary = adaptive(light: 0x51515B, dark: 0xC2C2CA)
    static let tertiary = adaptive(light: 0x676770, dark: 0xABABB4)
    static let line = Color(nsColor: .separatorColor)

    // Accent ink adapts independently of the solid fill under a white button label.
    static let action = Color("AccentColor")
    static let purple = adaptive(light: 0x5935B5, dark: 0xC1AEFF)
    static let purpleSoft = purple.opacity(0.10)
    static let green = adaptive(light: 0x196846, dark: 0x74D6A4)
    static let amber = adaptive(light: 0x8B5009, dark: 0xFAC071)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(rgb >> 16) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255,
                alpha: 1
            )
        })
    }
}

/// A menu bar window may remain mounted after it closes. Use its actual
/// visibility to avoid sampling an invisible menu or a minimized window.
private struct MonitorSubscription: NSViewRepresentable {
    @Environment(SystemMonitor.self) private var system
    @Environment(ProcessMonitor.self) private var processes

    func makeNSView(context: Context) -> MonitorView {
        MonitorView(system: system, processes: processes)
    }

    func updateNSView(_ view: MonitorView, context: Context) {}

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.detach()
    }

    final class MonitorView: NSView {
        private let system: SystemMonitor
        private let processes: ProcessMonitor
        private var sampling = false

        init(system: SystemMonitor, processes: ProcessMonitor) {
            self.system = system
            self.processes = processes
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(updateSampling),
                name: NSWindow.didChangeOcclusionStateNotification, object: window
            )
            updateSampling()
        }

        @objc private func updateSampling() {
            let visible = window?.occlusionState.contains(.visible) == true
            guard sampling != visible else { return }
            sampling = visible
            if visible {
                system.start()
                processes.start()
            } else {
                system.stop()
                processes.stop()
            }
        }

        func detach() {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            guard sampling else { return }
            sampling = false
            system.stop()
            processes.stop()
        }
    }
}

extension View {
    func monitorWhileVisible() -> some View { background(MonitorSubscription().allowsHitTesting(false)) }
}

struct AppIcon: View {
    let url: URL
    let size: CGFloat
    @State private var loaded: (url: URL, image: NSImage)?

    var body: some View {
        Group {
            if let loaded, loaded.url == url {
                Image(nsImage: loaded.image).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed").foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: url) {
            guard loaded?.url != url, let icon = await AppIconCache.shared.icon(for: url),
                  !Task.isCancelled else { return }
            loaded = (url, icon)
        }
    }
}

/// Serialize cold lookups away from body evaluation. A fast scroll cancels queued
/// lookups for rows that disappeared before they got a turn.
private actor AppIconCache {
    static let shared = AppIconCache()
    private let cache = NSCache<NSURL, NSImage>()

    init() { cache.countLimit = 512 }

    func icon(for url: URL) -> NSImage? {
        guard !Task.isCancelled else { return nil }
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        let icon = appIconImage(forFile: url.path)
        cache.setObject(icon, forKey: url as NSURL)
        return icon
    }
}

/// The Finder icon of the file at `path`. Demo screenshots (Debug builds only) draw a coloured
/// stand-in for the invented apps instead.
nonisolated func appIconImage(forFile path: String) -> NSImage {
    #if DEBUG
    if DemoData.isEnabled, let demo = DemoData.icon(forFile: path) { return demo }
    #endif
    return NSWorkspace.shared.icon(forFile: path)
}

struct PageHeader<Action: View>: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var tint: Color = Palette.secondary
    @ViewBuilder var action: () -> Action

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                heading
                Spacer(minLength: 0)
                action().fixedSize()
            }
            VStack(alignment: .leading, spacing: 12) {
                heading
                action()
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension PageHeader where Action == EmptyView {
    init(title: String, subtitle: String, systemImage: String, tint: Color = Palette.secondary) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
        self.action = { EmptyView() }
    }
}

struct ToolStateView: View {
    let title: String
    let message: String
    let systemImage: String
    var isLoading = false
    var tint: Color = Palette.secondary

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .foregroundStyle(Palette.secondary)
                .frame(maxWidth: 400)
                .fixedSize(horizontal: false, vertical: true)
            if isLoading {
                ProgressView().controlSize(.small).accessibilityLabel(title)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StatusLabel: View {
    let title: String
    let systemImage: String
    var tint: Color = Palette.secondary

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.callout.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(tint)
    }
}

extension View {
    func sprucedCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return background(Palette.canvasRaised, in: shape)
            .overlay(shape.strokeBorder(Palette.line, lineWidth: 1).allowsHitTesting(false))
    }
}

struct IconChip: View {
    var systemName: String
    var tint: Color = Palette.secondary
    var size: CGFloat = 28
    var iconSize: CGFloat = 16

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: iconSize, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct BottomActionBar<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                leading()
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailing()
                    .fixedSize()
            }
            .padding(.horizontal, 24)

            VStack(alignment: .leading, spacing: 12) {
                leading()
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailing()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Palette.canvas)
        .overlay(alignment: .top) { Divider() }
    }
}

/// A scan/result summary that keeps its desktop composition when there is room and
/// becomes a readable vertical block instead of clipping controls at narrow widths.
struct ResponsiveMetricHeader<Metric: View, Content: View, Action: View>: View {
    @ViewBuilder var metric: () -> Metric
    @ViewBuilder var content: () -> Content
    @ViewBuilder var action: () -> Action

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 20) {
                metric().fixedSize()
                content().frame(maxWidth: .infinity, alignment: .leading)
                action().fixedSize()
            }
            .padding(.horizontal, 16)

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 16) {
                    metric().fixedSize()
                    content().frame(maxWidth: .infinity, alignment: .leading)
                }
                action()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .sprucedCard()
    }
}

// MARK: - Circular gauge

struct SpruceGauge<Center: View>: View {
    var value: Double // 0...1
    var lineWidth: CGFloat = 18
    var diameter: CGFloat = 220
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewBuilder var center: () -> Center

    var body: some View {
        ZStack {
            Circle().strokeBorder(Palette.line, lineWidth: lineWidth)
            Circle()
                .inset(by: lineWidth / 2)
                .trim(from: 0, to: max(0, min(1, value)))
                .stroke(Palette.purple, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: value)
            center().monospacedDigit().padding(lineWidth + 4)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(value, format: .percent) + Text(" selected"))
    }
}

#Preview("Component Gallery") {
    VStack(spacing: 24) {
        HStack(spacing: 12) {
            IconChip(systemName: "tree")
            StatusLabel(title: "All good", systemImage: "checkmark.circle.fill")
            StatusLabel(title: "Watch", systemImage: "waveform.path.ecg", tint: Palette.amber)
        }

        SpruceGauge(value: 0.62, diameter: 140) {
            Text("62%")
                .font(.system(size: 20, weight: .semibold))
        }

        ToolStateView(
            title: "No duplicates found",
            message: "Downloads, Documents, Desktop, and Pictures contain no identical files.",
            systemImage: "checkmark.shield.fill",
            tint: Palette.green
        )
    }
    .padding(32)
    .background(Palette.canvas)
    .preferredColorScheme(.dark)
}
