import Charts
import ShaxKit
import SwiftUI

struct PortEditor: View {
    let model: AppModel
    static let range = 1024...65535
    @State private var input: String
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel) {
        self.model = model
        _input = State(initialValue: String(model.prefs.port))
    }

    static func port(from text: String) -> Int? {
        guard text.allSatisfy(\.isNumber), let port = Int(text), range.contains(port) else { return nil }
        return port
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Proxy Port").font(.headline)
            TextField("Port", text: $input, prompt: Text("1024–65535")).labelsHidden()
            if Self.port(from: input) == nil {
                Text("Enter a number from 1024 to 65535.").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let port = Self.port(from: input), !model.locked else { return }
                    model.prefs.port = port
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(Self.port(from: input) == nil || model.locked)
            }
        }
        .padding(16).frame(width: 244)
    }
}

struct TrafficPlot: View {
    let rates: [Rates]
    var compact = false

    var body: some View {
        Chart {
            trace("Download", .blue, \.down)
            trace("Upload", .teal, \.up)
        }
        .chartXScale(domain: 0...59)
        .chartYScale(domain: 0...max(1024, rates.map { max($0.down, $0.up) }.max() ?? 0))
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .frame(height: compact ? 23 : 64)
        .accessibilityLabel("Network speeds over the last minute")
    }

    @ChartContentBuilder
    private func trace(_ title: String, _ color: Color, _ key: KeyPath<Rates, Double>) -> some ChartContent {
        ForEach(0..<rates.count, id: \.self) { i in
            let x = i + 60 - rates.count
            let y = rates[i][keyPath: key]
            if !compact {
                AreaMark(
                    x: .value("Second", x), yStart: .value("Baseline", 0), yEnd: .value("Bytes/s", y),
                    series: .value("Direction", title)
                )
                .foregroundStyle(
                    .linearGradient(
                        colors: [color.opacity(0.20), color.opacity(0.01)],
                        startPoint: .top, endPoint: .bottom)
                )
                .interpolationMethod(.monotone)
            }
            LineMark(x: .value("Second", x), y: .value("Bytes/s", y), series: .value("Direction", title))
                .lineStyle(.init(lineWidth: compact ? 1.3 : 1.7)).foregroundStyle(color).interpolationMethod(.monotone)
        }
    }
}
