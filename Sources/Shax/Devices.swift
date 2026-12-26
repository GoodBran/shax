import SwiftUI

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
                    guard valid, !model.locked, !model.allowAllDevices, model.prefs.devices.count < 64,
                        model.prefs.devices.isEmpty || model.prefs.deviceNetwork == model.link
                    else { return }
                    model.prefs.deviceNetwork = model.link
                    model.prefs.devices.append(
                        Device(name: Subscription.displayName(name, fallback: "Device"), id: address))
                    dismiss()
                }.disabled(!valid || model.locked).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 420)
    }
}

struct SetupGuide: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connect a Device").font(.title2.bold())
            SharingArt(code: model.regionCode).frame(maxWidth: .infinity)
            step(
                1, "Reserve this Mac’s address",
                "Reserve this Mac’s IP on your router and keep it awake. For individual access, reserve the device’s IP too."
            )
            step(
                2, "Start Gateway",
                "Add the device or allow all devices on a trusted network. Then turn on sharing.")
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

struct SharingArt: View {
    let code: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Ellipse().stroke(p.accent.opacity(0.17 - Double(i) * 0.038), lineWidth: 1)
                    .frame(width: 180 + CGFloat(i) * 54, height: 45 + CGFloat(i) * 17).offset(y: 31)
            }
            Devices(code: code)
        }.frame(width: 254, height: 116)
    }
}
