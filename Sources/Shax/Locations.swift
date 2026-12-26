import SwiftUI

/// One line in a list of locations or servers. The Locations list and menu bar panel share it.
struct LocationRow<Detail: View, Trailing: View>: View {
    var code: String?
    let name: String
    let latency: Int?
    var selected = false
    var height: CGFloat = 58
    let action: () -> Void
    @ViewBuilder var detail: () -> Detail
    /// Extra controls beside the row. They get their own clicks.
    @ViewBuilder var trailing: (_ hovering: Bool) -> Trailing
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Paint(scheme)
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 11) {
                    if let code { Flag(code: code, size: 20) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(p.strong)
                        detail().font(.system(size: 12.5)).foregroundStyle(p.muted)
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }.frame(maxHeight: .infinity).padding(.leading, 12)
            }.buttonStyle(Tap()).accessibilityAddTraits(selected ? .isSelected : [])
            HStack(spacing: 6) {
                trailing(hovering)
                if let latency {
                    Text(latency > 0 ? "\(latency) ms" : "Timeout").monospacedDigit().font(.system(size: 13))
                        .foregroundStyle(latency > 0 ? p.muted : p.red).fixedSize().allowsHitTesting(false)
                        .contentTransition(.numericText()).smoothly(Motion.settle, latency)
                }
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.accent).padding(.leading, 4).accessibilityHidden(true)
                }
            }.padding(.trailing, 12)
        }
        .frame(height: height)
        .background(
            selected ? p.accent.opacity(p.dark ? 0.2 : 0.13) : hovering ? p.wash : .clear,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .contentShape(Rectangle()).onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }
}

/// The list floats over a map of the location being viewed.
struct ServersView: View {
    static let panelWidth: CGFloat = 312
    let model: AppModel
    let searchRequest: Int
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var search = ""
    @State private var favorites = false
    @State private var arrived = false
    private var p: Paint { Paint(scheme) }

    var body: some View {
        let results = model.prefs.locations(search: search, onlyFavorites: favorites)
        Group {
            if model.empty {
                VStack(spacing: 0) {
                    TitleBar(model: model, title: "Locations")
                    AddPrompt(model: model)
                }
            } else {
                let group = results.first { $0.id == model.browsingCode }
                ZStack(alignment: .topLeading) {
                    map(group?.id ?? model.regionCode)
                    // The list glides in over a map that is already there.
                    panel(results, group).offset(x: arrived || reduceMotion ? 0 : -26)
                        .onAppear { withAnimation(.smooth(duration: 0.32)) { arrived = true } }
                }
                .overlay(alignment: .top) { TitleStrip() }
                .overlay(alignment: .topTrailing) {
                    SymbolButton(symbol: "xmark", label: "Return to connection", size: 13, background: p.glass) {
                        model.page = .connection
                    }.padding(.trailing, 19).padding(.top, 12)
                }
            }
        }
        .onChange(of: searchRequest) { focused = true }
        .onChange(of: results.map(\.id)) {
            if let code = model.browsingCode, !results.contains(where: { $0.id == code }) { model.browsingCode = nil }
        }
    }

    private func map(_ code: String) -> some View {
        GeometryReader { geo in
            ZStack {
                MapArea(code: code, w: geo.size.width, h: geo.size.height, large: true, fog: false)
                    .id(code).transition(.opacity)
            }.smoothly(Motion.map, code)
        }
    }

