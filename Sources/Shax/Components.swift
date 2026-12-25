import SwiftUI

private extension Bundle {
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
        return Bundle.shaxArtwork.image(forResource: "Shax") ?? NSApplication.shared.applicationIconImage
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

struct Globe: View {
    static let artwork: NSImage = {
        let url = Bundle.shaxArtwork.url(forResource: "Globe", withExtension: "png")
        guard let url, let image = NSImage(contentsOf: url) else {
            return NSImage(systemSymbolName: "globe", accessibilityDescription: nil)!
        }
        return image
    }()
    var body: some View {
        Image(nsImage: Self.artwork)
            .resizable().interpolation(.high).scaledToFit().accessibilityHidden(true)
    }
}

struct SheetTitle: View {
    let title: String
    let symbol: String
    var tint: Color = .blue
    var body: some View {
        HStack(spacing: 12) {
            PreferenceIcon(symbol: symbol, tint: tint, size: 34)
            Text(title).font(.title3.weight(.semibold))
        }
    }
}

struct StateLight: View {
    let on: Bool
    var body: some View {
        Circle().fill(on ? Color.green : Color.secondary)
            .frame(width: 11, height: 11)
            .overlay(Circle().inset(by: -4).fill((on ? Color.green : Color.secondary).opacity(0.13)))
            .accessibilityHidden(true)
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

struct PreferenceIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.6, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.gradient, in: .rect(cornerRadius: size * 0.24))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24).strokeBorder(.black.opacity(0.06)))
            .accessibilityHidden(true)
    }
}

/// A network service uses one compact row for its status, switch and settings.
struct ServiceRow: View {
    let symbol: String
    let tint: Color
    let name: String
    let status: String
    @Binding var enabled: Bool
    let infoLabel: String
    let showInfo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            PreferenceIcon(symbol: symbol, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).fontWeight(.medium).lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(enabled ? .green : Color.secondary).frame(width: 7, height: 7)
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle(name, isOn: $enabled).toggleStyle(.switch).labelsHidden()
            Button(infoLabel, systemImage: "info.circle", action: showInfo)
                .labelStyle(.iconOnly)
                .font(.system(size: 16))
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(infoLabel)
        }
        .padding(.vertical, 2)
    }
}

/// Keep control widths readable when the window grows.
struct Pane<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18, content: content)
                .frame(maxWidth: 700)
                .padding(.horizontal, 24)
                .padding(.top, 16).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

struct RowGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .background(.primary.opacity(appearance == .dark ? 0.058 : 0.032), in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.045), lineWidth: 0.75))
    }
}

struct RowTitle: View {
    let title: String
    let symbol: String
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 21)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1).truncationMode(.middle)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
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

struct EditingLock: View {
    var body: some View {
        Label("Disconnect to edit", systemImage: "lock")
            .font(.callout).foregroundStyle(.secondary)
    }
}

extension View {
    /// Apply before `.disabled`, which sets the state this reads.
    func dimsWhenDisabled() -> some View { modifier(DimmedWhenDisabled()) }

    @MainActor func confirmStopSharing(_ model: AppModel, when presented: Binding<Bool>) -> some View {
        alert(model.isDemo ? "Stop simulated Gateway?" : "Stop Gateway and disconnect?", isPresented: presented) {
            Button("Cancel", role: .cancel) {}
            Button("Stop Sharing", role: .destructive) { model.setConnected(false) }
        } message: {
            Text(model.isDemo ? "This only ends the demo session." : "Restore each device’s router and DNS settings before disconnecting.")
        }
    }
}
