import ShaxKit
import SwiftUI

struct PreferencesView: View {
    @Bindable var model: AppModel
    @State private var confirm = false
    @State private var editingPort = false
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }
    private let tabs: [Page] = [.settings, .subscriptions, .rules]
    @State private var lastTab = Page.settings
    /// Stay on the same tab while another page covers this one.
    private var tab: Page { model.page.flatMap { tabs.contains($0) ? $0 : nil } ?? lastTab }

    var body: some View {
        VStack(spacing: 0) {
            TitleBar(model: model, title: "Settings")
            Tabs(
                names: ["Connection", "Subscriptions", "Rules"],
                selected: tabs.firstIndex(of: tab) ?? 0, width: 128
            ) {
                // Choosing Subscriptions again goes back to the list.
                if tabs[$0] == tab { model.openFeed = nil }
                model.page = tabs[$0]
            }.padding(.top, 4).padding(.bottom, 17)
            Pager(pages: tabs, current: tab) { page in
                switch page {
                case .subscriptions: SubscriptionsView(model: model)
                case .rules: RulesView(model: model)
                default: connection
                }
            }.onChange(of: tab, initial: true) { lastTab = tab }
            if model.connected {
                HStack {
                    Label(
                        model.sharing
                            ? "Stop sharing to edit network settings." : "Disconnect to edit network settings.",
                        systemImage: "lock.fill"
                    )
                    .foregroundStyle(p.muted).font(.system(size: 13))
                    Spacer()
                    Action(name: model.toggleTitle, kind: .text, enabled: !model.busy) {
                        if model.sharing { confirm = true } else { model.setConnected(false) }
                    }
                }.frame(maxWidth: 720).padding(.horizontal, 39).padding(.bottom, 13)
            }
        }.confirmStopSharing(model, when: $confirm)
    }

    private var connection: some View {
        @Bindable var options = model.menuOptions
        return Pane {
            Text("Proxy mode").font(.system(size: 17, weight: .semibold))
            RowGroup {
                mode(.tun, "shield", "Route this Mac through a virtual interface. Disconnect other VPNs first.")
                Line().padding(.leading, 51)
                mode(.system, "network", "Use the proxy for apps that follow macOS network settings.")
                Line().padding(.leading, 51)
                mode(
                    .local, "point.3.connected.trianglepath.dotted",
                    "Only use the proxy in apps you configure yourself.")
            }.smoothly(Motion.page, model.mode)
            RowGroup {
                Button {
                    model.panel = .networkHelper
                } label: {
                    HStack(spacing: 11) {
                        Detail(
                            name: "Network Helper",
                            value: model.isDemo ? "Simulated" : model.helperEnabled ? "Enabled" : "Set Up",
                            symbol: "shield", height: 47)
                        if !model.isDemo { NextArrow() }
                    }
                }.buttonStyle(Tap()).disabled(model.locked || model.isDemo)
                Line()
                HStack(spacing: 11) {
                    Image(systemName: "network").frame(width: 20).foregroundStyle(p.muted)
                    Text("Local proxy port")
                    Spacer()
                    CopyAddress(address: model.localAddress)
                    SymbolButton(symbol: "pencil", label: "Edit port", size: 13, background: p.wash) {
                        editingPort = true
                    }
                    .dimsWhenDisabled().disabled(model.locked)
                    .popover(isPresented: $editingPort) { PortEditor(model: model) }
                }.frame(height: 47)
                Line()
                Toggle(isOn: $options.showSpeeds) {
                    HStack(spacing: 11) {
                        Image(systemName: "menubar.rectangle").frame(width: 20).foregroundStyle(p.muted)
                        Text("Show speeds in menu bar")
                        Spacer()
                    }
                }.toggleStyle(.switch).frame(height: 47)
            }
            if !model.hasEngine { EngineNotice() }
        }
    }

    private func mode(_ mode: Mode, _ icon: String, _ note: String) -> some View {
        let active = model.mode == mode
        return Button {
            model.prefs.mode = mode
        } label: {
            HStack(spacing: 14) {
                Badge(symbol: icon, color: active ? p.accent : p.muted, size: 37)
                VStack(alignment: .leading, spacing: 3) {
                    Text(mode.rawValue).font(.system(size: 15, weight: .medium))
                    Text(note).font(.system(size: 13)).foregroundStyle(p.muted).fixedSize(
                        horizontal: false, vertical: true)
                }
                Spacer()
                Choice(selected: active)
            }.frame(minHeight: 63)
        }.buttonStyle(Tap()).disabled(model.locked).accessibilityAddTraits(active ? .isSelected : []).help(
            mode.explanation)
    }
}
