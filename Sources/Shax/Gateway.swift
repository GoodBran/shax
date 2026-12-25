import ShaxKit
import SwiftUI

struct GatewayView: View {
    @Bindable var model: AppModel
    @State private var confirmStart = false
    @State private var confirmEnd = false
    @State private var confirmClear = false
    private var newNetwork: Bool {
        !offline && model.prefs.deviceNetwork != model.link && !model.prefs.devices.isEmpty
    }
    private var offline: Bool { model.link?.privateLAN != true }
    private var sharingControls: some View {
        RowGroup {
            HStack(spacing: 12) {
                Image(systemName: "personalhotspot").font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.tint).frame(width: 38, height: 38)
                    .background(.tint.opacity(0.09), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Share This Mac’s Connection").font(.system(size: 14, weight: .semibold))
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Share This Mac’s Connection",
                       isOn: Binding(get: { model.sharing }, set: { changeSharing($0) }))
                    .toggleStyle(.switch).labelsHidden().disabled(model.busy)
            }
            .padding(.vertical, 14)
            Divider()
            HStack(spacing: 10) {
                RowTitle(title: "Router & DNS", symbol: "wifi.router")
                Spacer(minLength: 0)
                if model.link?.privateLAN == true {
                    CopyAddress(address: model.address)
                } else {
                    Text("Unavailable").foregroundStyle(.secondary)
                }
                Button("Refresh Address", systemImage: "arrow.clockwise") { model.readNetwork() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .disabled(model.locked).help("Refresh this Mac’s address")
            }
            .frame(minHeight: 49)
        }
    }

    private var deviceAccess: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Device Access").font(.headline)
                InfoButton(title: "Device Access", text: "Allow only trusted devices. Reserve their IPv4 addresses on your router. An IP address alone can’t verify a device’s identity.")
                Spacer()
                if model.connected { EditingLock() }
            }
            .padding(.horizontal, 4)
            RowGroup {
                ForEach($model.prefs.devices) { $device in
                    HStack(spacing: 12) {
                        Image(systemName: device.symbol).foregroundStyle(.secondary).frame(width: 21)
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
                    }.frame(minHeight: 46)
                    Divider().padding(.leading, 33)
                }
                Button("Add Device…", systemImage: "plus") { model.panel = .addDevice }
                    .buttonStyle(.borderless).foregroundStyle(.tint).dimsWhenDisabled().frame(minHeight: 46)
                    .disabled(model.locked || offline || newNetwork || model.prefs.devices.count >= 64)
            }
            if model.isDemo {
                FieldHint(text: "Simulated devices only. Leave your router and DNS settings unchanged.")
            } else if offline {
                FieldHint(text: "Connect to a private Wi-Fi or Ethernet network.")
            } else if newNetwork {
                HStack(spacing: 12) {
                    FieldHint(text: "These devices belong to another network. Reconnect to it, or remove them to set up this one.")
                    Spacer(minLength: 0)
                    Button("Remove All…") { confirmClear = true }.disabled(model.locked)
                }
            } else if model.sharing {
                FieldHint(text: "Keep this Mac awake. Restore each device’s router and DNS before disconnecting.")
            }
        }
    }

    private var status: String {
        if let operation = model.operation { return operation }
        if model.sharing {
            return model.connectedCount == 1 ? "1 device allowed" : "\(model.connectedCount) devices allowed"
        }
        if model.connected { return "Disconnect before sharing" }
        if model.empty { return "Add a subscription to share" }
        if model.link?.privateLAN != true { return "Private Wi-Fi or Ethernet required" }
        if model.clients.isEmpty { return "Allow a device to start" }
        return "Off"
    }

    private func changeSharing(_ on: Bool) {
        if model.isDemo && (!on || !model.connected) {
            model.setConnected(on, share: on)
        } else if !on {
            confirmEnd = true
        } else if model.empty {
            model.page = .subscriptions
            model.panel = .addSubscription
        } else if model.connected {
            model.problem = "Disconnect in Connection first, then enable Gateway."
        } else if model.clients.isEmpty {
            if !newNetwork && model.link?.privateLAN == true && model.prefs.devices.isEmpty {
                model.panel = .addDevice
            } else {
                model.problem = "Allow a device on the current private network first."
            }
        } else {
            confirmStart = true
        }
    }

    var body: some View {
        Pane {
            sharingControls
            deviceAccess
        }
        .toolbar {
            if !model.isDemo {
                Button("Setup Guide", systemImage: "book") { model.panel = .deviceSetup }
                    .labelStyle(.titleAndIcon).help("How to connect a device")
            }
        }
        .onAppear { model.readNetwork() }
        .alert("Start Gateway on \(model.address)?", isPresented: $confirmStart) {
            Button("Cancel", role: .cancel) {}
            Button("Connect and Share") { model.setConnected(true, share: true) }
        } message: {
            Text(
                "Use only on a trusted network. Shax starts TUN, sets DNS, enables IPv4 forwarding and adds temporary firewall rules.\n\nAllow only \(model.clients.joined(separator: ", ")). An IP address can’t verify identity. IPv6 may still use the original router."
            )
        }
        .confirmStopSharing(model, when: $confirmEnd)
        .alert("Remove all devices?", isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Remove All", role: .destructive) { model.prefs.devices.removeAll() }
        } message: {
            Text("Add them again if you return to the previous network.")
        }
    }
}

