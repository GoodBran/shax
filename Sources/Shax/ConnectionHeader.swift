import SwiftUI

enum ConnectionHeaderStyle: String, CaseIterable {
    case overview = "Overview"
    case settings = "System Settings"
    case compact = "Compact", route = "Route", skyline = "Skyline", globe = "Original Globe"
}

struct ConnectionHeader: View {
    let model: AppModel
    let toggle: () -> Void

    private var compact: Bool { model.header == .compact || model.selected == nil }
    private var showRoute: Bool { model.header == .route && model.connected }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 12) {
                    StateLight(on: model.connected)
                    Text(model.operation ?? (model.connected ? "Connected" : "Disconnected"))
                        .font(.system(size: compact ? 25 : 29, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.78)
                }
                .padding(.leading, 4)
                if let start = model.started, let server = model.selected {
                    HStack(spacing: 10) {
                        if !showRoute {
                            Label(server.delayText, systemImage: "cellularbars")
                            Text("·")
                        }
                        Label {
                            Text(start, style: .timer).monospacedDigit()
                        } icon: { Image(systemName: "clock") }
                    }
                    .foregroundStyle(.secondary)
                } else {
                    Text(model.selected == nil ? "Add a subscription to begin." : "Using this Mac’s usual network.")
                        .foregroundStyle(.secondary)
                }
                if !compact { action.padding(.top, 10) }
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            if compact {
                action
            } else if let server = model.selected {
                artwork(server)
                    .saturation(model.connected ? 1 : 0.10)
                    .opacity(model.connected ? 1 : 0.58)
            }
        }
        .frame(height: compact ? 92 : 162)
        .padding(.horizontal, compact ? 4 : 12)
    }

    private var action: some View {
        Button(model.connected ? "Disconnect" : model.selected == nil ? "Add Subscription…" : "Connect",
               action: toggle)
            .buttonStyle(.glass)
            .controlSize(.large)
    }

    @ViewBuilder private func artwork(_ server: Server) -> some View {
        switch model.header {
        case .overview, .settings, .compact: EmptyView()
        case .route:
            ServerRoute(server: server, connected: model.connected)
                .frame(maxWidth: 258)
        case .skyline:
            Cityscape(city: server.city)
                .frame(maxWidth: 300)
        case .globe:
            Globe().frame(maxWidth: 256, maxHeight: 166)
        }
    }
}

private struct ServerRoute: View {
    let server: Server
    let connected: Bool

    var body: some View {
        HStack(spacing: 0) {
            endpoint("laptopcomputer", caption: "This Mac")
            VStack(spacing: 7) {
                Text(connected ? "\(server.delayText)" : "Offline")
                    .font(.callout.weight(.medium)).monospacedDigit()
                    .foregroundStyle(.secondary)
                HStack(spacing: 0) {
                    Capsule().fill(.tint.opacity(connected ? 0.56 : 0.18)).frame(height: 1.5)
                    Image(systemName: connected ? "chevron.right" : "xmark")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.tint)
                        .padding(.leading, connected ? -6 : 2)
                }
            }
            .offset(y: -23)
            endpoint("mappin.and.ellipse", caption: server.city)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(connected ? "This Mac to \(server.city), \(server.delayText)" : "Disconnected")
    }

    private func endpoint(_ symbol: String, caption: String) -> some View {
        VStack(spacing: 9) {
            RouteSymbol(symbol: symbol, size: 54)
            Text(caption).fontWeight(.medium)
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(width: 86)
    }
}

struct RouteSymbol: View {
    let symbol: String
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(.tint)
            .frame(width: size, height: size)
            .background(.tint.opacity(0.09), in: Circle())
            .accessibilityHidden(true)
    }
}
