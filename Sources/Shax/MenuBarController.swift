import AppKit
import SwiftUI

@MainActor
final class ShaxDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?

    func installMenuBar(model: AppModel, openWindow: OpenWindowAction) {
        guard menuBar == nil else { return }
        menuBar = MenuBarController(model: model) { openWindow(id: "main") }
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
/// Nothing monitors input globally or polls the proxy from the menu bar.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    let model: AppModel
    private var options: MenuBarOptions { model.menuOptions }
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let openWindow: () -> Void
    private var animation: Task<Void, Never>?
    private var frame = 0
    private var lastConnection: Bool?
    private var speed: Rates?

    init(model: AppModel, openWindow: @escaping () -> Void) {
        self.model = model
        self.openWindow = openWindow
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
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
        let (connected, status, rates) = withObservationTracking {
            let rates: Rates? = model.connected && options.showSpeeds ? (model.rates.last ?? .zero) : nil
            return (model.connected, model.menuStatus, rates)
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
        var label = "\(model.appName), \(status)"
        if let rates {
            label += ", download \(Rates.speed(rates.down)), upload \(Rates.speed(rates.up))"
        }
        item.button?.setAccessibilityLabel(label)
        item.button?.toolTip = label + "\nOption-click to \(connected ? "disconnect" : "connect") · Right-click for more"
        speed = rates
        let target = connected ? ShaxMenuIcon.steps : 0
        if lastConnection == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            animation?.cancel()
            draw(target)
        } else if lastConnection != connected {
            animation?.cancel()
            animation = Task { [weak self] in
                while let self, self.frame != target, !Task.isCancelled {
                    self.draw(self.frame + (connected ? 1 : -1))
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        } else {
            draw(frame)
        }
        lastConnection = connected
    }

    private func draw(_ value: Int) {
        frame = value
        item.button?.image = ShaxMenuIcon.image(frame: frame, rates: speed)
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        switch MenuBarClick(right: event?.type == .rightMouseUp, modifiers: event?.modifierFlags ?? []) {
        case .context:
            popover.performClose(nil)
            contextMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 3), in: sender)
        case .toggle:
            popover.performClose(nil)
            toggle()
        case .panel:
            showPanel()
        }
    }

    func showPanel() {
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        let view = QuickControls(
            model: model, options: options,
            toggle: { [weak self] in self?.toggle() },
            open: { [weak self] page in self?.show(page) })
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        button.highlight(true)
        hosting.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        item.button?.highlight(false)
        // Drop the chart and timeline, and start at the main panel next time.
        popover.contentViewController = nil
    }

    private func show(_ page: Page?) {
        popover.performClose(nil)
        if let page, model.panel == nil { model.page = page }
        openWindow()
        NSApp.activate()
    }

    func confirmStopIfSharing(quitting: Bool) -> Bool {
        guard model.sharing, !model.isDemo else { return true }
        popover.performClose(nil)
        let alert = NSAlert()
        alert.messageText = quitting ? "Stop Gateway and quit?" : "Stop Gateway and disconnect?"
        alert.informativeText = "Restore each device’s router and DNS settings before disconnecting."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: quitting ? "Stop Sharing and Quit" : "Stop Sharing")
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc func toggle() {
        if model.empty || !model.hasEngine || model.panel != nil { show(.connection); return }
        guard model.canToggleConnection, confirmStopIfSharing(quitting: false) else { return }
        model.setConnected(!model.connected)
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
            add(model.operation ?? model.toggleTitle, #selector(toggle), enabled: model.canToggleConnection)
            add("Locations…", #selector(servers), enabled: model.panel == nil)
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
