import ServiceManagement
import ShaxKit
import SwiftUI

/// Opening the app and using Local Proxy never register a background service.
@MainActor
enum NetworkHelper {
    static let service = SMAppService.daemon(plistName: HelperService.plist)
    static var enabled: Bool { service.status == .enabled }

    static func register() throws {
        let bundle = Bundle.main.bundleURL
        guard bundle.deletingLastPathComponent().path == "/Applications" else {
            throw Problem("Move Shax to Applications and reopen it before setting up the helper.")
        }
        try Distribution.verify(
            bundle.appending(path: "Contents/Helpers/ShaxGuard"),
            against: Distribution.requirement(for: .guardTool))
        if service.status == .enabled || service.status == .requiresApproval { return }
        do { try service.register() }
        catch {
            guard service.status == .requiresApproval || service.status == .enabled else {
                throw Problem("macOS couldn’t register the network helper (\((error as NSError).code)). Reinstall Shax in Applications.")
            }
        }
    }
}

struct NetworkHelperSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var status = NetworkHelper.service.status
    @State private var message: String?
    @State private var busy = false
    @State private var verified = false
    @State private var confirmingRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetTitle(title: "Network Helper", symbol: "shield.lefthalf.filled")
            if verified {
                Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Shax can now connect without asking for your administrator password each time.")
            } else if status == .requiresApproval {
                Text("Allow Shax under **Login Items & Extensions** in System Settings. Return here to check the helper.")
            } else if status != .enabled {
                Text("Approve Shax once to use TUN, System Proxy and Gateway. The helper restores your network settings when you disconnect.")
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            if busy { ProgressView("Checking helper…").controlSize(.small) }
            HStack {
                if status == .enabled || status == .requiresApproval {
                    Button("Remove…") { confirmingRemoval = true }
                        .disabled(busy || model.locked)
                }
                Spacer()
                if verified {
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(actionTitle) { Task { await setUp() } }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(busy || model.locked)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 364, alignment: .leading).padding(24)
        .alert("Remove the network helper?", isPresented: $confirmingRemoval) {
            Button("Remove", role: .destructive) { Task { await remove() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You’ll need to set it up again to use TUN, System Proxy or Gateway.")
        }
        .task {
            if status == .enabled { await verify() }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard !busy, status != NetworkHelper.service.status else { continue }
                update()
                if status == .enabled { await verify() }
            }
        }
    }

    private var actionTitle: String {
        switch status {
        case .enabled: "Check Again"
        case .requiresApproval: "Open System Settings"
        default: "Set Up…"
        }
    }

    private func update() {
        status = NetworkHelper.service.status
        model.helperEnabled = status == .enabled
        verified = false
        message = nil
    }

    private func setUp() async {
        do {
            try NetworkHelper.register()
            update()
            if status == .enabled { await verify() }
            else if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            else { message = "Open Login Items & Extensions in System Settings to allow Shax." }
        } catch { message = error.localizedDescription }
    }

    private func verify() async {
        busy = true
        defer { busy = false }
        message = nil
        do {
            let channel = try NetworkSession()
            defer { channel.release() }
            try await channel.check()
            verified = true
        } catch {
            message = "Shax couldn’t reach its helper. Remove it here and set it up again."
        }
    }

    private func remove() async {
        busy = true
        defer { busy = false }
        do {
            try await NetworkHelper.service.unregister()
            update()
        } catch { message = "macOS couldn’t remove the helper. Check Login Items & Extensions in System Settings." }
    }
}
