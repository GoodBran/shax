import ShaxKit
import SwiftUI

struct GatewayView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }
    @State private var confirmEnd = false
    @State private var confirmClear = false
    private var newNetwork: Bool {
        !offline && !model.allowAllDevices && model.prefs.deviceNetwork != model.link && !model.prefs.devices.isEmpty
    }
    private var offline: Bool { model.link?.privateLAN != true }
    @ViewBuilder private var deviceList: some View {
        ForEach($model.prefs.devices) { $device in
            HStack(spacing: 12) {
                Badge(symbol: device.symbol, size: 36)
                    .accessibilityHidden(true)
                Text(device.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(device.id).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                Toggle("Allow \(device.name)", isOn: $device.allowed)
                    .toggleStyle(.switch).labelsHidden().disabled(offline || newNetwork || model.locked)
                Button("Remove \(device.name)", systemImage: "minus.circle") {
                    let id = device.id
                    model.prefs.devices.removeAll { $0.id == id }
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .foregroundStyle(.secondary).dimsWhenDisabled().disabled(model.locked)
                .help("Remove \(device.name)")
            }.frame(minHeight: 58)
            Divider().padding(.leading, 33)
        }
        Button("Add Device…", systemImage: "plus") { model.panel = .addDevice }
            .buttonStyle(.borderless).foregroundStyle(.tint).dimsWhenDisabled().frame(minHeight: 58)
            .disabled(model.locked || offline || newNetwork || model.prefs.devices.count >= 64)
    }

    var body: some View {
        VStack(spacing: 0) {
            TitleBar(model: model, title: model.gatewayStep == .devices ? "Selected Devices" : "Gateway")
            Group {
                if model.sharing {
                    active
                } else if model.empty {
                    AddPrompt(model: model)
                } else {
                    switch model.gatewayStep {
                    case .access: access
                    case .devices: devices
                    case .review: review
                    }
                }
            }.frame(maxWidth: 740, maxHeight: .infinity, alignment: .top)
                .padding(.horizontal, 41).padding(.top, 11).padding(.bottom, 27)
        }
        .onAppear { model.readNetwork() }
        .onChange(of: model.link) { model.gatewayStep = .access }
        .onChange(of: model.connected) {
            model.gatewayStep = .access
            model.readNetwork()
        }
        .confirmStopSharing(model, when: $confirmEnd)
        .alert("Remove all devices?", isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Remove All", role: .destructive) { if !model.locked { model.prefs.devices.removeAll() } }
        } message: {
            Text("Add them again if you return to the previous network.")
        }
    }

    private func option(_ all: Bool, _ title: String, _ note: String) -> some View {
        HStack(spacing: 14) {
            Button {
                model.allowAllDevices = all
            } label: {
                HStack(spacing: 14) {
                    Choice(selected: model.allowAllDevices == all)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 15.5, weight: .medium))
                        Text(note).foregroundStyle(p.muted).font(.system(size: 13.5))
                    }
                    Spacer(minLength: 0)
                }
            }.buttonStyle(Tap()).accessibilityAddTraits(model.allowAllDevices == all ? .isSelected : [])
                .disabled(model.locked || offline)
            if !all {
                Action(name: "Choose…", kind: .text, enabled: !model.locked && !offline) {
                    model.allowAllDevices = false
                    model.gatewayStep = .devices
                }
            }
        }.frame(height: 77)
    }

    private var network: String {
        guard let link = model.link, let subnet = link.subnetCIDR else { return "Private network required" }
        return "\(link.interface)  ·  \(subnet)"
    }
    private var saved: String {
        if newNetwork { return "Your saved list belongs to another network." }
        guard let link = model.link, model.prefs.deviceNetwork == link else { return "Choose at least one device." }
        let count = model.prefs.devices.filter { $0.allowed && link.accepts($0.id) }.count
        return count == 0
            ? "Choose at least one device." : "\(count) saved address\(count == 1 ? "" : "es") on this network"
    }
    private var hint: String {
        if model.connected { return "Disconnect before changing access or starting Gateway." }
        if offline { return "Connect to a private Wi-Fi or Ethernet network, then refresh the address." }
        if model.allowAllDevices { return "Your saved device list stays available when you switch back." }
        return "Reserve the selected IP addresses on your router before sharing."
    }

    private var access: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Headline(
                    title: "Share this connection",
                    sub:
                        "Let other devices on your local network use this Mac’s \(Regions.name(model.regionCode)) connection."
                )
                Spacer()
                SharingArt(code: model.regionCode)
            }.frame(height: 126)
            HStack {
                Text("Who can connect?").font(.system(size: 16, weight: .semibold))
                Spacer()
                if !model.isDemo {
                    Button("Setup Guide") { model.panel = .deviceSetup }.buttonStyle(.link)
                }
            }.padding(.top, 26).padding(.bottom, 11)
            RowGroup {
                option(false, "Selected devices", saved)
                Line().padding(.leading, 33)
                option(
                    true, "All devices on this network",
                    offline
                        ? "Includes guests on the same subnet."
                        : "Includes guests on \(model.link?.subnetCIDR ?? "this network").")
            }
            Label(hint, systemImage: model.connected ? "lock.fill" : "info.circle")
                .foregroundStyle(p.muted).font(.system(size: 13)).padding(.top, 14)
            Spacer(minLength: 14)
            HStack(spacing: 10) {
                Text(network).foregroundStyle(p.muted)
                SymbolButton(symbol: "arrow.clockwise", label: "Refresh address", size: 13, action: model.readNetwork)
                    .dimsWhenDisabled().disabled(model.locked)
                Spacer()
                Action(name: "Cancel", perform: model.back)
                if model.connected {
                    Action(name: "Disconnect to Edit", kind: .primary, enabled: !model.busy) {
                        model.setConnected(false)
                    }
                } else {
                    Action(
                        name: "Review Access", kind: .primary,
                        enabled: !offline && !model.busy && model.gatewayAccess != .off && model.canToggleConnection
                    ) {
                        model.readNetwork()
                        if model.gatewayAccess != .off { model.gatewayStep = .review }
                    }
                }
            }
        }
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 16) {
            Headline(
                title: "Choose devices",
                sub: "Use each device’s reserved IPv4 address. An address alone can’t verify identity.")
            if newNetwork {
                HStack {
                    FieldHint(text: "Reconnect to the previous network or remove its devices to set up this one.")
                    Spacer()
                    Button("Remove All…") { confirmClear = true }.disabled(model.locked)
                }
            }
            ScrollView { RowGroup { deviceList } }.scrollBounceBehavior(.basedOnSize)
            HStack {
                Text("\(model.clients.count) of \(model.prefs.devices.count) selected").foregroundStyle(p.muted)
                Spacer()
                Action(name: "Done", kind: .primary, wide: 99) { model.gatewayStep = .access }
            }
        }.padding(.top, 10)
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 15) {
            Headline(
                title: "Ready to share?", sub: "Gateway uses TUN while sharing. Span keeps your saved connection mode.")
            RowGroup {
                Detail(
                    name: "Location",
                    value:
                        "\(Regions.name(model.regionCode))  ·  \(model.serverLine)",
                    symbol: "map", height: 46)
                Line()
                Detail(name: "Network", value: network, symbol: "network", height: 46)
                Line()
                Detail(name: "This Mac", value: model.address, symbol: "laptopcomputer", height: 46)
                Line()
                if model.allowAllDevices {
                    Detail(name: "Access", value: "All devices on this network", symbol: "person.2", height: 46)
                } else {
                    HStack {
                        Label("Selected devices", systemImage: "person.2")
                        Spacer()
                        ScrollView(.horizontal) {
                            Text(model.clients.joined(separator: ", ")).foregroundStyle(p.muted).textSelection(.enabled)
                        }.fixedSize(horizontal: false, vertical: true)
                    }.frame(height: 46)
                }
            }
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: model.allowAllDevices ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .foregroundStyle(model.allowAllDevices ? Color.orange : p.accent).font(.system(size: 18))
                VStack(alignment: .leading, spacing: 5) {
                    Text(
                        model.allowAllDevices
                            ? "Guests can use this connection." : "Access follows the saved IP addresses."
                    ).fontWeight(.semibold)
                    Text(
                        model.isDemo
                            ? "Simulated network only. Leave your device settings unchanged."
                            : "Use a trusted network. Keep this Mac awake. Span sets DNS, enables IPv4 forwarding and adds temporary firewall rules. IPv6 can bypass this Mac."
                    )
                    .foregroundStyle(p.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            HStack {
                Action(name: "Change Access", kind: .text, perform: model.back)
                Spacer()
                Action(name: "Cancel") { model.page = .connection }
                Action(
                    name: model.operation ?? "Start Sharing", kind: .primary,
                    enabled: model.canToggleConnection && !model.busy && !model.connected
                        && model.gatewayAccess != .off && !offline
                ) {
                    model.setConnected(true, share: true)
                }
            }
        }.padding(.top, 9)
    }

    private var active: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        MergeMark(state: .connected, size: 30)
                        Text("Sharing via \(Regions.name(model.regionCode))").font(.system(size: 26, weight: .semibold))
                            .tracking(-0.55).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    Text(model.gatewayStatus).foregroundStyle(p.muted).font(.system(size: 15))
                }
                Spacer()
                SharingArt(code: model.regionCode)
            }.frame(height: 119)
            Text(model.isDemo ? "Simulated devices" : "On each device").font(.system(size: 17, weight: .semibold))
                .padding(.top, 22).padding(.bottom, 7)
            Text(
                model.isDemo
                    ? "These are sample addresses. Leave your device settings unchanged."
                    : "Set both fields to this Mac’s address. Keep the device’s own IP and subnet mask."
            )
            .foregroundStyle(p.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                ForEach(["Router", "DNS Server"], id: \.self) { name in
                    VStack(alignment: .leading, spacing: 9) {
                        Label(name, systemImage: name == "Router" ? "wifi.router" : "network")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(p.accent)
                        Text(model.address).font(.system(size: 27, weight: .semibold, design: .rounded))
                            .monospacedDigit().textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.8)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(19).paper()
                }
            }.padding(.vertical, 19)
            if !model.isDemo {
                Label("Restore both settings on each device before you stop sharing.", systemImage: "info.circle")
                    .font(.system(size: 13)).foregroundStyle(p.muted)
            }
            Spacer(minLength: 14)
            HStack {
                Text(network).foregroundStyle(p.muted)
                Spacer()
                if !model.isDemo { Action(name: "Setup Guide", kind: .text) { model.panel = .deviceSetup } }
                Action(name: "Stop Sharing…", kind: .strong, enabled: !model.busy) { confirmEnd = true }
            }
        }
    }
}
