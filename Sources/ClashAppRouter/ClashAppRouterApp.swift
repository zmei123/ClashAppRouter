import AppKit
import ClashAppRouterCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var openMainWindowAction: (() -> Void)?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private weak var controller: RouterController?
    private var eventMonitor: Any?

    func configureStatusBar(controller: RouterController, openMainWindow: @escaping () -> Void) {
        self.controller = controller
        self.openMainWindowAction = openMainWindow

        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = Self.makeStatusBarImage(isAlert: false)
            button.imagePosition = .imageOnly
            button.toolTip = "ClashAppRouter · 按应用独立分流"
            button.action = #selector(handleStatusBarClick(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        let hosting = NSHostingController(
            rootView: MenuBarView(controller: controller) { [weak self] in
                self?.closePopover()
                self?.openMainWindowAndActivate()
            }
        )
        hosting.sizingOptions = [.preferredContentSize]
        pop.contentViewController = hosting
        self.popover = pop

        // Periodically keep status bar icon in sync with kill-switch/connection state
        Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let controller = self.controller else { return }
                let alert = !controller.killSwitchedRules.isEmpty
                self.statusItem?.button?.image = Self.makeStatusBarImage(isAlert: alert)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyAppIcon()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindowAndActivate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in menu bar when main window is closed
        return false
    }

    func openMainWindowAndActivate() {
        applyAppIcon()
        openMainWindowAction?()
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for window in NSApp.windows where window.canBecomeMain && (window.title.contains("ClashAppRouter") || window.identifier?.rawValue == "main") {
                window.makeKeyAndOrderFront(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func applyAppIcon() {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = iconImage
        }
    }

    @objc private func handleStatusBarClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            startOutsideClickMonitor()
        }
    }

    private func closePopover() {
        popover?.performClose(nil)
        stopOutsideClickMonitor()
    }

    private func startOutsideClickMonitor() {
        stopOutsideClickMonitor()
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.popover?.isShown == true {
                    self?.closePopover()
                }
            }
        }
    }

    private func stopOutsideClickMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private func showContextMenu() {
        closePopover()
        let menu = NSMenu()
        let openItem = NSMenuItem(title: "打开主窗口", action: #selector(menuOpenMainWindow), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        let refreshItem = NSMenuItem(title: "刷新当前 Clash 订阅", action: #selector(menuRefreshSub), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 ClashAppRouter", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func menuOpenMainWindow() {
        openMainWindowAndActivate()
    }

    @objc private func menuRefreshSub() {
        Task { @MainActor in
            await controller?.refreshActiveSubscription()
        }
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    private static func makeStatusBarImage(isAlert: Bool) -> NSImage? {
        let symbolName = isAlert ? "exclamationmark.shield.fill" : "point.3.filled.connected.trianglepath.dotted"
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "ClashAppRouter")?
            .withSymbolConfiguration(config)
        img?.isTemplate = !isAlert
        return img
    }
}

@main
struct ClashAppRouterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var controller = RouterController()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("ClashAppRouter · 按应用分流", id: "main") {
            MainWindowView(controller: controller)
                .frame(minWidth: 940, minHeight: 620)
                .onAppear {
                    controller.startMonitoring()
                    appDelegate.configureStatusBar(controller: controller) {
                        openWindow(id: "main")
                    }
                }
        }
        .defaultSize(width: 1040, height: 680)
    }
}
