import SwiftUI

struct RulesView: View {
    @Bindable var model: AppModel
    @State private var lookup = ""
    private var active: Bool { model.prefs.policy == .rules }
    private var editable: Bool { active && !model.locked }

    var body: some View {
        Pane {
            RowGroup {
                HStack(spacing: 8) {
                    RowTitle(title: "Use Rules", symbol: "arrow.triangle.branch",
                             detail: active ? nil : "Proxy All is on")
                    InfoButton(title: "Domain Rules", text: "Rules include subdomains. The most specific match wins. Direct skips the proxy. Block stops the connection.")
                    Spacer()
                    if model.connected { EditingLock() }
                    Toggle("Use Rules", isOn: Binding(get: { active }, set: { model.prefs.policy = $0 ? .rules : .all }))
                        .labelsHidden().toggleStyle(.switch).disabled(model.locked)
                }
                .frame(minHeight: 56)
            }

            RowGroup {
                ForEach($model.prefs.rules) { $rule in
                    HStack(spacing: 10) {
                        action(rule.domain, $rule.destination)
                        Button("Remove \(rule.domain)", systemImage: "minus.circle") {
                            let id = rule.id
                            model.prefs.rules.removeAll { $0.id == id }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                        .frame(width: 16).help("Remove \(rule.domain)").dimsWhenDisabled().disabled(!editable)
                    }
                    .frame(minHeight: 46)
                    Divider()
                }
                action("Other Domains", $model.prefs.defaultPath)
                    .padding(.trailing, 26).frame(minHeight: 46)
                Divider()
                Button("Add Rule…", systemImage: "plus") { model.panel = .addRule }
                    .buttonStyle(.borderless).foregroundStyle(.tint).dimsWhenDisabled().frame(minHeight: 46)
                    .disabled(!editable)
            }

            RowGroup {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Test a Domain", text: $lookup, prompt: Text("Test a domain"))
                        .labelsHidden().textFieldStyle(.plain)
                    if let destination = Rule.domain(from: lookup).flatMap(model.prefs.route) {
                        Text(destination == .proxy ? "Proxy · " + (model.selected?.city ?? "No server") : destination.rawValue)
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: 210, alignment: .trailing)
                    } else if !lookup.isEmpty {
                        Text("Enter a domain").foregroundStyle(.secondary).fixedSize()
                    }
                    if !lookup.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { lookup = "" }
                            .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 46)
                .help("Check a domain locally without visiting the site")
            }
        }
    }

    private func action(_ title: String, _ value: Binding<Destination>) -> some View {
        HStack {
            Text(title).lineLimit(1).truncationMode(.middle).help(title)
            Spacer()
            if editable {
                Picker("Action for \(title)", selection: value) {
                    ForEach(Destination.allCases, id: \.self) { choice in Text(choice.rawValue).tag(choice) }
                }
                .labelsHidden().fixedSize()
            } else {
                Text(value.wrappedValue.rawValue).foregroundStyle(.secondary)
            }
        }
    }
}

struct AddRule: View {
    let model: AppModel
    @State private var domain = ""
    @State private var action: Destination = .direct
    @Environment(\.dismiss) private var dismiss
    private var normalized: String? { Rule.domain(from: domain) }
    private var hint: String {
        if domain.isEmpty { return "Includes every subdomain." }
        guard let normalized else { return "Enter a domain such as example.com." }
        return duplicate ? "A rule for \(normalized) already exists." : "Applies to \(normalized) and its subdomains."
    }
    private var duplicate: Bool { model.prefs.rules.contains { $0.domain == normalized } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetTitle(title: "Add Domain Rule", symbol: "arrow.triangle.branch", tint: .gray)
            VStack(alignment: .leading, spacing: 8) {
                TextField("Domain", text: $domain, prompt: Text("example.com")).labelsHidden().controlSize(.large)
                FieldHint(text: hint)
            }
            Picker("Action", selection: $action) {
                ForEach(Destination.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
            }.pickerStyle(.segmented)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Rule") {
                    guard let normalized else { return }
                    model.prefs.rules.append(Rule(domain: normalized, destination: action))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(duplicate || normalized == nil)
            }
        }
        .padding(24).frame(width: 380)
    }
}
