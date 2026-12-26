import ShaxKit
import SwiftUI
import UniformTypeIdentifiers

/// Well-known lists, one click away. Span downloads them from their own project and includes none itself.
private enum PopularList: String, CaseIterable {
    case ads = "Ads and Trackers"
    case china = "Sites in China"
    case chinaRanges = "IP Ranges in China"
    case blocked = "Sites Blocked in China"

    var link: String {
        let file =
            switch self {
            case .ads: "reject"
            case .china: "direct"
            case .chinaRanges: "cncidr"
            case .blocked: "gfw"
            }
        return "https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/\(file).txt"
    }
    var destination: Destination {
        switch self {
        case .ads: .block
        case .china, .chinaRanges: .direct
        case .blocked: .proxy
        }
    }
}

struct RoutePicker: View {
    let title: String
    @Binding var destination: Destination
    var body: some View {
        Picker(title, selection: $destination) {
            ForEach(Destination.allCases, id: \.self) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
        }.labelsHidden().fixedSize()
    }
}

/// Rule lists and the provider's own rules, one row each however long they are.
struct RuleListSection: View {
    let model: AppModel
    /// Nothing until every subscription has been read, so the hint below never flashes by.
    @State private var provided: [UUID: ProviderRules]?
    @State private var removing: RuleList?
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }

    var body: some View {
        let lists = model.prefs.ruleLists ?? []
        let feeds = model.prefs.feeds.filter { provided?[$0.id]?.entries.isEmpty == false }
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Rule lists").font(.system(size: 15, weight: .semibold))
                InfoButton(
                    title: "Rule Lists",
                    text:
                        "Import thousands of rules at once. Your own rules are checked first, then these from top to bottom. The first match wins."
                )
                Spacer()
                Action(
                    name: "Import List", symbol: "square.and.arrow.down", kind: .text, height: 24,
                    enabled: model.canEditLists && !model.isDemo
                ) { model.panel = .addRuleList }
            }.padding(.top, 3)
            RowGroup {
                if lists.isEmpty, feeds.isEmpty {
                    Text("Add a list from a link or a file. Clash rule lists and plain domain lists both work.")
                        .font(.system(size: 13)).foregroundStyle(p.muted).frame(minHeight: 54).opacity(provided == nil ? 0 : 1)
                }
                ForEach(lists) { list in
                    if list.id != lists.first?.id { Line() }
                    RuleListRow(model: model, list: list) { removing = list }
                }
                ForEach(feeds) { feed in
                    if feed.id != feeds.first?.id || !lists.isEmpty { Line() }
                    providerRow(feed, provided?[feed.id])
                }
            }.smoothly(Motion.settle, lists.map(\.id)).smoothly(Motion.settle, feeds.map(\.id))
            if model.rulesWaiting {
                FieldHint(text: "Changes to lists apply the next time you connect.").transition(.opacity)
            }
        }
        .smoothly(Motion.settle, model.rulesWaiting)
        .task(id: model.prefs.feeds.map(\.updated)) {
            var found = [UUID: ProviderRules]()
            for feed in model.prefs.feeds { found[feed.id] = await model.rules(from: feed) }
            if !Task.isCancelled { provided = found }
        }
        .alert(
            "Remove \(removing?.name ?? "List")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { list in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { model.removeList(list.id) }
        } message: { _ in
            Text("This removes the list and its rules from this Mac.")
        }
    }

    private func providerRow(_ feed: Subscription, _ rules: ProviderRules?) -> some View {
        let on = model.prefs.providerRules?.contains(feed.id) == true
        return ListRow(
            name: "Rules from \(feed.name)",
            detail: RuleList.size(rules?.entries.count ?? 0, .rules) + "  ·  Chosen by your provider", on: on
        ) {
            Toggle(
                "Use rules from \(feed.name)",
                isOn: Binding(get: { on }, set: { model.useProviderRules(feed.id, $0) })
            ).toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(!model.canEditLists)
        }
        .help(rules.map { $0.skipped > 0 ? "\($0.skipped.formatted()) more use forms Span doesn’t support" : "" } ?? "")
    }
}

