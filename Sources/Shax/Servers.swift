import SwiftUI

/// One subscription: what the provider says about the plan, then its servers.
struct FeedPage: View {
    let model: AppModel
    let feed: Subscription
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }

    var body: some View {
        let notes = feed.notes
        let removed = feed.removedCount
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                header
                if !notes.isEmpty {
                    title("Plan notes")
                    RowGroup {
                        ForEach(notes) { note in
                            if note.id != notes.first?.id { Line().padding(.leading, 31) }
                            NoteRow(model: model, note: note, name: feed.original(note.id))
                        }
                    }
                }
                title(feed.servers.count == 1 ? "1 server" : "\(feed.servers.count) servers")
                if !feed.servers.isEmpty {
                    // A provider can list hundreds.
                    LazyVStack(spacing: 0) {
                        ForEach(feed.servers) { server in
                            if server.id != feed.servers.first?.id { Line().padding(.leading, 49).padding(.trailing, 16) }
                            ServerLine(model: model, server: server)
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).paper()
                }
                if removed > 0 {
                    HStack {
                        Text(removed == 1 ? "1 server removed" : "\(removed) servers removed").foregroundStyle(p.muted)
                        Spacer()
                        Action(name: "Restore", kind: .text, height: 24, enabled: !model.busy) {
                            model.restoreServers(in: feed.id)
                        }
                    }.font(.system(size: 13)).padding(.horizontal, 2).padding(.top, 3).transition(.opacity)
                }
            }
            .smoothly(Motion.settle, feed.servers.map(\.id)).smoothly(Motion.settle, notes.map(\.id))
            .frame(maxWidth: 720).padding(.horizontal, 39).padding(.top, 4).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Have the details ready before someone opens a server.
        .task(id: feed.updated) { _ = await model.connectionDetails(of: feed) }
    }

    private var header: some View {
        HStack(spacing: 13) {
            SymbolButton(symbol: "chevron.left", label: "All subscriptions", size: 13, background: p.wash) {
                model.openFeed = nil
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(feed.name).font(.system(size: 20, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                FeedStatus(model: model, feed: feed)
            }
            Spacer()
            if feed.url != nil {
                Action(name: model.operation ?? "Refresh", symbol: "arrow.clockwise", enabled: model.canRefresh) {
                    model.refresh([feed])
                }
            }
        }.frame(minHeight: 40)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(p.muted).padding(.top, 9)
            .contentTransition(.numericText())
    }
}

/// When a subscription was last read, or why the last try didn't work.
struct FeedStatus: View {
    let model: AppModel
    let feed: Subscription
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        if model.refreshFailures.contains(feed.id) {
            Label("Update failed. Previous servers are still available.", systemImage: "exclamationmark.circle")
                .font(.system(size: 12)).foregroundStyle(p.red)
        } else {
            TimelineView(.everyMinute) { _ in
                Text((feed.url == nil ? "Imported " : "Updated ") + feed.updated.formatted(.relative(presentation: .named)))
            }.font(.system(size: 12)).foregroundStyle(p.muted)
        }
    }
}

/// A round ⋯ button. Only the button is styled, so the items keep their names.
struct MoreMenu<Items: View>: View {
    let label: String
    @ViewBuilder let items: () -> Items
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Menu(content: items) {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium))
                .frame(width: 31, height: 31).background(Paint(scheme).wash, in: Circle()).hoverFill(Circle())
        }
        .menuStyle(.button).buttonStyle(Tap()).menuIndicator(.hidden).fixedSize()
        .help(label).accessibilityLabel(label)
    }
}

extension View {
    /// Make room for a button at the end of a row while the pointer is on it.
    func revealing(_ shown: Bool, @ViewBuilder button: () -> some View) -> some View {
        padding(.trailing, shown ? 42 : 0).overlay(alignment: .trailing) { button().opacity(shown ? 1 : 0) }
    }
}

private struct NoteRow: View {
    let model: AppModel
    let note: PlanNote
    let name: String
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        HStack(spacing: 11) {
            Image(systemName: note.symbol).frame(width: 20).foregroundStyle(p.muted)
            Text(note.title).lineLimit(1).truncationMode(.middle)
            Spacer()
            if let value = note.value { Text(value).foregroundStyle(p.muted).lineLimit(1) }
        }
        .frame(height: 46).revealing(hovering) { MoreMenu(label: "Manage this note") { items } }
        .contentShape(Rectangle()).onHover { hovering = $0 }.smoothly(Motion.page, hovering)
        .help(name).contextMenu { items }
    }
    private var items: some View {
        Button("Use as Server", systemImage: "server.rack") { model.setNote(note.id, false) }.disabled(model.busy)
    }
}