struct AddDevice: View {
    let model: AppModel
    @State private var name = ""
    @State private var input = ""
    @Environment(\.dismiss) private var dismiss

    private var address: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var example: String {
        let parts = model.address.split(separator: ".")
        return parts.count == 4 ? parts.dropLast().joined(separator: ".") + ".x" : "192.168.1.x"
    }
    private var valid: Bool {
        model.link?.accepts(address) == true && !model.prefs.devices.contains { $0.id == address }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetTitle(title: "Add Device", symbol: "personalhotspot", tint: .green)
            Form {
                TextField("Name", text: $name, prompt: Text("Optional"))
                TextField("IPv4 Address", text: $input, prompt: Text(example))
            }.formStyle(.columns)
            if model.prefs.devices.contains(where: { $0.id == address }) {
                FieldHint(text: "This address is already on the list.")
            } else if !address.isEmpty && !valid {
                FieldHint(text: "Use the device’s own IPv4 address on this Mac’s network.")
            } else {
                FieldHint(text: "Reserve this address for the device on your router.")
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    model.prefs.deviceNetwork = model.link
                    model.prefs.devices.append(Device(name: Subscription.displayName(name, fallback: "Device"), id: address))
                    dismiss()
                }.disabled(!valid || model.locked).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 420)
    }
}

