import SwiftUI

struct ConnectionDetails: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var correcting = false
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(correcting ? "Location Label" : "Connection Details").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button(correcting ? "Cancel" : "Done") {
                    if correcting { correcting = false } else { dismiss() }
                }.keyboardShortcut(.defaultAction)
            }
            if correcting, let server = model.selected {
                RegionPicker(model: model, server: server) { correcting = false }
            } else {
                HStack(spacing: 13) {
                    MapArea(code: model.regionCode, w: 70, h: 52).clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Regions.name(model.regionCode)).font(.system(size: 22, weight: .semibold))
                        Text(model.serverLine).foregroundStyle(p.muted).help(model.serverLine)
                            .textSelection(.enabled)
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer()
                    MergeMark(state: model.linkState, size: 30)
                    Text(model.menuStatus).fontWeight(.medium).fixedSize()
                }
                metrics
                settings
            }
        }.padding(24).frame(width: 612)
            .background(p.background)
    }

    private func metric(_ title: String, _ value: String, _ icon: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon).foregroundStyle(color).font(.system(size: 13, weight: .medium))
            Text(value).font(.system(size: 21, weight: .semibold)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metrics: some View {
        let latest = model.rates.last ?? .zero
        return VStack(spacing: 0) {
            HStack {
                metric("Download", Rates.speed(latest.down), "arrow.down.circle.fill", p.accent)
                metric("Upload", Rates.speed(latest.up), "arrow.up.circle.fill", p.green)
                TimelineView(.everyMinute) { time in
                    metric(
                        "Duration", model.started.map { QuickControls.elapsed(time.date.timeIntervalSince($0)) } ?? "—",
                        "clock", p.muted)
                }
                SymbolButton(
                    symbol: model.trafficExpanded ? "chevron.up" : "chevron.down",
                    label: model.trafficExpanded ? "Hide graph" : "Show graph", size: 12, background: p.wash
                ) {
                    model.trafficExpanded.toggle()
                }
            }.padding(.horizontal, 20).padding(.vertical, 14)
            if model.trafficExpanded {
                ZStack {
                    VStack {
                        ForEach(0..<3, id: \.self) { _ in
                            Line()
                            Spacer()
                        }
                    }
                    TrafficPlot(rates: model.rates)
                }.frame(height: 64).clipped()
                HStack {
                    Text("60 seconds ago")
                    Spacer()
                    Text("Now")
                }.font(.system(size: 12)).foregroundStyle(p.muted)
                    .padding(.horizontal, 20).padding(.bottom, 9).padding(.top, 4)
            }
        }.paper()
    }

    private var settings: some View {
        let custom = model.selected.flatMap { model.prefs.regionOverrides?[$0.id] } != nil
        return VStack(spacing: 0) {
            Detail(
                name: "Connection", value: "\(model.wholeMac ? "Whole Mac" : "Local proxy")  ·  \(model.prefs.policy.rawValue)",
                symbol: "network", height: 36)
            Line()
            Detail(
                name: "Protocol & latency",
                value: "\(model.selected?.transport ?? "—")  ·  \(model.selected?.delayText ?? "—")",
                symbol: "waveform.path.ecg", height: 36)
            Line()
            HStack {
                Label("HTTP / SOCKS5", systemImage: "point.3.connected.trianglepath.dotted")
                Spacer()
                CopyAddress(address: model.localAddress)
            }
            .frame(height: 36)
            if model.sharing {
                Line()
                Detail(name: "Gateway", value: model.address, symbol: "personalhotspot", height: 36)
            }
            Line()
            Button {
                correcting = true
            } label: {
                HStack {
                    Detail(
                        name: "Location label",
                        value: "\(Regions.name(model.regionCode))  ·  \(custom ? "Custom":"Provider")", symbol: "map",
                        height: 36)
                    NextArrow()
                }
            }.buttonStyle(Tap()).disabled(model.selected == nil)
            Line()
            Detail(name: "Exit location", value: "Unchecked", symbol: "globe", height: 36)
                .help("Span uses the server name and never contacts an IP location service.")
        }.padding(.horizontal, 18).paper()
    }
}

struct RegionPicker: View {
    let model: AppModel
    let server: Server
    let done: () -> Void
    @State private var query = ""
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        let label = server.original ?? server.city
        let original = Regions.infer(label)
        let codes = ([Regions.unknown] + Regions.codes).filter {
            query.isEmpty || Regions.name($0).localizedStandardContains(query) || $0.localizedStandardContains(query)
        }
        VStack(alignment: .leading, spacing: 14) {
            Headline(
                title: "Where should this server appear?", sub: "Changing the map and label leaves the route unchanged."
            )
            HStack {
                MapArea(code: original, w: 73, h: 51).clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Provider label").font(.system(size: 12)).foregroundStyle(p.muted)
                    Text(label).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(label)
                }
                Spacer()
                Action(name: "Use Provider Label", kind: .text) {
                    model.prefs.setRegion(nil, for: server.id)
                    done()
                }
            }.padding(12).paper()
            Field(hint: "Search countries or regions", value: $query, icon: "magnifyingglass")
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                    ForEach(codes, id: \.self) { code in
                        Button {
                            model.prefs.setRegion(code, for: server.id)
                            done()
                        } label: {
                            HStack {
                                Flag(code: code)
                                Text(Regions.name(code)).lineLimit(1)
                                Spacer()
                                if code == model.prefs.region(for: server) {
                                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(p.accent)
                                }
                            }.padding(.horizontal, 12).frame(height: 42).paper(12)
                        }.buttonStyle(Tap())
                    }
                }
                if codes.isEmpty { Text("No matching regions").foregroundStyle(p.muted) }
            }.frame(height: 218)
        }
    }
}
