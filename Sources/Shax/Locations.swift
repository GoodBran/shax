import SwiftUI

struct LocationTile: View {
    static let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: 3)
    let model: AppModel
    let code: String
    let server: Server
    let browse: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Paint(scheme)
        let selected = code == model.regionCode
        let s = RoundedRectangle(cornerRadius: 15, style: .continuous)
        let star = model.prefs.favorites?.contains(code) == true
        let name = Regions.name(code)
        Button(action: action) {
            VStack(spacing: 0) {
                GeometryReader { geo in MapArea(code: code, w: geo.size.width, h: geo.size.height) }
                    .frame(height: browse ? 110 : 104)
                HStack(spacing: 8) {
                    Text(Regions.flag(code)).font(.system(size: 18)).accessibilityHidden(true)
                    Text(name).font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.78)
                    Spacer(minLength: 1)
                    if server.latency != nil {
                        Text(server.delayText).font(.system(size: 12)).foregroundStyle(
                            server.latency == 0 ? p.red : p.muted
                        ).fixedSize()
                    }
                }.frame(height: 43).padding(.horizontal, 13)
            }.background(p.paper).clipShape(s)
                .overlay(s.strokeBorder(p.line, lineWidth: 0.65))
                .overlay(s.inset(by: -2.5).strokeBorder(selected ? p.accent : .clear, lineWidth: 1.8))
        }.buttonStyle(Tap()).accessibilityAddTraits(selected ? .isSelected : [])
            .help(browse ? "See servers in \(name)" : model.quickTitle(for: server))
            .disabled(!browse && model.busy)
            .overlay(alignment: .topTrailing) {
                if browse {
                    Button {
                        model.prefs.toggleFavorite(code)
                    } label: {
                        Image(systemName: star ? "star.fill" : "star").font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(star ? Color(0xF79403) : p.subtitle).frame(width: 26, height: 26)
                            .background(p.glass, in: Circle())
                    }.buttonStyle(Tap()).padding(8).help(star ? "Remove from favorites" : "Add to favorites")
                        .accessibilityLabel(star ? "Remove \(name) from favorites" : "Add \(name) to favorites")
                }
            }
    }
}

struct ServersView: View {
    let model: AppModel
    let searchRequest: Int
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool
    @State private var search = ""
    @State private var favorites = false
    @State private var grid = 0
    private var p: Paint { Paint(scheme) }
    var body: some View {
        let results = model.prefs.locations(search: search, onlyFavorites: favorites)
        Group {
            if let code = model.browsingCode, let group = results.first(where: { $0.id == code }) {
                servers(group)
            } else {
                VStack(spacing: 0) {
                    TitleBar(model: model, title: "Locations")
                    if model.empty { AddPrompt(model: model) } else { locations(results) }
                }
            }
        }
        .onChange(of: searchRequest) { focused = true }
        .onChange(of: results.map(\.id)) {
            grid = min(grid, max(0, (results.count - 1) / 6))
            if let code = model.browsingCode, !results.contains(where: { $0.id == code }) { model.browsingCode = nil }
        }
    }

