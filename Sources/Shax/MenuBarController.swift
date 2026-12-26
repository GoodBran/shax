import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class ShaxDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var menuBar: MenuBarController?
    private var install: (() -> Void)?
    private var launched = false

    /// The icon doesn't wait for the main window. macOS opens none when Span starts in the background.
    func prepareMenuBar(model: AppModel, openWindow: OpenWindowAction) {
        guard install == nil else { return }
        install = { [weak self] in self?.installMenuBar(model: model, openWindow: openWindow) }
        if launched { install?() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        launched = true
        install?()
        if LoginItem.opened {
            // Back in the menu bar after a restart, without a window in the way.
            DispatchQueue.main.async { NSApp.windows.filter(\.canBecomeMain).forEach { $0.close() } }
        }
    }

    private func installMenuBar(model: AppModel, openWindow: OpenWindowAction) {
        guard menuBar == nil else { return }
        menuBar = MenuBarController(model: model) { openWindow(id: "main") }
        if Bundle.main.bundleURL.pathExtension == "app" { UNUserNotificationCenter.current().delegate = self }
    }

    /// Clicking the notice opens the window with Reconnect in reach.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        await menuBar?.showConnection()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func showQuickControls() { menuBar?.showPanel() }
    func toggleConnection() { menuBar?.toggle() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        menuBar?.confirmStopIfSharing(quitting: true) == false ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuBar?.model.shutdown()
    }
}

@MainActor @Observable
final class MenuBarOptions {
    private let defaults: UserDefaults
    var showSpeeds: Bool {
        didSet { defaults.set(showSpeeds, forKey: "showMenuBarSpeeds") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showSpeeds = defaults.bool(forKey: "showMenuBarSpeeds")
    }
}

enum MenuBarClick {
    case panel, toggle, context

    init(right: Bool, modifiers: NSEvent.ModifierFlags) {
        if right || modifiers.contains(.control) { self = .context }
        else if modifiers.contains(.option) { self = .toggle }
        else { self = .panel }
    }
}

/// AppKit delivers secondary and modifier clicks directly to our own button.
/// Nothing polls the proxy from the menu bar.
@MainActor
final class MenuBarController: NSObject {
    let model: AppModel
    private var options: MenuBarOptions { model.menuOptions }
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private lazy var panel = QuickPanel { [unowned self] in
        QuickCard(
            model: model, options: options,
            toggle: { [weak self] in self?.toggle() },
            open: { [weak self] page in self?.show(page) })
    }
    private let openWindow: () -> Void
    private var animation: Task<Void, Never>?
    private var frame = 0
    private var mark = ShaxMenuIcon.image(for: .disconnected)
    private var lastState: LinkState?
    private var speed: Rates?