/// What someone can do with a server, wherever it is listed.
struct ServerActions: View {
    let model: AppModel
    let server: Server
    var body: some View {
        Button("Details", systemImage: "info.circle") { model.panel = .server(server.id) }
        Button("Mark as Note", systemImage: "calendar") { model.setNote(server.id, true) }
            .disabled(!model.canChange(server.id))
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) { model.removeServer(server.id) }
            .disabled(!model.canChange(server.id))
    }
}

private struct ServerLine: View {
    let model: AppModel
    let server: Server
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        let code = model.prefs.region(for: server)
        let place = Regions.name(code) + (model.prefs.isEdited(server.id) ? "  ·  Edited" : "")
        Button {
            model.panel = .server(server.id)
        } label: {
            HStack(spacing: 11) {
                Flag(code: code, size: 20).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.city).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(place).font(.system(size: 12)).foregroundStyle(p.muted).lineLimit(1)
                }
                Spacer()
                Text(server.delayText).font(.system(size: 13)).monospacedDigit().foregroundStyle(p.muted)
            }.frame(height: 52)
        }.buttonStyle(Tap()).help(server.original ?? server.city)
        .revealing(hovering) {
            MoreMenu(label: "Manage \(server.city)") { ServerActions(model: model, server: server) }
        }
        .padding(.horizontal, 16).background(p.wash.opacity(hovering ? 0.6 : 0)).contentShape(Rectangle())
        .onHover { hovering = $0 }.smoothly(Motion.page, hovering)
        .contextMenu { ServerActions(model: model, server: server) }
    }
}

/// Read and change one server. Whatever isn't changed keeps following the provider.
struct ServerDetails: View {
    let model: AppModel
    let server: Server
    let feed: Subscription
    @State private var name: String
    @State private var region: String
    @State private var values: ServerValues
    /// The provider's own values. Nil until they have been read.
    @State private var source: ServerValues?
    @State private var choosing = false
    @State private var revealed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private static let fieldWidth: CGFloat = 312
    private var original: String { feed.original(server.id) }
    private var plain: String { Subscription.plain(original) }

    init(model: AppModel, server: Server, feed: Subscription) {
        self.model = model
        self.server = server
        self.feed = feed
        _name = State(initialValue: server.city)
        _region = State(initialValue: model.prefs.region(for: server))
        _values = State(initialValue: model.prefs.connection(of: server.id))
    }

    var body: some View {
        let p = Paint(scheme)
        let editable = model.canChange(server.id)
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 5) {
                Text(server.city).font(.system(size: 23, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text("From \(feed.name)").foregroundStyle(p.muted).lineLimit(1)
            }.padding(.bottom, 6)
            RowGroup {
                row("Name") { Field(hint: plain, value: $name) }
                Line()
                row("Location") { location }
            }.disabled(!editable)
            Text("Connection").font(.system(size: 13, weight: .medium)).foregroundStyle(p.muted).padding(.top, 9)
            RowGroup {
                Detail(name: "Protocol", value: server.transport, height: 44)
                if let source {
                    ForEach(ServerField.allCases.filter { source[$0] != nil }, id: \.self) { field in
                        Line()
                        row(field.label) { input(field, source[field] ?? "") }
                    }
                    if source.isEmpty {
                        Line()
                        Text("Span can’t read this server’s other details.").foregroundStyle(p.muted).frame(height: 46)
                    }
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: 187)
                }
            }.disabled(!editable)
            if let mistake {
                Label(mistake, systemImage: "exclamationmark.circle").font(.system(size: 13)).foregroundStyle(p.red)
                    .padding(.top, 3)
            } else if !editable {
                FieldHint(text: "Disconnect to change or remove the server you’re using.").padding(.top, 3)
            } else {
                Action(name: "Reset to Provider’s Version", kind: .text, height: 24, enabled: changed, perform: reset)
                    .padding(.top, 1)
            }
            HStack {
                Button("Remove Server", role: .destructive) {
                    dismiss()
                    model.removeServer(server.id)
                }.buttonStyle(.plain).foregroundStyle(p.red).dimsWhenDisabled().disabled(!editable)
                Spacer()
                Action(name: "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Action(name: "Save", kind: .primary, enabled: editable && mistake == nil) {
                    model.save(edit, region: region, for: server.id)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }.padding(.top, 9)
        }.spanSheet()
            .task {
                let read = await model.connectionDetails(of: feed)[original] ?? [:]
                values = read.merging(values.filter { read[$0.key] != nil }) { $1 }
                source = read
            }
    }

