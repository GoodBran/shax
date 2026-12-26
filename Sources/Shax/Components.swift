import SwiftUI

extension Bundle {
    static var shaxArtwork: Bundle {
        #if SHAX_DISTRIBUTION
            return .main
        #else
            return Bundle.main.bundleURL.pathExtension == "app" ? .main : .module
        #endif
    }
}

struct AppMark: View {
    let size: CGFloat

    private static let artwork: NSImage = {
        // SwiftPM runs outside the app bundle, so it carries the compiled fallback.
        return Bundle.shaxArtwork.image(forResource: "Span") ?? NSApplication.shared.applicationIconImage
    }()

    var body: some View {
        // The visible macOS tile occupies 80% of the square icon canvas.
        Image(nsImage: Self.artwork)
            .resizable().interpolation(.high).scaledToFit()
            .frame(width: size * 1.25, height: size * 1.25)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct SheetTitle: View {
    let title: String
    let symbol: String
    var tint: Color = .blue
    var body: some View {
        HStack(spacing: 12) {
            Badge(symbol: symbol, color: tint, size: 34)
            Text(title).font(.title3.weight(.semibold))
        }
    }
}

struct FieldHint: View {
    let text: String
    var body: some View {
        Text(text).font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct Pane<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13, content: content)
                .frame(maxWidth: 720)
                .padding(.horizontal, 39)
                .padding(.top, 4).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

struct RowGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .paper()
    }
}

struct InfoButton: View {
    let title: String
    let text: String
    @State private var presented = false

    var body: some View {
        Button(title, systemImage: "info.circle") { presented.toggle() }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .foregroundStyle(.secondary).help(title)
            .popover(isPresented: $presented) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline)
                    Text(text).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16).frame(width: 264)
            }
    }
}

struct CopyAddress: View {
    let address: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(address).monospacedDigit().textSelection(.enabled).foregroundStyle(.secondary)
            Button(copied ? "Copied" : "Copy Address", systemImage: copied ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(address, forType: .string)
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .contentTransition(.symbolEffect(.replace)).smoothly(Motion.page, copied)
            .foregroundStyle(copied ? Color.green : Color.accentColor)
            .frame(width: 18)
            .help(copied ? "Copied" : "Copy address")
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
    }
}

/// An explicit foreground style hides the system's disabled appearance, so restore it.
private struct DimmedWhenDisabled: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View { content.opacity(enabled ? 1 : 0.38) }
}

extension View {
    /// Apply before `.disabled`, which sets the state this reads.
    func dimsWhenDisabled() -> some View { modifier(DimmedWhenDisabled()) }

    /// Stopping keeps this Mac connected, unless someone asked to disconnect it as well.
    @MainActor func confirmStopSharing(
        _ model: AppModel, disconnecting: Bool, when presented: Binding<Bool>
    ) -> some View {
        alert(disconnecting ? "Stop sharing and disconnect?" : "Stop sharing?", isPresented: presented) {
            Button("Cancel", role: .cancel) {}
            Button(disconnecting ? "Disconnect" : "Stop Sharing", role: .destructive) {
                if disconnecting { model.setConnected(false) } else { model.stopSharing() }
            }
        } message: {
            Text(
                model.isDemo
                    ? "This only changes the demo."
                    : "Restore each device’s router and DNS settings first."
                        + (disconnecting ? "" : " This Mac reconnects for itself in a few seconds."))
        }
    }
}

/// Explains a lost connection, and lets someone who meant to stop leave it that way.
struct LossControls: View {
    let model: AppModel
    let loss: AppModel.Loss
    var body: some View {
        HStack(spacing: 2) {
            InfoButton(title: "Why the connection ended", text: loss.reason)
            SymbolButton(symbol: "xmark", label: "Dismiss", size: 11, action: model.dismissLoss)
                .dimsWhenDisabled().disabled(model.busy)
        }
    }
}

private struct ConnectionTint: ViewModifier {
    let state: LinkState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        let color: Double =
            switch state {
            case .connected: 1
            case .connecting: 0.7
            case .disconnected, .lost: 0.35
            }
        content.saturation(color).animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: color)
    }
}

extension View {
    /// Let the color flow into the map as the connection comes up.
    func connectionTint(_ state: LinkState) -> some View { modifier(ConnectionTint(state: state)) }
}
