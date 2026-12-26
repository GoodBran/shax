import SwiftUI

struct PreferencesView: View {
    @Bindable var model: AppModel
    @State private var editingPort = false
    @State private var restores = LoginItem.enabled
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
        }
    }

    private var connection: some View {
        @Bindable var options = model.menuOptions
        return Pane {
            RowGroup {
                Toggle(isOn: Binding(get: { model.sharing || model.prefs.wholeMac }, set: { model.setWholeMac($0) })) {
                    HStack(spacing: 11) {
                        Image(systemName: "laptopcomputer").frame(width: 20).foregroundStyle(p.muted)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Use Span for this whole Mac")
                            Text(coverage).font(.system(size: 13)).foregroundStyle(p.muted)
                                .contentTransition(.opacity).smoothly(Motion.page, coverage)
                        }
                        Spacer()
                    }
                }.toggleStyle(.switch).disabled(model.busy || model.sharing).frame(height: 68)
                Line()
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
                }.buttonStyle(Tap()).disabled(model.busy || model.isDemo)
                Line()
                HStack(spacing: 11) {
                    Image(systemName: "network").frame(width: 20).foregroundStyle(p.muted)
                    Text("Local proxy")
                    Spacer()
                    CopyAddress(address: model.localAddress)
                    SymbolButton(symbol: "pencil", label: "Edit port", size: 13, background: p.wash) {
                        editingPort = true
                    }
                    .dimsWhenDisabled().disabled(model.busy)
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
                Line()
                Toggle(isOn: Binding(get: { restores }, set: { restore($0) })) {
                    HStack(spacing: 11) {
                        Image(systemName: "arrow.clockwise").frame(width: 20).foregroundStyle(p.muted)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Reconnect after a restart")
                            Text("Opens Span when you log in and brings back your connection and sharing")
                                .font(.system(size: 13)).foregroundStyle(p.muted)
                        }
                        Spacer()
                    }
                }.toggleStyle(.switch).frame(height: 68).disabled(!LoginItem.available)
            }
            .onAppear { restores = LoginItem.enabled }
            if !model.hasEngine { EngineNotice() }
        }
    }

    private func restore(_ on: Bool) {
        do { try LoginItem.set(on) } catch { model.report(error) }
        restores = LoginItem.enabled
    }

    private var coverage: String {
        if model.reconnecting { return "Reconnecting to the same server…" }
        if model.sharing { return "Always on while sharing" }
        return model.prefs.wholeMac
            ? "Turn off to use it only in apps you set up" : "Only apps you set up use the local proxy"
    }
}
