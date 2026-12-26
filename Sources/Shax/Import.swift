import ShaxKit
import SwiftUI
import UniformTypeIdentifiers

struct AddSubscription: View {
    let model: AppModel
    @State private var name = ""
    @State private var link = ""
    @State private var localFile: URL?
    @State private var chooseFile = false
    @State private var refresh = Refresh.daily
    @State private var errorText: String?
    @State private var importing: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, file: URL? = nil) {
        self.model = model
        _localFile = State(initialValue: file)
    }

    private var trimmedLink: String { link.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var url: URL? { Subscription.validatedURL(link) }
    private var suggestedName: String? {
        url?.host ?? localFile?.deletingPathExtension().lastPathComponent ?? (isShare ? "Server" : nil)
    }
    private var valid: Bool { url != nil || localFile != nil || isShare }
    private var isShare: Bool {
        guard let scheme = trimmedLink.split(separator: ":", maxSplits: 1).first else { return false }
        return trimmedLink.contains("://")
            && ["ss", "ssr", "trojan", "vmess", "vless", "tuic", "hy2", "hysteria2", "hysteria", "anytls"].contains(
                scheme.lowercased())
    }
    @State private var pending: Subscription?
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Headline(title: "Add a subscription", sub: "Use a link or a configuration file from a provider you trust.")
            if pending == nil {
                Tabs(names: ["Link", "File"], selected: localFile == nil ? 0 : 1, width: 96) { i in
                    errorText = nil
                    if i == 1 { chooseFile = true } else { localFile = nil }
                }.disabled(model.busy)
            }
            RowGroup {
                HStack(spacing: 12) {
                    Badge(symbol: localFile == nil ? "link" : "doc")
                    VStack(alignment: .leading, spacing: 6) {
                        Text(localFile == nil ? (isShare ? "Server link" : "Subscription link") : "Configuration file")
                            .fontWeight(.medium)
                        if let localFile {
                            Text(localFile.lastPathComponent).foregroundStyle(p.muted).lineLimit(1).truncationMode(
                                .middle)
                        } else if pending != nil {
                            Text(url?.host ?? "Server link").foregroundStyle(p.muted).lineLimit(1).truncationMode(
                                .middle)
                        } else {
                            SecureField("HTTPS subscription or server link", text: $link).textFieldStyle(.plain)
                                .onChange(of: link) { errorText = nil }
                        }
                    }
                    Spacer()
                    if pending != nil {
                        Action(name: "Change", kind: .text) {
                            pending = nil
                            errorText = nil
                        }
                    } else if localFile != nil {
                        Action(name: "Choose", kind: .text) { chooseFile = true }
                    }
                }.frame(height: 72)
                Line()
                HStack {
                    Text("Name")
                    Spacer()
                    Field(hint: suggestedName ?? "Optional", value: $name).frame(width: 308)
                }.frame(height: 54)
                Line()
                // This row stays, so changing tabs never resizes the sheet.
                HStack {
                    Text("Refresh")
                    Spacer()
                    if localFile == nil && !isShare {
                        RefreshPicker(refresh: $refresh).transition(.opacity)
                    } else {
                        Text("Links only").foregroundStyle(p.muted).transition(.opacity)
                    }
                }.frame(height: 48)
            }.disabled(model.busy).smoothly(Motion.slide, localFile)
            if let pending {
                summary(pending)
            } else if !link.isEmpty && !valid {
                FieldHint(text: "Enter an HTTPS subscription or a supported server link.")
            }
            if let errorText { Text(errorText).foregroundStyle(p.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if model.busy {
                    ProgressView("Reading servers…").controlSize(.small)
                } else {
                    Label("Encrypted on this Mac", systemImage: "lock").font(.system(size: 13)).foregroundStyle(p.muted)
                }
                Spacer()
                Action(name: "Cancel") {
                    importing?.cancel()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
                Action(
                    name: pending == nil ? "Review" : "Add Subscription", kind: .primary,
                    enabled: valid && !model.locked
                ) {
                    importing = Task { await save() }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .spanSheet()
        .interactiveDismissDisabled(model.busy)
        .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.data]) { result in
            if let file = try? result.get() {
                localFile = file
                link = ""
                errorText = nil
            }
        }
    }

    private func summary(_ feed: Subscription) -> some View {
        let summary = FeedSummary(feed, prefs: model.prefs)
        return HStack(spacing: 16) {
            HStack(spacing: -9) {
                ForEach(Array(summary.codes.prefix(3)), id: \.self) { code in
                    MapArea(code: code, w: 54, h: 54).clipShape(Circle()).overlay(
                        Circle().strokeBorder(p.paper, lineWidth: 2))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.counts).font(.system(size: 15, weight: .semibold))
                Text("Your routing rules stay the same.").foregroundStyle(p.muted)
            }
        }
    }

    private func save() async {
        errorText = nil
        do {
            let title = Subscription.displayName(name, fallback: suggestedName ?? "Server")
            if var feed = pending {
                feed.name = title
                feed.refresh = feed.url == nil ? .manual : refresh
                try model.savePrepared(feed)
                dismiss()
            } else {
                let payload = try localFile.map(Importer.file) ?? (isShare ? Data(trimmedLink.utf8) : Data())
                pending = try await model.prepare(
                    Subscription(name: title, url: url, payload: payload, refresh: url == nil ? .manual : refresh))
            }
        } catch is CancellationError { return } catch {
            errorText = (error as? Problem)?.message ?? "Couldn’t read the profile. Check the file and try again."
        }
    }
}