struct RouteDiagram: View {
    let model: AppModel
    var body: some View {
        HStack(spacing: 0) {
            node(
                model.clients.isEmpty ? "Device" : model.clients.count == 1 ? "1 device" : "\(model.clients.count) devices",
                symbol: "ipad.and.iphone"
            ) {
                ZStack(alignment: .bottomTrailing) {
                    Display(width: 54, height: 69, radius: 6)
                    Display(width: 24, height: 49, radius: 5)
                        .overlay(alignment: .top) {
                            Capsule().fill(.black).frame(width: 7, height: 2).padding(.top, 3)
                        }
                        .offset(x: 11, y: 2)
                }.offset(x: -5)
            }
            link(active: model.connectedCount > 0)
            node("This Mac", symbol: "laptopcomputer") {
                VStack(spacing: 0) {
                    Display(width: 100, height: 65, radius: 5)
                        .overlay(alignment: .top) {
                            UnevenRoundedRectangle(bottomLeadingRadius: 1, bottomTrailingRadius: 1)
                                .fill(.black).frame(width: 14, height: 4)
                        }
                    Capsule()
                        .fill(
                            .linearGradient(
                                colors: [.gray, .white, .gray, .white, .gray],
                                startPoint: .leading, endPoint: .trailing)
                        )
                        .frame(width: 115, height: 4)
                        .overlay(alignment: .top) { Capsule().fill(.gray).frame(width: 19, height: 1.5) }
                }
            }
            link(active: model.sharing)
            node(model.selected?.city ?? "No server", symbol: "mappin.and.ellipse") {
                if model.header == .skyline, let server = model.selected {
                    Cityscape(city: server.city).frame(width: 144)
                } else if model.header == .globe {
                    Globe().frame(width: 122, height: 82)
                } else {
                    RouteSymbol(symbol: "server.rack", size: 62)
                }
            }
        }
        .padding(.horizontal, 14)
        .opacity(model.sharing ? 1 : 0.84)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            model.sharing
                ? "\(model.connectedCount) devices through this Mac to \(model.selected?.city ?? "the proxy")"
                : "Sharing is off")
    }

    private func node<Content: View>(_ name: String, symbol: String, @ViewBuilder artwork: () -> Content)
        -> some View
    {
        VStack(spacing: 6) {
            Group {
                if model.header != .skyline && model.header != .globe {
                    RouteSymbol(symbol: symbol, size: 62)
                } else {
                    artwork()
                }
            }
            .frame(width: 124, height: 82)
            Text(name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
        }
        .frame(width: 124)
    }

    private func link(active: Bool) -> some View {
        HStack(spacing: 2) {
            GeometryReader { geo in
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 3))
                    p.addLine(to: CGPoint(x: geo.size.width, y: 3))
                }.stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.5, 6]))
            }.frame(height: 6)
            Image(systemName: "chevron.right").font(.caption.bold())
        }
        .foregroundStyle(active ? Color.accentColor : Color.secondary.opacity(0.45))
        .offset(y: -10)
    }
}

// Small vector illustrations stay sharp at every backing scale.
private struct Display: View {
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat
    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .blue, .cyan], startPoint: .bottomLeading, endPoint: .topTrailing)
            Ellipse()
                .fill(.linearGradient(colors: [.white, .cyan, .blue], startPoint: .top, endPoint: .bottom))
                .frame(width: width * 1.8, height: height * 0.9)
                .rotationEffect(.degrees(-38)).offset(x: -width * 0.42, y: -height * 0.2)
            Ellipse()
                .fill(
                    .linearGradient(colors: [.white, .blue, .indigo], startPoint: .topLeading, endPoint: .bottom)
                )
                .frame(width: width * 1.6, height: height * 0.83)
                .rotationEffect(.degrees(-37)).offset(x: width * 0.23, y: height * 0.47)
        }
        .frame(width: width, height: height)
        .clipShape(.rect(cornerRadius: radius))
        .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.black, lineWidth: 2.6))
        .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.gray, lineWidth: 0.7))
        .shadow(color: .black.opacity(0.13), radius: 3, y: 3)
    }
}

struct SetupGuide: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connect a Device").font(.title2.bold())
            RouteDiagram(model: model)
            step(
                1, "Reserve both addresses",
                "On your router, reserve this Mac’s IP and the device’s own IP using DHCP. Keep this Mac awake.")
            step(
                2, "Start Gateway",
                "Add the device in Gateway, allow access and turn on sharing.")
            step(
                3, "Set Router and DNS",
                "Once sharing starts, enter this Mac’s address in both fields. Keep the device’s IP and subnet mask.")
            if model.link?.privateLAN == true {
                LabeledContent("Router & DNS") { CopyAddress(address: model.address) }
                    .padding(.leading, 36)
            } else {
                FieldHint(text: "Connect this Mac to a private Wi-Fi or Ethernet network first.")
            }
            FieldHint(text: "Restore the original settings before stopping Gateway. IPv6 can bypass this Mac.")
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 500)
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)").font(.headline).foregroundStyle(.tint)
                .frame(width: 24, height: 24).background(.tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
