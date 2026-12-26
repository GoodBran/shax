import ServiceManagement
import ShaxKit
import SwiftUI

/// Opening the app and using only the local proxy never register a background service.
@MainActor
enum NetworkHelper {
    static let service = SMAppService.daemon(plistName: HelperService.plist)
    static var enabled: Bool { service.status == .enabled }

    static func register() throws {
        let bundle = Bundle.main.bundleURL
        guard bundle.deletingLastPathComponent().path == "/Applications" else {
            throw Problem("Move Span to Applications and reopen it before setting up the helper.")
        }
        try Distribution.verify(
            bundle.appending(path: "Contents/Helpers/ShaxGuard"),
            against: Distribution.requirement(for: .guardTool))
        if service.status == .enabled || service.status == .requiresApproval { return }
        do { try service.register() } catch {
            guard service.status == .requiresApproval || service.status == .enabled else {
                throw Problem(
                    "macOS couldn’t register the network helper (\((error as NSError).code)). Reinstall Span in Applications."
                )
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

    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(spacing: 12) {
            Text("\(n)").font(.system(size: 13, weight: .semibold)).foregroundStyle(p.accent)
                .frame(width: 25, height: 25).background(p.accent.opacity(0.11), in: Circle())
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }.frame(minHeight: 44)
    }

    var body: some View {
        VStack(spacing: 16) {
            ZStack(alignment: .bottomTrailing) {
                AppMark(size: 81)
                Image(systemName: verified ? "checkmark.shield.fill" : "lock.shield.fill")
                    .font(.system(size: 37)).symbolRenderingMode(.palette).foregroundStyle(
                        .white, verified ? p.green : Color.azure
                    )
                    .shadow(color: Color(0x213D65, alpha: 0.16), radius: 3, y: 2).offset(x: 10, y: 4)
            }.padding(.top, 5)
            Text(verified ? "Network Helper is ready" : "Set up Network Helper")
                .font(.system(size: 26, weight: .semibold)).tracking(-0.55)
            Text("Span needs it to cover your whole Mac and to share with other devices. It changes network settings only while you’re connected.")
                .lineSpacing(3).multilineTextAlignment(.center).foregroundStyle(p.muted).frame(width: 426)
            if !verified && status != .enabled {
                RowGroup {
                    step(1, "Allow Span in Login Items & Extensions in System Settings.")
                    step(2, "Return to Span to check the helper, then connect.")
                }
            }
            if let message { Text(message).foregroundStyle(p.muted).multilineTextAlignment(.center) }
            if busy { ProgressView("Checking helper…").controlSize(.small) }
            HStack(spacing: 12) {
                if status == .enabled || status == .requiresApproval {
                    Action(name: "Remove Helper", enabled: !busy && !model.busy && !model.connected) { confirmingRemoval = true }
                }
                if verified {
                    Action(name: "Done", kind: .primary, wide: 100) { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Action(name: "Later") { dismiss() }.keyboardShortcut(.cancelAction)
                    Action(name: actionTitle, kind: .primary, enabled: !busy && !model.busy) {
                        Task { await setUp() }
                    }.keyboardShortcut(.defaultAction)
                }
            }
            Text(
                model.connected && status == .enabled
                    ? "Disconnect before removing the helper." : "Setup leaves your connection unchanged.").font(.system(size: 12.5)).foregroundStyle(p.muted)
        }.spanSheet()
            .alert("Remove the network helper?", isPresented: $confirmingRemoval) {
                Button("Remove", role: .destructive) { Task { await remove() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You’ll need to set it up again to use Span for this whole Mac or to share it.")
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
        default: "Set Up"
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
            if status == .enabled {
                await verify()
            } else if status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else {
                message = "Open Login Items & Extensions in System Settings to allow Span."
            }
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
            message = "Span couldn’t reach its helper. Remove it here and set it up again."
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
