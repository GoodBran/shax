import SwiftUI

struct FeedSummary {
    let codes: [String]
    let counts: String

    init(_ feed: Subscription, prefs: Preferences) {
        var seen = Set<String>()
        codes = feed.servers.map(prefs.region).filter { seen.insert($0).inserted }
        let count = feed.servers.count
        counts = "\(count) server\(count == 1 ? "" : "s")  ·  \(codes.count) location\(codes.count == 1 ? "" : "s")"
    }
}

struct SubscriptionsView: View {
    let model: AppModel
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }
    @State private var removing: Subscription?
    var body: some View {
        if model.empty {
            AddPrompt(model: model)
        } else {
            Pane {
                HStack {
                    Text("Subscriptions").font(.system(size: 20, weight: .semibold))
                    Spacer()
                    Action(
                        name: model.operation ?? "Refresh All", symbol: "arrow.clockwise", kind: .text,
                        enabled: model.canRefresh
                    ) {
                        model.refresh(model.prefs.feeds)
                    }.padding(.trailing, 10)
                    Action(
                        name: "Add", symbol: "plus", kind: .primary,
                        enabled: !model.locked && !model.isDemo && model.hasEngine
                    ) {
                        model.panel = .addSubscription
                    }
                }
                RowGroup {
                    ForEach(model.prefs.feeds) { feed in
                        if feed.id != model.prefs.feeds.first?.id { Line().padding(.leading, 109) }
                        row(feed)
                    }
                }
                if model.isDemo {
                    FieldHint(text: "Demo subscriptions reset when you quit.")
                } else if !model.connected {
                    Label("Scheduled updates run while Span is open and disconnected.", systemImage: "clock")
                        .font(.system(size: 13)).foregroundStyle(p.muted)
                }
            }
            .alert(
                "Remove \(removing?.name ?? "Subscription")?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
            ) { feed in
                Button("Cancel", role: .cancel) {}
                Button("Remove", role: .destructive) { model.remove(feed.id) }
            } message: { _ in
                Text("This removes the subscription and its servers from this Mac.")
            }
        }
    }

    private func row(_ feed: Subscription) -> some View {
        let summary = FeedSummary(feed, prefs: model.prefs)
        let selected = model.selectedFeed?.id == feed.id
        let code = selected ? model.regionCode : summary.codes.first ?? Regions.unknown
        return HStack(spacing: 11) {
            Button {
                model.panel = .renameSubscription(feed.id)
            } label: {
                HStack(spacing: 16) {
                    MapArea(code: code, w: 93, h: 64).clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text(feed.name).font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(
                                .middle)
                            if selected {
                                Text(model.connected ? "In use" : "Selected").font(.system(size: 11, weight: .medium))
                                    .padding(.horizontal, 7).frame(height: 19).background(
                                        p.accent.opacity(0.11), in: Capsule()
                                    ).foregroundStyle(p.accent)
                            }
                        }
                        Text(summary.counts).font(.system(size: 13)).foregroundStyle(p.muted)
                        if model.refreshFailures.contains(feed.id) {
                            Label(
                                "Update failed. Previous servers are still available.",
                                systemImage: "exclamationmark.circle"
                            )
                            .font(.system(size: 12)).foregroundStyle(p.red)
                        } else {
                            TimelineView(.everyMinute) { _ in
                                Text(
                                    (feed.url == nil ? "Imported " : "Updated ")
                                        + feed.updated.formatted(.relative(presentation: .named)))
                            }.font(.system(size: 12)).foregroundStyle(p.muted)
                        }
                    }
                    Spacer()
                }
            }.buttonStyle(Tap()).help("Manage \(feed.name)").disabled(model.busy)
            if feed.url != nil {
                SymbolButton(symbol: "arrow.clockwise", label: "Refresh \(feed.name)", size: 14, background: p.wash) {
                    model.refresh([feed])
                }.dimsWhenDisabled().disabled(!model.canRefresh)
            }
            Menu("Manage Subscription", systemImage: "ellipsis") { actions(feed) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly)
                .fixedSize().frame(width: 31, height: 31).background(p.wash, in: Circle()).disabled(model.busy)
        }.frame(height: 97).contentShape(Rectangle()).contextMenu { actions(feed) }
    }

    @ViewBuilder private func actions(_ feed: Subscription) -> some View {
        Button("Rename…", systemImage: "pencil") { model.panel = .renameSubscription(feed.id) }.disabled(model.busy)
        if feed.url != nil {
            Button("Refresh", systemImage: "arrow.clockwise") { model.refresh([feed]) }.disabled(!model.canRefresh)
        }
        Divider()
        Button("Remove…", systemImage: "trash", role: .destructive) { removing = feed }.disabled(
            model.locked || model.isDemo)
    }
}

struct SubscriptionEditor: View {
    let model: AppModel
    let feed: Subscription
    @State private var name: String
    @State private var refresh: Refresh
    @State private var removing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    init(model: AppModel, feed: Subscription) {
        self.model = model
        self.feed = feed
        _name = State(initialValue: feed.name)
        _refresh = State(initialValue: feed.refresh)
    }

    var body: some View {
        let p = Paint(scheme)
        let summary = FeedSummary(feed, prefs: model.prefs)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 18) {
                MapArea(code: summary.codes.first ?? Regions.unknown, w: 125, h: 82).clipShape(
                    RoundedRectangle(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 6) {
                    Text(feed.name).font(.system(size: 23, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(summary.counts).foregroundStyle(p.muted)
                    Text(summary.codes.prefix(8).map(Regions.flag).joined(separator: " ")).font(.system(size: 18))
                }
                Spacer()
            }
            RowGroup {
                HStack {
                    Text("Name")
                    Spacer()
                    Field(hint: "Subscription name", value: $name).frame(width: 312)
                }.frame(height: 58)
                if feed.url != nil {
                    Line()
                    HStack {
                        Text("Refresh")
                        Spacer()
                        RefreshPicker(refresh: $refresh).disabled(model.locked || model.isDemo)
                    }.frame(height: 54)
                }
                Line()
                Detail(name: "Source", value: feed.host, height: 50)
            }
            FieldHint(
                text: model.connected
                    ? "Disconnect to update, schedule or remove this subscription."
                    : "Refreshing keeps your routing rules and saved preferences.")
            HStack {
                if !model.isDemo {
                    Button("Remove Subscription…", role: .destructive) { removing = true }
                        .buttonStyle(.plain).foregroundStyle(p.red).dimsWhenDisabled().disabled(model.locked)
                }
                Spacer()
                Action(name: "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Action(name: "Save", kind: .primary, enabled: !model.busy) {
                    model.renameSubscription(feed.id, to: name, refresh: refresh)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.spanSheet()
            .alert("Remove \(feed.name)?", isPresented: $removing) {
                Button("Cancel", role: .cancel) {}
                Button("Remove", role: .destructive) {
                    dismiss()
                    model.remove(feed.id)
                }
            } message: {
                Text("This removes the subscription and its servers from this Mac.")
            }
    }
}

struct RefreshPicker: View {
    @Binding var refresh: Refresh
    var body: some View {
        Picker("Refresh", selection: $refresh) {
            ForEach(Refresh.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
        }.labelsHidden().fixedSize()
    }
}