    private var test: some View {
        Action(
            name: model.operation ?? "Test Latency", symbol: "waveform.path.ecg",
            enabled: !model.busy && model.hasEngine, perform: model.testLatency)
    }
    private func locations(_ results: [LocationGroup]) -> some View {
        let pageCount = (results.count + 5) / 6
        return VStack(spacing: 17) {
            HStack {
                Headline(title: favorites ? "Favorites" : "All locations")
                test
            }
            HStack(spacing: 12) {
                Field(hint: "Search locations, servers or subscriptions", value: $search, icon: "magnifyingglass")
                    .focused($focused).onChange(of: search) { grid = 0 }
                    .onAppear { if searchRequest > 0 { focused = true } }
                    .onKeyPress(.escape) {
                        search = ""
                        focused = false
                        return .handled
                    }
                Tabs(names: ["All", "Favorites"], selected: favorites ? 1 : 0, width: 83) { i in
                    favorites = i == 1
                    grid = 0
                }
            }
            if results.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: favorites ? "star" : "magnifyingglass").font(.system(size: 34)).foregroundStyle(
                        p.muted)
                    Text(favorites && search.isEmpty ? "Star a location to add it here" : "No matching locations")
                        .font(.system(size: 18, weight: .medium))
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
            } else {
                LazyVGrid(columns: LocationTile.columns, spacing: 17) {
                    ForEach(Array(results.dropFirst(grid * 6).prefix(6))) { item in
                        if let first = item.servers.first {
                            LocationTile(model: model, code: item.id, server: first, browse: true) {
                                model.browsingCode = item.id
                            }
                        }
                    }
                }.padding(.top, 3)
            }
            Spacer(minLength: 0)
            HStack {
                Text("\(results.count) location\(results.count == 1 ? "" : "s")  ·  Select a location to see servers")
                    .foregroundStyle(p.muted)
                Spacer()
                if pageCount > 1 {
                    SymbolButton(symbol: "chevron.left", label: "Previous locations", size: 12, background: p.wash) {
                        grid -= 1
                    }
                    .dimsWhenDisabled().disabled(grid == 0)
                    Text("\(grid+1) of \(pageCount)").monospacedDigit().padding(.horizontal, 4)
                    SymbolButton(symbol: "chevron.right", label: "More locations", size: 12, background: p.wash) {
                        grid += 1
                    }
                    .dimsWhenDisabled().disabled(grid + 1 >= pageCount)
                }
            }.font(.system(size: 13))
        }.frame(maxWidth: 960).padding(.horizontal, 26).padding(.top, 6).padding(.bottom, 20)
    }

    private func servers(_ group: LocationGroup) -> some View {
        let count = group.servers.count
        return VStack(spacing: 0) {
            GeometryReader { geo in
                MapArea(code: group.id, w: geo.size.width, h: 204, large: true)
                    .overlay(alignment: .leading) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(group.name).font(.system(size: 38, weight: .semibold)).tracking(-0.75).foregroundStyle(
                                p.title
                            )
                            .lineLimit(1).minimumScaleFactor(0.6)
                            Text(count == 1 ? "1 server" : "\(count) servers").font(.system(size: 15, weight: .medium))
                                .foregroundStyle(p.subtitle)
                        }.frame(maxWidth: geo.size.width * 0.5, alignment: .leading).padding(.leading, 31).padding(
                            .top, 27)
                    }
                    .overlay(alignment: .top) { TitleBar(model: model, title: "") }
            }.frame(height: 204)
            HStack {
                Text("Choose a server").font(.system(size: 18, weight: .semibold))
                Spacer()
                test
            }.frame(maxWidth: 900).padding(.horizontal, 30).padding(.top, 15)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(group.servers) { server in
                        if server.id != group.servers.first?.id { Line().padding(.leading, 34) }
                        serverRow(
                            server,
                            fastest: count > 1 && server.id == group.servers.first?.id && (server.latency ?? 0) > 0)
                    }
                }.padding(.horizontal, 19).paper().frame(maxWidth: 900).padding(.horizontal, 30).padding(.top, 12)
            }.scrollBounceBehavior(.basedOnSize)
            Label(
                model.connected
                    ? "Choosing a server switches your current connection."
                    : "Choose a server, then connect from Home.", systemImage: "info.circle"
            )
            .font(.system(size: 13)).foregroundStyle(p.muted).frame(maxWidth: 900, alignment: .leading)
            .padding(.horizontal, 30).padding(.vertical, 17)
        }
    }

    private func serverRow(_ server: Server, fastest: Bool) -> some View {
        let on = model.selected?.id == server.id
        let provider = model.prefs.feeds.first { server.id.hasPrefix($0.prefix) }?.name
        return HStack(spacing: 9) {
            Button {
                if !on { model.pick(server.id) }
                model.page = .connection
            } label: {
                HStack(spacing: 15) {
                    Choice(selected: on)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(server.city).font(.system(size: 15, weight: .medium))
                        Text([provider, server.transport].compactMap { $0 }.joined(separator: "  ·  "))
                            .font(.system(size: 13)).foregroundStyle(p.muted)
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if fastest {
                        Text("Fastest").font(.system(size: 12, weight: .medium)).foregroundStyle(p.green)
                            .padding(.horizontal, 9).frame(height: 22).background(p.green.opacity(0.1), in: Capsule())
                    }
                    if let latency = server.latency {
                        Image(systemName: latency > 0 ? "cellularbars" : "exclamationmark.circle")
                            .font(.system(size: 14)).foregroundStyle(latency > 0 ? p.green : p.red)
                    }
                    Text(server.delayText).monospacedDigit().foregroundStyle(p.muted).frame(
                        minWidth: 53, alignment: .trailing)
                }.frame(height: 71)
            }.buttonStyle(Tap()).disabled(model.busy).accessibilityAddTraits(on ? .isSelected : [])
                .help(model.quickTitle(for: server))
            SymbolButton(symbol: "map", label: "Edit location label for " + server.city, size: 13, background: p.wash) {
                model.panel = .region(server.id)
            }.disabled(model.busy)
        }
    }
}
