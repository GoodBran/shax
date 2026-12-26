import SwiftUI

extension Destination {
    fileprivate var symbol: String {
        switch self {
        case .proxy: "arrow.triangle.turn.up.right.circle.fill"
        case .direct: "arrow.right.circle.fill"
        case .block: "minus.circle.fill"
        }
    }
    fileprivate var note: String {
        switch self {
        case .proxy: "Use the selected server"
        case .direct: "Bypass the proxy"
        case .block: "Deny the connection"
        }
    }
    fileprivate func color(_ p: Paint) -> Color {
        switch self {
        case .proxy: p.accent
        case .direct: p.green
        case .block: p.red
        }
    }
}

struct RulesView: View {
    @Bindable var model: AppModel
    @State private var lookup = ""
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }
    private var active: Bool { model.prefs.policy == .rules }
    private var editable: Bool { active && !model.locked }

    var body: some View {
        Pane {
            HStack {
                Text("Routing").font(.system(size: 19, weight: .semibold))
                InfoButton(
                    title: "Domain Rules",
                    text:
                        "Rules include subdomains. The most specific match wins. Direct skips the proxy. Block stops the connection."
                )
                Spacer()
                Tabs(names: ["Use Rules", "Proxy All"], selected: active ? 0 : 1, width: 95) { i in
                    model.prefs.policy = i == 0 ? .rules : .all
                }.disabled(model.locked)
            }
            RowGroup {
                ForEach(model.prefs.rules) { rule in
                    Button {
                        model.panel = .editRule(rule.id)
                    } label: {
                        HStack(spacing: 12) {
                            Text(rule.domain).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            tag(rule.destination)
                            if editable { NextArrow() }
                        }.frame(height: 41)
                    }.buttonStyle(Tap()).disabled(!editable).help(rule.domain)
                    Line()
                }
                HStack {
                    Action(name: "Add Rule", symbol: "plus", kind: .text, enabled: editable) { model.panel = .addRule }
                    Spacer()
                    Text("Default route").foregroundStyle(p.muted).font(.system(size: 13))
                    if editable {
                        Picker("Default route", selection: $model.prefs.defaultPath) {
                            ForEach(Destination.allCases, id: \.self) { choice in
                                Label(choice.rawValue, systemImage: choice.symbol).tag(choice)
                            }
                        }.labelsHidden().fixedSize()
                    } else {
                        tag(model.prefs.defaultPath)
                    }
                }.frame(height: 44)
            }.opacity(active ? 1 : 0.55)
            Text("Check a domain").font(.system(size: 15, weight: .semibold)).padding(.top, 3)
            Field(hint: "Domain name", value: $lookup, icon: "magnifyingglass")
                .help("Check a domain locally without visiting the site")
            HStack(spacing: 10) {
                if lookup.isEmpty {
                    Text("Enter a domain to see its route.").foregroundStyle(p.muted)
                } else if let domain = Rule.domain(from: lookup), let destination = model.prefs.route(for: domain) {
                    tag(destination)
                    let match = model.prefs.matchingRule(for: domain)
                    Text(
                        active
                            ? (match.map { "Matches \($0.domain)" } ?? "Uses the default route")
                            : "Proxy All overrides the saved rules."
                    )
                    .foregroundStyle(p.muted).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if destination == .proxy {
                        Text(model.selected?.city ?? "No server").lineLimit(1).foregroundStyle(p.muted)
                            .frame(maxWidth: 160, alignment: .trailing)
                    }
                } else {
                    Text("Enter a valid domain.").foregroundStyle(p.muted)
                }
            }.font(.system(size: 13)).padding(.leading, 3)
        }
    }

    private func tag(_ destination: Destination) -> some View {
        Label(destination.rawValue, systemImage: destination.symbol).foregroundStyle(destination.color(p))
            .font(.system(size: 13, weight: .medium))
    }
}

struct AddRule: View {
    let model: AppModel
    let rule: Rule?
    @State private var domain: String
    @State private var action: Destination
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    init(model: AppModel, rule: Rule? = nil) {
        self.model = model
        self.rule = rule
        _domain = State(initialValue: rule?.domain ?? "")
        _action = State(initialValue: rule?.destination ?? .direct)
    }
    private var normalized: String? { Rule.domain(from: domain) }
    private var duplicate: Bool { model.prefs.rules.contains { $0.id != rule?.id && $0.domain == normalized } }
    private var editable: Bool { !model.locked && model.prefs.policy == .rules }

    var body: some View {
        let p = Paint(scheme)
        VStack(alignment: .leading, spacing: 14) {
            Headline(
                title: rule == nil ? "Add a rule" : "Edit rule",
                sub: "A rule applies to the domain and its subdomains. The most specific match wins.")
            Text("Domain").fontWeight(.semibold)
            Field(hint: "example.com", value: $domain, icon: "globe")
            if duplicate {
                Text("A rule for this domain already exists.").foregroundStyle(p.red)
            } else if let normalized, normalized != domain {
                FieldHint(text: "Applies to \(normalized) and its subdomains.")
            } else if !domain.isEmpty && normalized == nil {
                Text("Enter a valid domain.").foregroundStyle(p.red)
            }
            Text("Route").fontWeight(.semibold)
            RowGroup {
                ForEach(Destination.allCases, id: \.self) { route in
                    Button {
                        action = route
                    } label: {
                        HStack(spacing: 14) {
                            Badge(symbol: route.symbol, color: route.color(p), size: 32)
                            Text(route.rawValue).fontWeight(.medium)
                            Text(route.note).foregroundStyle(p.muted)
                            Spacer()
                            Choice(selected: action == route)
                        }.frame(height: 51)
                    }.buttonStyle(Tap()).accessibilityAddTraits(action == route ? .isSelected : [])
                    if route != .block { Line().padding(.leading, 46) }
                }
            }
            HStack {
                if let rule {
                    Button("Delete Rule", role: .destructive) {
                        model.prefs.rules.removeAll { $0.id == rule.id }
                        dismiss()
                    }.buttonStyle(.plain).foregroundStyle(p.red).disabled(!editable)
                }
                Spacer()
                Action(name: "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Action(
                    name: "Save Rule", kind: .primary, enabled: editable && !duplicate && normalized != nil,
                    perform: save
                )
                .keyboardShortcut(.defaultAction)
            }
        }.spanSheet()
    }

    private func save() {
        guard let normalized, editable, !duplicate else { return }
        if let rule {
            guard let index = model.prefs.rules.firstIndex(where: { $0.id == rule.id }) else { return }
            model.prefs.rules[index] = Rule(id: rule.id, domain: normalized, destination: action)
        } else {
            model.prefs.rules.append(Rule(domain: normalized, destination: action))
        }
        dismiss()
    }
}
