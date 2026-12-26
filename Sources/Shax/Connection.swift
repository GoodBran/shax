import SwiftUI

extension AppModel {
    var regionCode: String { selected.map(prefs.region) ?? Regions.unknown }
    var serverLine: String {
        [selectedFeed?.name, selected?.city].compactMap { $0 }.joined(separator: "  ·  ")
    }
    func browse(_ code: String? = nil) {
        page = .servers
        browsingCode = code
    }
}

struct ConnectionView: View {
    let model: AppModel
    @State private var confirmDisconnect = false
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }

    var body: some View {
        Group {
            if model.empty {
                AddPrompt(model: model)
            } else {
                GeometryReader { geo in
                    let width = geo.size.width
                    let height = max(272, geo.size.height - 300)
                    VStack(spacing: 0) {
                        hero(width, height)
                        controls
                        Line().padding(.horizontal, 25)
                        recent.frame(maxWidth: 980).padding(.horizontal, 26).padding(.top, 17)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            SymbolButton(symbol: "gearshape", label: "Settings", background: p.glass) {
                model.page = .settings
            }.padding(.trailing, 19).padding(.top, 12)
        }
        .confirmStopSharing(model, when: $confirmDisconnect)
    }

    private func hero(_ w: CGFloat, _ h: CGFloat) -> some View {
        let code = model.regionCode
        return Button {
            model.browse()
        } label: {
            MapArea(code: code, w: w, h: h, large: true)
                .saturation(model.connected ? 1 : 0.45)
                .overlay(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 12) {
                            Text(Regions.name(code)).font(.system(size: 49, weight: .semibold)).tracking(-1.05)
                                .lineLimit(1).minimumScaleFactor(0.56)
                            Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold))
                                .frame(width: 27, height: 27).background(p.glass, in: Circle())
                        }
                        Text(model.serverLine).font(.system(size: 16, weight: .medium)).foregroundStyle(p.subtitle)
                            .lineLimit(1).truncationMode(.middle).padding(.leading, 2)
                    }.frame(maxWidth: w * 0.48, alignment: .leading).foregroundStyle(p.title).padding(.leading, 32)
                        .offset(y: -5)
                }
        }.buttonStyle(.plain).help("Choose a location or server")
            .overlay(alignment: .bottomLeading) {
                if model.sharing {
                    Button {
                        model.page = .gateway
                    } label: {
                        Label(model.gatewayStatus, systemImage: "personalhotspot").font(
                            .system(size: 13, weight: .medium)
                        )
                        .padding(.horizontal, 12).frame(height: 30).foregroundStyle(p.title).background(
                            p.glass, in: Capsule())
                    }.buttonStyle(Tap()).padding(.leading, 33).padding(.bottom, 32)
                }
            }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button {
                model.panel = .details
            } label: {
                HStack(spacing: 12) {
                    if model.busy { ProgressView().controlSize(.small) } else { StatusLight(on: model.connected) }
                    Text(model.menuStatus).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if !model.busy {
                        Text("·").foregroundStyle(p.muted)
                        Text(model.connected ? (model.selected?.delayText ?? "—") : model.mode.rawValue)
                            .foregroundStyle(p.muted)
                        if model.connected && model.trafficExpanded {
                            TrafficPlot(rates: model.rates, compact: true).frame(width: 92).padding(.leading, 8)
                                .allowsHitTesting(false)
                        } else {
                            NextArrow()
                        }
                    }
                }.frame(height: 42)
            }.buttonStyle(Tap()).help("Connection details and traffic")
            Spacer()
            Action(
                name: model.sharing ? "Gateway" : "Share", symbol: "personalhotspot", wide: model.sharing ? 115 : 100
            ) {
                model.page = .gateway
            }
            Action(
                name: model.toggleTitle, kind: model.connected ? .strong : .primary, wide: model.sharing ? 142 : 118,
                enabled: model.canToggleConnection
            ) {
                if model.sharing { confirmDisconnect = true } else { model.setConnected(!model.connected) }
            }
        }.padding(.leading, 31).padding(.trailing, 25).frame(height: 75)
    }

    private var recent: some View {
        let recent = model.prefs.homeServers(current: model.selected)
        let hasSuggestions = recent.contains { !(model.prefs.recentServerIDs ?? []).contains($0.id) }
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(hasSuggestions ? "Locations" : "Recent locations").font(.system(size: 15.5, weight: .semibold))
                Spacer()
                Button {
                    model.browse()
                } label: {
                    HStack(spacing: 4) {
                        Text("All locations")
                        NextArrow()
                    }
                    .font(.system(size: 13.5, weight: .medium)).foregroundStyle(p.accent)
                }.buttonStyle(Tap())
            }.frame(height: 20)
            LazyVGrid(columns: LocationTile.columns, spacing: 16) {
                ForEach(recent) { server in
                    let code = model.prefs.region(for: server)
                    LocationTile(model: model, code: code, server: server, browse: false) {
                        if server.id == model.selected?.id { model.browse(code) } else { model.pick(server.id) }
                    }
                }
                if recent.count < 3 {
                    Button {
                        model.browse()
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "plus.circle").font(.system(size: 23))
                            Text("Choose a location")
                        }.frame(maxWidth: .infinity).frame(height: 147).foregroundStyle(p.accent)
                            .background(p.wash, in: RoundedRectangle(cornerRadius: 15))
                    }.buttonStyle(Tap())
                }
            }
        }
    }
}