private struct ListRow<Trailing: View>: View {
    let name: String, detail: String
    var warning = false
    let on: Bool
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.system(size: 12)).foregroundStyle(warning ? p.red : p.muted).lineLimit(1)
            }.opacity(on ? 1 : 0.55)
            Spacer()
            trailing()
        }.frame(height: 54).contentShape(Rectangle()).smoothly(Motion.page, on)
    }
}

private struct RuleListRow: View {
    let model: AppModel
    let list: RuleList
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        let failed = model.listFailures.contains(list.id)
        HStack(spacing: 14) {
            Button {
                model.panel = .editRuleList(list.id)
            } label: {
                TimelineView(.everyMinute) { _ in
                    ListRow(name: list.name, detail: detail(failed), warning: failed, on: list.on) {
                        RouteTag(destination: list.destination).opacity(list.on ? 1 : 0.55)
                    }
                }
            }.buttonStyle(Tap()).disabled(!model.canEditLists)
            Toggle(
                "Use \(list.name)", isOn: Binding(get: { list.on }, set: { on in model.updateList(list.id) { $0.on = on } })
            ).toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(!model.canEditLists)
        }
        .revealing(hovering) { MoreMenu(label: "Manage \(list.name)") { actions } }
        .contentShape(Rectangle()).onHover { hovering = $0 }.smoothly(Motion.page, hovering)
        .contextMenu { actions }
    }

    private func detail(_ failed: Bool) -> String {
        let state =
            if model.refreshingLists.contains(list.id) {
                "Updating…"
            } else if failed {
                "Update failed. The earlier version is still in use."
            } else {
                (list.url == nil ? "Imported " : "Updated ") + list.updated.formatted(.relative(presentation: .named))
            }
        return list.size + "  ·  " + state
    }

    @ViewBuilder private var actions: some View {
        let lists = model.prefs.ruleLists ?? []
        Button("Edit", systemImage: "pencil") { model.panel = .editRuleList(list.id) }
        if list.url != nil {
            Button("Refresh", systemImage: "arrow.clockwise") { model.refreshLists([list.id]) }
                .disabled(model.isDemo || model.refreshingLists.contains(list.id))
        }
        if lists.count > 1 {
            Button("Move Up", systemImage: "arrow.up") { model.moveList(list.id, by: -1) }.disabled(list.id == lists.first?.id)
            Button("Move Down", systemImage: "arrow.down") { model.moveList(list.id, by: 1) }.disabled(list.id == lists.last?.id)
        }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive, action: remove)
    }
}

struct AddRuleList: View {
    let model: AppModel
    @State private var name = ""
    @State private var link = ""
    @State private var localFile: URL?
    @State private var chooseFile = false
    @State private var destination = Destination.proxy
    @State private var refresh = Refresh.daily
    @State private var errorText: String?
    @State private var reading: Task<Void, Never>?
    @State private var ready: (list: RuleList, set: RuleSet)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private var url: URL? { Subscription.validatedURL(link) }
    private var suggestedName: String? {
        let file = (localFile ?? url)?.deletingPathExtension().lastPathComponent
        return file.flatMap { $0.isEmpty || $0 == "/" ? url?.host : $0 }
    }

