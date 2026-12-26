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

extension AppModel {
    func removalNote(_ feed: Subscription) -> String {
        let note = "This removes the subscription and its servers from this Mac."
        guard connected, selectedFeed?.id == feed.id else { return note }
        return note + (prefs.feeds.count == 1 ? " Span will disconnect." : " Span will switch to another server.")
    }
}

struct SubscriptionsView: View {
    let model: AppModel
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }
    @State private var removing: Subscription?
    /// Keeps the page in place while it slides away.
    @State private var lastFeed: UUID?

    var body: some View {
        if model.empty {
            AddPrompt(model: model)
        } else {
            Pager(pages: [nil] + [model.openFeed ?? lastFeed].filter { $0 != nil }, current: model.openFeed) { id in
                if id == nil {
                    list
                } else if let feed = model.prefs.feeds.first(where: { $0.id == id }) {
                    FeedPage(model: model, feed: feed)
                }
            }.onChange(of: model.openFeed, initial: true) { lastFeed = model.openFeed ?? lastFeed }
        }
    }

    private var list: some View {
        Pane {
            HStack {
                Text("Subscriptions").font(.system(size: 20, weight: .semibold))
                Spacer()
                Action(
                    name: model.refreshingFeeds.isEmpty ? "Refresh All" : "Refreshing…", symbol: "arrow.clockwise", kind: .text,
                    enabled: model.canRefresh
                ) {
                    model.refresh(model.prefs.feeds)
                }.padding(.trailing, 10)
                Action(
                    name: "Add", symbol: "plus", kind: .primary,
                    enabled: !model.busy && !model.isDemo && model.hasEngine
                ) {
                    model.panel = .addSubscription
                }
            }
            RowGroup {
                ForEach(model.prefs.feeds) { feed in
                    if feed.id != model.prefs.feeds.first?.id { Line().padding(.leading, 109) }
                    row(feed)
                }
            }.smoothly(Motion.settle, model.prefs.feeds.map(\.id))
            if model.isDemo {
                FieldHint(text: "Demo subscriptions reset when you quit.")
            } else {
                Label("Scheduled updates run while Span is open.", systemImage: "clock")
                    .font(.system(size: 13)).foregroundStyle(p.muted)
            }
        }
        .alert(
            "Remove \(removing?.name ?? "Subscription")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { feed in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { model.remove(feed.id) }
        } message: { feed in
            Text(model.removalNote(feed))
        }
    }

    private func row(_ feed: Subscription) -> some View {
        let summary = FeedSummary(feed, prefs: model.prefs)
        let selected = model.selectedFeed?.id == feed.id
        let code = selected ? model.regionCode : summary.codes.first ?? Regions.unknown
        return HStack(spacing: 11) {
            Button {
                model.openFeed = feed.id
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
                        FeedStatus(model: model, feed: feed)
                    }
                    Spacer()
                }
            }.buttonStyle(Tap()).help("See servers in \(feed.name)")
            if feed.url != nil {
                SymbolButton(symbol: "arrow.clockwise", label: "Refresh \(feed.name)", size: 14, background: p.wash) {
                    model.refresh([feed])
                }.dimsWhenDisabled().disabled(!model.canRefresh)
            }
            MoreMenu(label: "Manage \(feed.name)") { actions(feed) }
            .dimsWhenDisabled().disabled(model.busy)
        }.frame(height: 97).contentShape(Rectangle()).contextMenu { actions(feed) }
    }

    @ViewBuilder private func actions(_ feed: Subscription) -> some View {
        Button("Edit", systemImage: "pencil") { model.panel = .renameSubscription(feed.id) }.disabled(model.busy)
        if feed.url != nil {
            Button("Refresh", systemImage: "arrow.clockwise") { model.refresh([feed]) }.disabled(!model.canRefresh)
        }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) { removing = feed }.disabled(
            model.busy || model.isDemo)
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
                    HStack(spacing: 5) { ForEach(summary.codes.prefix(8), id: \.self) { Flag(code: $0) } }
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
                        RefreshPicker(refresh: $refresh).disabled(model.isDemo)
                    }.frame(height: 54)
                }
                Line()
                Detail(name: "Source", value: feed.host, height: 50)
            }
            FieldHint(text: "Refreshing keeps your routing rules and saved preferences.")
            HStack {
                if !model.isDemo {
                    Button("Remove Subscription", role: .destructive) { removing = true }
                        .buttonStyle(.plain).foregroundStyle(p.red).dimsWhenDisabled().disabled(model.busy)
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
                Text(model.removalNote(feed))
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
