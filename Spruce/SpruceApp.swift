//
//  SpruceApp.swift
//  Spruce
//
//  Created by Francesco Tontaro on 19/07/2026.
//

import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = AppStore()
    let system = SystemMonitor()
    let processes = ProcessMonitor()
    var openWindow: OpenWindowAction?
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()

    private func installMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        let image = NSImage(named: "SpruceMenuBarIcon")?.copy() as? NSImage
        image?.isTemplate = true
        image?.size = NSSize(width: 18, height: 18)
        item.button?.image = image
        item.button?.setAccessibilityLabel("Spruce")
        item.button?.target = self
        item.button?.action = #selector(toggleMenu)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])

        // Build once, after the main window is on screen. The content subscribes
        // to monitors only while its window is visible.
        let menu = MenuBarContentView { [weak self] in self?.showMainWindow() }
            .tint(Palette.action)
            .environment(store)
            .environment(system)
            .environment(processes)
        let controller = NSHostingController(rootView: menu)
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = controller
        popover.contentSize = controller.view.fittingSize
        controller.view.layoutSubtreeIfNeeded()
    }

    @objc private func toggleMenu(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            // Without this the popover opens in an inactive app and swallows the first click.
            NSApp.activate(ignoringOtherApps: true)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    /// `true` when macOS started the app because the user signed in (a login item).
    private var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == AEEventID(kAEOpenApplication)
            && event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == AEKeyword(keyAELaunchedAsLogInItem)
    }

    private func showMainWindow() {
        popover.performClose(nil)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: \.canBecomeMain) {
            window.makeKeyAndOrderFront(nil)
        } else if let openWindow {
            openWindow(id: "main")
        } else {
            // When launched without a scene there is no OpenWindowAction yet.
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ReclaimReminder.shared.configure(enabled: store.reclaimReminderEnabled)
        // Signed in rather than opened by hand: stay in the menu bar, no window and no Dock icon.
        let background = launchedAsLoginItem && store.startHiddenAtLogin
        if background { NSApp.setActivationPolicy(.accessory) }
        DispatchQueue.main.async {
            // macOS's window-state restoration can bring back a frame sized/positioned for a
            // display arrangement that no longer exists (e.g. an external monitor that's since
            // been unplugged), leaving the window partially or fully off-screen — which also
            // makes its resize edges impossible to grab. Clamp it back onto a real screen before
            // centering; this only shrinks an oversized restored frame, it doesn't fight the
            // user's own resizing during the session.
            if let window = NSApp.windows.first(where: \.canBecomeMain) {
                if let screen = window.screen ?? NSScreen.main {
                    let visibleFrame = screen.visibleFrame
                    var frame = window.frame
                    frame.size.width = min(frame.width, visibleFrame.width)
                    frame.size.height = min(frame.height, visibleFrame.height)
                    window.setFrame(frame, display: false)
                }
                if background { window.orderOut(nil) } else { window.center() }
            }
            if !background { NSApp.activate(ignoringOtherApps: true) }
            self.installMenu()
        }
    }
}

@main
struct SpruceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @State private var updaterManager = UpdaterManager()

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView(store: appDelegate.store)
                .onAppear { appDelegate.openWindow = openWindow }
                .tint(Palette.action)
                .environment(updaterManager)
                .environment(appDelegate.system)
                .environment(appDelegate.processes)
        }
        .defaultSize(width: 1120, height: 780)
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
        .commands {
            SidebarCommands()
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    updaterManager.checkForUpdates()
                }
                .disabled(!updaterManager.canCheckForUpdates)
            }
        }
    }
}