    init(model: AppModel, openWindow: @escaping () -> Void) {
        self.model = model
        self.openWindow = openWindow
        super.init()
        for change in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(placeChanged), name: change, object: nil)
        }
        panel.didClose = { [weak self] in self?.item.button?.highlight(false) }
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            // Open on the press, as system menus do.
            button.sendAction(on: [.leftMouseDown, .leftMouseUp, .rightMouseDown])
            if model.isDemo {
                button.title = "Demo"
                button.imagePosition = .imageLeading
                button.font = .systemFont(ofSize: 11, weight: .medium)
            } else {
                button.imagePosition = .imageOnly
            }
        }
        update()
    }

    private func update() {
        let (state, status, action, rates) = withObservationTracking {
            let state = model.linkState
            let rates: Rates? = state == .connected && options.showSpeeds ? (model.rates.last ?? .zero) : nil
            return (state, model.menuStatus, model.toggleTitle, rates)
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
        var label = "\(model.appName), \(status)"
        if let rates {
            label += ", download \(Rates.speed(rates.down)), upload \(Rates.speed(rates.up))"
        }
        item.button?.setAccessibilityLabel(label)
        item.button?.toolTip = label + "\nOption-click: \(action) · Right-click for more"
        speed = rates
        if state != lastState {
            let still = lastState == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            lastState = state
            animation?.cancel()
            if still { draw(state) } else { animate(to: state) }
        } else if animation == nil {
            draw(state)
        } else {
            show(mark)
        }
    }

    /// Move the drops from wherever they are now. While connecting, they keep reaching for each other.
    private func animate(to state: LinkState) {
        let reach = ShaxMenuIcon.reach
        animation = Task { [weak self] in
            while state == .connecting, !Task.isCancelled {
                await self?.move(to: reach.upperBound, pace: .milliseconds(80))
                await self?.move(to: reach.lowerBound, pace: .milliseconds(80))
            }
            await self?.move(to: state == .connected ? ShaxMenuIcon.steps : 0, pace: .milliseconds(16))
            guard !Task.isCancelled else { return }
            self?.animation = nil
            self?.draw(state)
        }
    }

    private func move(to target: Int, pace: Duration) async {
        while frame != target, !Task.isCancelled {
            frame += frame < target ? 1 : -1
            show(ShaxMenuIcon.image(frame: frame))
            try? await Task.sleep(for: pace)
        }
    }

    private func draw(_ state: LinkState) {
        switch state {
        case .disconnected, .lost: frame = 0
        case .connecting: frame = ShaxMenuIcon.reach.upperBound
        case .connected: frame = ShaxMenuIcon.steps
        }
        show(ShaxMenuIcon.image(for: state))
    }

    private func show(_ image: NSImage) {
        mark = image
        item.button?.image = ShaxMenuIcon.image(image, rates: speed)
    }

    func showConnection() { show(.connection) }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .leftMouseUp { return highlight() }
        switch MenuBarClick(right: event?.type == .rightMouseDown, modifiers: event?.modifierFlags ?? []) {
        case .context:
            panel.close()
            contextMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 3), in: sender)
        case .toggle:
            panel.close()
            toggle()
        case .panel:
            showPanel()
        }
    }

    func showPanel() {
        guard let button = item.button, let window = button.window else { return }
        if panel.isOpen { panel.close(); return }
        // Its window is as tall as the menu bar, so the panel clears the bar and not just the icon.
        let icon = window.frame
        let screen = (window.screen ?? .main)?.frame ?? icon
        panel.open(under: icon, in: screen, at: NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime)
        highlight()
    }

    /// The button clears its highlight when the mouse comes up, so set it again afterwards.
    private func highlight() {
        item.button?.highlight(panel.isOpen)
        Task { [weak self] in
            guard let self else { return }
            item.button?.highlight(panel.isOpen)
        }
    }

    // The panel can appear on any desktop, but shouldn't follow you to the next one, or into another app.
    @objc private func placeChanged() { panel.close() }

    private func show(_ page: Page?) {
        panel.close()
        if let page, model.panel == nil { model.page = page }
        openWindow()
        NSApp.activate()
    }

    /// Logging out, restarting and shutting down shouldn't wait for an answer. Span brings sharing back afterwards.
    private static var macIsRestarting: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }

    func confirmStopIfSharing(quitting: Bool) -> Bool {
        guard model.sharing, !model.isDemo, !(quitting && Self.macIsRestarting) else { return true }
        panel.close(animated: false)
        let alert = NSAlert()
        alert.messageText = quitting ? "Stop sharing and quit?" : "Stop sharing and disconnect?"
        alert.informativeText = "Restore each device’s router and DNS settings before disconnecting."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: quitting ? "Stop Sharing and Quit" : "Disconnect")
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc func toggle() {
        if model.empty || !model.hasEngine || model.panel != nil { show(.connection); return }
        guard model.canToggleConnection, confirmStopIfSharing(quitting: false) else { return }
        model.toggleConnection()
        if model.panel == .networkHelper { show(nil) }
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        @discardableResult
        func add(_ title: String, _ action: Selector, enabled: Bool = true) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
            return entry
        }

        if !model.empty {
            let title = model.connecting || model.recovering ? "Cancel Connecting" : model.operation ?? model.toggleTitle
            add(title, #selector(toggle), enabled: model.canToggleConnection)
            add("Locations", #selector(servers), enabled: model.panel == nil)
            menu.addItem(.separator())
        }
        add("Show Speeds in Menu Bar", #selector(toggleSpeeds)).state = options.showSpeeds ? .on : .off
        menu.addItem(.separator())
        add("Open \(model.appName)", #selector(openMain))
        add("Quit \(model.appName)", #selector(quit)).keyEquivalent = "q"
        return menu
    }

    @objc private func toggleSpeeds() { options.showSpeeds.toggle() }
    @objc private func openMain() { show(nil) }
    @objc private func servers() { show(.servers) }
    @objc private func quit() { NSApp.terminate(nil) }
}