    private func panel(_ results: [LocationGroup], _ group: LocationGroup?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                if group != nil {
                    SymbolButton(symbol: "chevron.left", label: "All locations", size: 13, background: p.wash) {
                        model.browsingCode = nil
                    }.padding(.trailing, 4).transition(.swap)
                }
                Text(group?.name ?? "Locations").font(.system(size: 21, weight: .bold)).lineLimit(1)
                    .minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                    .id(group?.id).transition(.swap)
                Spacer(minLength: 4)
                if group == nil {
                    SymbolButton(
                        symbol: favorites ? "star.fill" : "star", label: favorites ? "Show all" : "Show favorites",
                        size: 14, background: p.wash
                    ) { favorites.toggle() }
                    .foregroundStyle(favorites ? Color.favorite : p.strong).transition(.swap)
                }
                if model.busy {
                    ProgressView().controlSize(.small).frame(width: 31, height: 31)
                        .accessibilityLabel(model.operation ?? "")
                } else {
                    SymbolButton(
                        symbol: "waveform.path.ecg", label: "Test Latency", size: 14, background: p.wash,
                        action: model.testLatency
                    ).dimsWhenDisabled().disabled(!model.hasEngine)
                }
            }.frame(height: 34).padding(.leading, group == nil ? 12 : 4).padding(.trailing, 6)
            searchField.padding(.horizontal, 2).padding(.top, 12).padding(.bottom, 8)
            // Servers come in from the right, and the way back leads left.
            ZStack {
                if let group {
                    scroll(group.servers.first { $0.id == model.selected?.id }?.id) {
                        ForEach(group.servers) { serverRow($0, in: group) }
                    }.transition(.swap(x: 30))
                } else if results.isEmpty {
                    nothing.transition(.swap)
                } else {
                    scroll(model.regionCode) { ForEach(results) { locationRow($0) } }
                        .smoothly(search.isEmpty ? Motion.settle : nil, results.map(\.id))
                        .transition(.swap(x: -30))
                }
            }.padding(.horizontal, 10).clipped().padding(.horizontal, -10)
        }
        .smoothly(Motion.settle, group?.id).smoothly(Motion.settle, favorites)
        .padding(.top, 48).padding([.horizontal, .bottom], 10)
        .frame(width: Self.panelWidth).frame(maxHeight: .infinity)
        .background(p.background.opacity(0.94), in: shape)
        .overlay(shape.strokeBorder(p.line, lineWidth: 0.7))
        .shadow(color: .black.opacity(p.dark ? 0.35 : 0.16), radius: 14, y: 6)
        .padding(10)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(p.muted)
            TextField("Search", text: $search).textFieldStyle(.plain)
                .accessibilityLabel("Search locations, servers or subscriptions")
                .focused($focused)
                .onAppear { if searchRequest > 0 { focused = true } }
                .onKeyPress(.escape) {
                    search = ""
                    focused = false
                    return .handled
                }
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(p.muted.opacity(0.78))
                }.buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .font(.system(size: 14)).padding(.horizontal, 12).frame(height: 36)
        .background(p.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func scroll<Rows: View>(_ target: String?, @ViewBuilder rows: @escaping () -> Rows) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2, content: rows)
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onAppear { if let target { proxy.scrollTo(target) } }
        }
    }

    private func locationRow(_ group: LocationGroup) -> some View {
        let count = group.servers.count
        let current = group.id == model.regionCode
        let star = model.prefs.favorites?.contains(group.id) == true
        let starLabel = star ? "Remove \(group.name) from favorites" : "Add \(group.name) to favorites"
        return LocationRow(
            code: group.id, name: group.name, latency: group.servers.first?.latency, selected: current
        ) {
            // With one server there is nothing to choose between.
            if count == 1, let server = group.servers.first { choose(server) } else { model.browsingCode = group.id }
        } detail: {
            Text(count == 1 ? "1 server" : "\(count) servers")
        } trailing: { hovering in
            Button { model.prefs.toggleFavorite(group.id) } label: {
                Image(systemName: star ? "star.fill" : "star").font(.system(size: 12.5, weight: .medium))
                    .contentTransition(.symbolEffect(.replace)).smoothly(Motion.page, star)
                    .foregroundStyle(star ? Color.favorite : p.muted).frame(width: 24, height: 30)
                    .contentShape(Rectangle())
            }.buttonStyle(Tap()).opacity(star || hovering ? 1 : 0).help(starLabel).accessibilityLabel(starLabel)
        }
        .id(group.id)
        .help(count == 1 ? "\(verb) \(group.name)" : "See servers in \(group.name)")
        .disabled(count == 1 && model.busy)
    }

    private func serverRow(_ server: Server, in group: LocationGroup) -> some View {
        let provider = model.prefs.feeds.first { server.id.hasPrefix($0.prefix) }?.name
        let fastest = group.servers.count > 1 && server.id == group.servers.first?.id && (server.latency ?? 0) > 0
        let about = [provider, server.transport].compactMap { $0 }.joined(separator: "  ·  ")
        let edit = "Edit location label for " + server.city
        return LocationRow(
            name: server.city, latency: server.latency, selected: server.id == model.selected?.id
        ) {
            choose(server)
        } detail: {
            if fastest { Text("\(Text("Fastest").foregroundStyle(p.green))  ·  \(about)") } else { Text(about) }
        } trailing: { hovering in
            Button { model.panel = .region(server.id) } label: {
                Image(systemName: "map").font(.system(size: 12.5, weight: .medium)).foregroundStyle(p.muted)
                    .frame(width: 26, height: 30).contentShape(Rectangle())
            }.buttonStyle(Tap()).opacity(hovering ? 1 : 0).help(edit).accessibilityLabel(edit)
        }
        .id(server.id).help("\(verb) \(model.quickTitle(for: server))").disabled(model.busy)
        .contextMenu { ServerActions(model: model, server: server) }
    }

    private var verb: String { model.connected ? "Switch to" : "Connect to" }

    /// Switch or connect, then show it happening on the home screen.
    private func choose(_ server: Server) {
        if !model.connected || server.id != model.selected?.id { model.connect(to: server.id) }
        model.page = .connection
    }

    private var nothing: some View {
        VStack(spacing: 12) {
            Image(systemName: favorites ? "star" : "magnifyingglass").font(.system(size: 30)).foregroundStyle(p.muted)
            Text(favorites && search.isEmpty ? "Star a location to add it here" : "No matching locations")
                .font(.system(size: 15, weight: .medium)).multilineTextAlignment(.center)
            Action(name: "Show all locations", kind: .text) {
                search = ""
                favorites = false
            }
            if !search.isEmpty {
                ForEach(Page.allCases.filter { $0 != .servers && model.matches($0, search: search) }) { page in
                    Button("Open \(page.rawValue)") { model.page = page }.buttonStyle(.link)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
