import AppKit
import SwiftUI
import AirADBCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var viewModel: AirADBViewModel!
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private var contextMenu: NSMenu!
    private var isQuitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        viewModel = AirADBViewModel()
        setupStatusBar()
        setupMainWindow()
        showMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel.shutdown()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !isQuitting && viewModel.hideToMenuBarOnClose {
            sender.orderOut(nil)
            return false
        }
        return true
    }

    private func setupMainWindow() {
        let rootView = DashboardView(vm: viewModel)
        let hosting = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "AirADB — 热点无线调试工作台"
        window.setContentSize(NSSize(width: 1060, height: 740))
        window.minSize = NSSize(width: 880, height: 600)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.titlebarAppearsTransparent = false
        window.center()
        window.delegate = self
        window.isReleasedWhenClosed = false
        self.mainWindow = window
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "wifi.router", accessibilityDescription: "AirADB")
                ?? NSImage(systemSymbolName: "network", accessibilityDescription: "AirADB")
            img?.isTemplate = true
            button.image = img
            button.toolTip = "AirADB（左键打开主窗口 / 右键快捷操作）"
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        contextMenu = NSMenu()
        contextMenu.delegate = self
        contextMenu.addItem(NSMenuItem(title: "打开 AirADB 主窗口", action: #selector(openMainWindowAction), keyEquivalent: "o"))
        contextMenu.addItem(NSMenuItem(title: "刷新状态", action: #selector(refreshAction), keyEquivalent: "r"))
        contextMenu.addItem(NSMenuItem(title: "自动重连热点设备", action: #selector(autoReconnectAction), keyEquivalent: ""))
        contextMenu.addItem(NSMenuItem(title: "重启 ADB 服务", action: #selector(restartAdbAction), keyEquivalent: ""))
        contextMenu.addItem(NSMenuItem(title: "打开系统共享设置", action: #selector(openSharingAction), keyEquivalent: ""))
        contextMenu.addItem(.separator())
        contextMenu.addItem(NSMenuItem(title: "退出 AirADB", action: #selector(quitAction), keyEquivalent: "q"))
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            showMainWindow()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            statusItem.menu = contextMenu
            sender.performClick(nil)
        } else {
            showMainWindow()
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
    }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        if mainWindow == nil {
            setupMainWindow()
        }
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openMainWindowAction() { showMainWindow() }
    @objc private func refreshAction() { viewModel.refreshAll(silent: false) }
    @objc private func autoReconnectAction() { viewModel.autoReconnectHotspot() }
    @objc private func restartAdbAction() { viewModel.restartAdbServer() }
    @objc private func openSharingAction() { viewModel.openSystemSharingSettings() }
    @objc private func quitAction() {
        isQuitting = true
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}
