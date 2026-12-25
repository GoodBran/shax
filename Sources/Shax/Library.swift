import ShaxKit
import SwiftUI
import UniformTypeIdentifiers

struct ServerDelay: View {
    let server: Server
    var showIcon = false

    var body: some View {
        HStack(spacing: 5) {
            if let delay = server.latency, showIcon || delay == 0 {
                Image(systemName: delay > 0 ? "speedometer" : "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(delay > 0 ? Color.secondary : Color.orange)
            }
            Text(server.delayText).monospacedDigit().foregroundStyle(.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Latency, \(server.delayText)")
    }
}

struct ServersView: View {
    @Bindable var model: AppModel
    @State private var search = ""

    var body: some View {
        if model.empty {
            AddPrompt(model: model)
        } else {
            let selection = model.selected?.id
            let results = model.prefs.feeds.map { ($0, $0.servers.filter(matches)) }
            Form {
                Section {
                    HStack {
                        Image(systemName: "bolt.fill").foregroundStyle(.tint)
                        Text("Choose Fastest Server")
                        InfoButton(title: "Automatic Selection", text: "Shax tests each server through www.gstatic.com and selects the fastest response when you connect.")
                        Spacer()
                        Toggle("Choose Fastest Server",
                               isOn: Binding(get: { model.prefs.preferredID == nil },
                                             set: { model.pick($0 ? nil : selection) }))
                            .toggleStyle(.switch).labelsHidden().disabled(model.busy)
                    }
                    .padding(.vertical, 4)
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search Servers", text: $search, prompt: Text("Name or protocol"))
                            .labelsHidden().textFieldStyle(.plain)
                        if !search.isEmpty {
                            Button("Clear", systemImage: "xmark.circle.fill") { search = "" }
                                .buttonStyle(.plain).labelStyle(.iconOnly)
                        }
                    }.padding(.vertical, 2)
                }
                if results.allSatisfy({ $0.1.isEmpty }) { ContentUnavailableView.search(text: search) }
                ForEach(results, id: \.0.id) { feed, servers in
                    if !servers.isEmpty {
                        Section {
                            ForEach(servers) { server in serverRow(server, chosen: server.id == selection) }
                        } header: {
                            HStack(spacing: 6) {
                                Text(feed.name).lineLimit(1)
                                Text("\(servers.count)").foregroundStyle(.secondary).fontWeight(.regular)
                            }
                        }
                    }
                }
            }
            .toolbar {
                Button(model.operation == "Testing…" ? "Testing…" : "Test Latency", systemImage: "speedometer") {
                    model.testLatency()
                }
                .disabled(model.busy).labelStyle(.titleAndIcon)
                .help("Test each server via www.gstatic.com")
            }
        }
    }

    private func serverRow(_ server: Server, chosen: Bool) -> some View {
        Button {
            model.pick(server.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15)).frame(width: 18)
                    .foregroundStyle(chosen ? Color.accentColor : Color.secondary.opacity(0.35))
                Text(server.city).fontWeight(chosen ? .medium : .regular).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(server.transport).foregroundStyle(.secondary).lineLimit(1)
                ServerDelay(server: server).frame(minWidth: 80, alignment: .trailing)
            }
            .padding(.vertical, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(model.busy)
        .help(server.city)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func matches(_ server: Server) -> Bool {
        search.isEmpty || "\(server.location) \(server.transport)".localizedCaseInsensitiveContains(search)
    }
}

struct SubscriptionsView: View {
    @Bindable var model: AppModel
    @State private var removing: Subscription?

    var body: some View {
        if model.empty {
            AddPrompt(model: model)
        } else {
            Pane {
                if model.connected { EditingLock() }
                ForEach($model.prefs.feeds) { $feed in
                    RowGroup {
                        HStack(spacing: 12) {
                            Image(systemName: feed.url == nil ? "doc" : "link")
                                .font(.system(size: 16, weight: .medium)).foregroundStyle(.tint)
                                .frame(width: 34, height: 34)
                                .background(.tint.opacity(0.09), in: .circle)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(feed.name).font(.system(size: 14, weight: .semibold))
                                if feed.host != feed.name {
                                    Text(feed.host).font(.callout).foregroundStyle(.secondary)
                                }
                            }.lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text(feed.servers.count == 1 ? "1 server" : "\(feed.servers.count) servers")
                                .foregroundStyle(.secondary).fixedSize()
                            Menu("Manage Subscription", systemImage: "ellipsis.circle") {
                                if feed.url != nil {
                                    Button("Refresh", systemImage: "arrow.clockwise") { model.refresh([feed]) }
                                }
                                Button("Remove…", systemImage: "trash", role: .destructive) { removing = feed }
                            }
                            .font(.system(size: 15))
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly).fixedSize()
                            .disabled(model.locked)
                        }
                        .padding(.vertical, 14)
                        Divider()
                        HStack {
                            TimelineView(.everyMinute) { _ in
                                Text((feed.url == nil ? "Imported " : "Updated ") + feed.updated.formatted(.relative(presentation: .named)))
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if feed.url != nil {
                                InfoButton(title: "Scheduled Refresh", text: "Shax checks for updates while open and disconnected. If a refresh fails, your previous servers stay available.")
                                RefreshPicker(refresh: $feed.refresh).disabled(model.locked)
                            }
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            .toolbar {
                if model.prefs.feeds.contains(where: { $0.url != nil }) {
                    Button("Refresh All", systemImage: "arrow.clockwise") { model.refresh(model.prefs.feeds) }
                        .help("Refresh all subscriptions").disabled(model.locked)
                }
                Button("Add Subscription", systemImage: "plus") { model.panel = .addSubscription }
                    .help("Add Subscription (⌘N)").disabled(model.locked || !model.hasEngine)
            }
            .overlay(alignment: .bottom) {
                if model.operation == "Refreshing…" {
                    ProgressView("Refreshing…").controlSize(.small).padding(14).glassEffect(in: .rect(cornerRadius: 14))
                        .padding(.bottom)
                }
            }
            .alert(
                "Remove \(removing?.name ?? "Subscription")?",
                isPresented: Binding(
                    get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
            ) { feed in
                Button("Cancel", role: .cancel) {}
                Button("Remove", role: .destructive) { model.remove(feed.id) }
            } message: { _ in
                Text("This removes the subscription and its servers from this Mac.")
            }
        }
    }
}

private struct RefreshPicker: View {
    @Binding var refresh: Refresh
    var body: some View {
        Picker("Refresh", selection: $refresh) {
            ForEach(Refresh.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
        }
    }
}

struct EngineNotice: View {
    var body: some View {
        VStack(spacing: 8) {
            Label("Install Mihomo or Clash Verge to add servers.", systemImage: "exclamationmark.triangle")
            Link("Installation Guide", destination: URL(string: "https://wiki.metacubex.one/en/startup/")!)
        }
        .frame(maxWidth: .infinity)
    }
}

struct AddPrompt: View {
    let model: AppModel
    @State private var chooseFile = false

    var body: some View {
        VStack(spacing: 0) {
            ProfileArtwork()
            if model.hasEngine {
                Text(model.page == .connection ? "Set up Shax" : "Add a subscription")
                    .font(.system(size: 24, weight: .semibold)).padding(.top, 22)
                Text("Start with a subscription or a single server.")
                    .font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 6)
                HStack(spacing: 12) {
                    Button("Add Link…", systemImage: "link") { model.panel = .addSubscription }
                        .buttonStyle(.glassProminent)
                    Button("Import File…", systemImage: "folder") { chooseFile = true }
                        .buttonStyle(.glass)
                }
                .controlSize(.large).disabled(model.busy).padding(.top, 24)
            } else {
                EngineNotice().padding(.top, 22)
            }
        }
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { model.panel = .importProfile(url) }
        }
    }
}

// Three stacked subscription cards for first launch.
private struct ProfileArtwork: View {
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        ZStack {
            card([.cyan, .teal])
                .rotationEffect(.degrees(16)).offset(x: 21, y: -7)
            card([.blue, .indigo])
                .rotationEffect(.degrees(-15)).offset(x: -21, y: -7)
            card(appearance == .dark
                 ? [Color(red: 0.25, green: 0.30, blue: 0.39), Color(red: 0.12, green: 0.15, blue: 0.21)]
                 : [.white, Color(red: 0.92, green: 0.96, blue: 1)])
                .overlay {
                    Image(systemName: "link")
                        .font(.system(size: 33, weight: .semibold))
                        .foregroundStyle(.linearGradient(colors: [.cyan, .blue], startPoint: .topTrailing, endPoint: .bottomLeading))
                }
                .offset(y: 8)
        }
        .frame(width: 152, height: 106)
        .accessibilityHidden(true)
    }

    private func card(_ colors: [Color]) -> some View {
        RoundedRectangle(cornerRadius: 16)
            .fill(.linearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 98, height: 74)
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.35)))
            .shadow(color: .blue.opacity(0.14), radius: 12, y: 7)
            .shadow(color: .black.opacity(0.09), radius: 3, y: 1)
    }
}

struct AddSubscription: View {
    let model: AppModel
    @State private var name = ""
    @State private var link = ""
    @State private var localFile: URL?
    @State private var chooseFile = false
    @State private var refresh = Refresh.daily
    @State private var errorText: String?
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, file: URL? = nil) {
        self.model = model
        _localFile = State(initialValue: file)
    }

    private var url: URL? { Subscription.validatedURL(link) }
    private var valid: Bool { url != nil || localFile != nil || isShare }
    private var isShare: Bool {
        guard let scheme = link.split(separator: ":", maxSplits: 1).first else { return false }
        return link.contains("://")
            && ["ss", "ssr", "trojan", "vmess", "vless", "tuic", "hy2", "hysteria2", "hysteria", "anytls"].contains(
                scheme.lowercased())
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                SheetTitle(title: localFile == nil ? "Add Subscription" : "Import Profile",
                           symbol: localFile == nil ? "link" : "doc")
                Spacer()
                InfoButton(title: "Importing Servers", text: "Shax imports servers only, keeps your routing rules and encrypts profiles on this Mac. Scheduled updates run while open and disconnected.")
            }
            Form {
                if let localFile {
                    LabeledContent("Profile", value: localFile.lastPathComponent)
                } else {
                    SecureField("Link", text: $link, prompt: Text("HTTPS subscription or server link"))
                }
                TextField("Name", text: $name, prompt: Text(url?.host ?? "Optional"))
                if localFile == nil && !isShare { RefreshPicker(refresh: $refresh) }
            }
            .formStyle(.columns)
            if let errorText {
                Text(errorText).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            } else if !link.isEmpty && !valid {
                FieldHint(text: "Enter an HTTPS subscription or a supported server link.")
            }
            HStack {
                Button(localFile == nil ? "Import File…" : "Use Link") {
                    if localFile == nil { chooseFile = true } else { self.localFile = nil }
                    errorText = nil
                }
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(localFile == nil ? "Add" : "Import") { Task { await save() } }
                    .keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }
        .padding(24).frame(width: 470)
        .disabled(model.busy).interactiveDismissDisabled(model.busy)
        .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.data]) { result in
            if let file = try? result.get() {
                localFile = file
                link = ""
            }
        }
    }

    private func save() async {
        errorText = nil
        do {
            let entered = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let title =
                entered.isEmpty
                ? (url?.host ?? localFile?.deletingPathExtension().lastPathComponent ?? "Server") : entered
            let payload = try localFile.map(Importer.file) ?? (isShare ? Data(link.utf8) : Data())
            try await model.add(
                Subscription(name: title, url: url, payload: payload, refresh: url == nil ? .manual : refresh))
            dismiss()
        } catch {
            errorText = (error as? Problem)?.message ?? "Couldn’t read the profile. Check the file and try again."
        }
    }
}