    var body: some View {
        let p = Paint(scheme)
        VStack(alignment: .leading, spacing: 18) {
            Headline(title: "Import a rule list", sub: "Every rule in the list follows the route you choose.")
            HStack {
                Tabs(names: ["Link", "File"], selected: localFile == nil ? 0 : 1, width: 96) { i in
                    errorText = nil
                    if i == 1 { chooseFile = true } else { localFile = nil }
                }
                Spacer()
                popular
            }.disabled(reading != nil || ready != nil).opacity(ready == nil ? 1 : 0.4)
            RowGroup {
                HStack(spacing: 12) {
                    Badge(symbol: localFile == nil ? "link" : "doc")
                    VStack(alignment: .leading, spacing: 6) {
                        Text(localFile == nil ? "List link" : "List file").fontWeight(.medium)
                        if let localFile {
                            Text(localFile.lastPathComponent).foregroundStyle(p.muted).lineLimit(1).truncationMode(.middle)
                        } else if ready != nil {
                            Text(link).foregroundStyle(p.muted).lineLimit(1).truncationMode(.middle)
                        } else {
                            TextField("HTTPS link to a Clash or plain list", text: $link).textFieldStyle(.plain)
                                .onChange(of: link) { errorText = nil }
                        }
                    }
                    Spacer()
                    if ready != nil {
                        Action(name: "Change", kind: .text) { ready = nil }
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
                HStack {
                    Text("Route")
                    Spacer()
                    RoutePicker(title: "Route", destination: $destination)
                }.frame(height: 48)
                Line()
                HStack {
                    Text("Refresh")
                    Spacer()
                    if localFile == nil {
                        RefreshPicker(refresh: $refresh).transition(.opacity)
                    } else {
                        Text("Links only").foregroundStyle(p.muted).transition(.opacity)
                    }
                }.frame(height: 48)
            }.disabled(reading != nil).smoothly(Motion.slide, localFile)
            if let list = ready?.list {
                HStack(spacing: 14) {
                    Badge(symbol: destination.symbol, color: destination.color(p))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(list.size).font(.system(size: 15, weight: .semibold))
                        Text(
                            list.skipped > 0
                                ? "Span can’t use \(list.skipped.formatted()) other line\(list.skipped == 1 ? "" : "s"), so they’re left out."
                                : "Your own rules are still checked first."
                        ).foregroundStyle(p.muted)
                    }
                }
            } else if !link.isEmpty, url == nil, localFile == nil {
                FieldHint(text: "Enter an HTTPS link to the list itself.")
            }
            if let errorText { Text(errorText).foregroundStyle(p.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if reading != nil {
                    ProgressView("Reading rules…").controlSize(.small)
                } else {
                    Label("Encrypted on this Mac", systemImage: "lock").font(.system(size: 13)).foregroundStyle(p.muted)
                }
                Spacer()
                Action(name: "Cancel") {
                    reading?.cancel()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
                Action(
                    name: ready == nil ? "Review" : "Add List", kind: .primary,
                    enabled: (url != nil || localFile != nil) && reading == nil && model.canEditLists, perform: proceed
                ).keyboardShortcut(.defaultAction)
            }
        }
        .spanSheet().interactiveDismissDisabled(reading != nil)
        .onDisappear { reading?.cancel() }
        .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.data]) { result in
            if let file = try? result.get() { (localFile, link, errorText) = (file, "", nil) }
        }
    }

    private var popular: some View {
        Menu {
            Section("From Loyalsoldier/clash-rules on GitHub") {
                ForEach(PopularList.allCases, id: \.self) { choice in
                    Button(choice.rawValue, systemImage: choice.destination.symbol) {
                        (localFile, errorText) = (nil, nil)
                        (link, name, destination) = (choice.link, choice.rawValue, choice.destination)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text("Popular Lists").font(.system(size: 14, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }.foregroundStyle(Paint(scheme).accent).frame(height: 34)
        }.menuStyle(.button).buttonStyle(Tap()).menuIndicator(.hidden).fixedSize()
    }

    private func proceed() {
        errorText = nil
        let title = Subscription.displayName(name, fallback: suggestedName ?? "Rules")
        if let ready {
            var list = ready.list
            (list.name, list.destination) = (title, destination)
            list.refresh = list.url == nil ? .manual : refresh
            do {
                try model.addList(list, ready.set)
                dismiss()
            } catch { errorText = (error as? Problem)?.message ?? "Span couldn’t save this list." }
            return
        }
        let draft = RuleList(name: title, url: localFile == nil ? url : nil, destination: destination, refresh: refresh)
        reading = Task {
            defer { reading = nil }
            do { ready = try await model.prepareList(draft, file: localFile) } catch is CancellationError {} catch {
                errorText = (error as? Problem)?.message ?? "Couldn’t read the list. Check the file and try again."
            }
        }
    }
}

struct EditRuleList: View {
    let model: AppModel
    let list: RuleList
    @State private var name: String
    @State private var destination: Destination
    @State private var refresh: Refresh
    @State private var removing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    init(model: AppModel, list: RuleList) {
        self.model = model
        self.list = list
        _name = State(initialValue: list.name)
        _destination = State(initialValue: list.destination)
        _refresh = State(initialValue: list.refresh)
    }

    var body: some View {
        let p = Paint(scheme)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(list.name).font(.system(size: 23, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(list.skipped > 0 ? "\(list.size)  ·  \(list.skipped.formatted()) not supported" : list.size)
                    .foregroundStyle(p.muted)
            }
            RowGroup {
                HStack {
                    Text("Name")
                    Spacer()
                    Field(hint: list.name, value: $name).frame(width: 312)
                }.frame(height: 54)
                Line()
                HStack {
                    Text("Route")
                    Spacer()
                    RoutePicker(title: "Route", destination: $destination)
                }.frame(height: 48)
                if list.url != nil {
                    Line()
                    HStack {
                        Text("Refresh")
                        Spacer()
                        RefreshPicker(refresh: $refresh)
                    }.frame(height: 48)
                }
                Line()
                Detail(name: "Source", value: list.host, height: 48).help(list.url?.absoluteString ?? "")
            }
            HStack {
                Button("Remove List", role: .destructive) { removing = true }
                    .buttonStyle(.plain).foregroundStyle(p.red).dimsWhenDisabled().disabled(!model.canEditLists)
                Spacer()
                Action(name: "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Action(name: "Save", kind: .primary, enabled: model.canEditLists) {
                    model.updateList(list.id) {
                        $0.name = Subscription.displayName(name, fallback: list.name)
                        ($0.destination, $0.refresh) = (destination, refresh)
                    }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.spanSheet()
            .alert("Remove \(list.name)?", isPresented: $removing) {
                Button("Cancel", role: .cancel) {}
                Button("Remove", role: .destructive) {
                    dismiss()
                    model.removeList(list.id)
                }
            } message: {
                Text("This removes the list and its rules from this Mac.")
            }
    }
}

struct RouteTag: View {
    let destination: Destination
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Label(destination.rawValue, systemImage: destination.symbol)
            .foregroundStyle(destination.color(Paint(scheme))).font(.system(size: 13, weight: .medium))
    }
}

/// Where a domain would go, and why.
struct RouteCheck: View {
    let model: AppModel
    @State private var lookup = ""
    @State private var answer: AppModel.Route?
    @Environment(\.colorScheme) private var scheme

    private struct Question: Equatable {
        let text: String, policy: Policy, fallback: Destination, lists: [RuleList], providers: Set<UUID>
        let rules: [String], feeds: [Date]
    }

    var body: some View {
        let p = Paint(scheme)
        let prefs = model.prefs
        VStack(alignment: .leading, spacing: 13) {
            Text("Check a domain").font(.system(size: 15, weight: .semibold)).padding(.top, 3)
            Field(hint: "Domain name", value: $lookup, icon: "magnifyingglass")
                .help("Check a domain locally without visiting the site")
            HStack(spacing: 10) {
                if lookup.isEmpty {
                    Text("Enter a domain to see its route.").foregroundStyle(p.muted)
                } else if Rule.domain(from: lookup) == nil {
                    Text("Enter a valid domain.").foregroundStyle(p.muted)
                } else if let answer {
                    RouteTag(destination: answer.destination)
                    Text(reason(answer)).foregroundStyle(p.muted).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    if answer.destination == .proxy {
                        Text(model.selected?.city ?? "No server").lineLimit(1).foregroundStyle(p.muted)
                            .frame(maxWidth: 160, alignment: .trailing)
                    }
                } else {
                    Text("Checking…").foregroundStyle(p.muted)
                }
            }.font(.system(size: 13)).padding(.leading, 3)
        }
        .task(
            id: Question(
                text: lookup, policy: prefs.policy, fallback: prefs.defaultPath, lists: prefs.ruleLists ?? [],
                providers: prefs.providerRules ?? [], rules: prefs.rules.map { $0.domain + $0.destination.rawValue },
                feeds: prefs.feeds.map(\.updated))
        ) {
            guard let name = Rule.domain(from: lookup) else {
                answer = nil
                return
            }
            let found = await model.route(for: name)
            if !Task.isCancelled { answer = found }
        }
    }

    private func reason(_ answer: AppModel.Route) -> String {
        let main =
            switch answer.source {
            case .rule(let domain): "Matches \(domain)"
            case .list(let name): "Listed in \(name)"
            case .provider(let name): "Matches a rule from \(name)"
            case .fallback: "Uses the default route"
            case .all: "Proxy All overrides the saved rules."
            }
        return answer.maybeByAddress ? main + ", unless its IP address is in a list" : main
    }
}