    private func row(_ label: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(label)
            Spacer()
            control().frame(width: Self.fieldWidth)
        }.frame(height: 46)
    }

    private var location: some View {
        Button {
            choosing = true
        } label: {
            HStack(spacing: 9) {
                Flag(code: region)
                Text(Regions.name(region)).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Paint(scheme).muted)
            }.padding(.horizontal, 12).frame(height: 36).paper(11)
        }.buttonStyle(Tap()).accessibilityLabel("Location, \(Regions.name(region))")
            .popover(isPresented: $choosing, arrowEdge: .bottom) {
                RegionList(selected: region) {
                    region = $0
                    choosing = false
                }
            }
    }

    @ViewBuilder private func input(_ field: ServerField, _ hint: String) -> some View {
        let value = Binding(get: { values[field] ?? "" }, set: { values[field] = $0 })
        if field == .password || field == .userID {
            SecretField(label: field.label, value: value, revealed: $revealed)
        } else {
            Field(hint: hint.isEmpty ? "Not set" : hint, value: value)
        }
    }

    /// What differs from the provider. An empty field means the provider's value.
    private var edit: ServerEdit {
        let title = Subscription.displayName(name, fallback: plain)
        guard let source else { return model.prefs.edit(of: server.id) ?? ServerEdit() }
        var connection = ServerValues()
        for (field, provided) in source {
            let value = (values[field] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty, value != provided { connection[field] = value }
        }
        return ServerEdit(name: title == plain ? nil : title, connection: connection.isEmpty ? nil : connection)
    }
    private var changed: Bool { !edit.isEmpty || region != Regions.infer(original) }
    private var mistake: String? { edit.mistake }

    private func reset() {
        name = plain
        region = Regions.infer(original)
        if let source { values = source }
    }
}

extension ServerField {
    var label: String {
        switch self {
        case .address: "Address"
        case .port: "Port"
        case .userID: "User ID"
        case .password: "Password"
        case .tlsName: "TLS server name"
        }
    }
}

/// Stays hidden until asked for.
private struct SecretField: View {
    let label: String
    @Binding var value: String
    @Binding var revealed: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 8) {
            Group {
                if revealed { TextField(label, text: $value) } else { SecureField(label, text: $value) }
            }.textFieldStyle(.plain).accessibilityLabel(label)
            Button { revealed.toggle() } label: {
                Image(systemName: revealed ? "eye.slash" : "eye").foregroundStyle(Paint(scheme).muted)
                    .contentTransition(.symbolEffect(.replace))
            }.buttonStyle(Tap()).help(revealed ? "Hide" : "Show").accessibilityLabel(revealed ? "Hide" : "Show")
        }.font(.system(size: 14)).padding(.horizontal, 12).frame(height: 36).paper(11)
    }
}

private struct RegionList: View {
    let selected: String
    let choose: (String) -> Void
    @State private var query = ""
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        let codes = ([Regions.unknown] + Regions.codes).filter {
            query.isEmpty || Regions.name($0).localizedStandardContains(query) || $0.localizedStandardContains(query)
        }
        VStack(spacing: 9) {
            Field(hint: "Search countries or regions", value: $query, icon: "magnifyingglass")
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(codes, id: \.self) { code in
                            Button { choose(code) } label: {
                                HStack(spacing: 10) {
                                    Flag(code: code)
                                    Text(Regions.name(code)).lineLimit(1)
                                    Spacer()
                                    if code == selected {
                                        Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(p.accent)
                                    }
                                }.padding(.horizontal, 10).frame(height: 32)
                                    .hoverFill(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }.buttonStyle(Tap()).id(code)
                        }
                    }
                }.scrollIndicators(.never).onAppear { proxy.scrollTo(selected, anchor: .center) }
                    .overlay { if codes.isEmpty { Text("No matching regions").foregroundStyle(p.muted) } }
            }
        }.font(.system(size: 14)).padding(12).frame(width: 312, height: 320)
    }
}
