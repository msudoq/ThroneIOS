import SwiftUI

public struct RoutingTabView: View {
    @EnvironmentObject private var appState: AppState
    @State private var editingRoute: RouteProfile?
    @State private var isCreatingRoute = false

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section(appState.isRussian ? "Управление" : "Control & Diagnostics") {
                    NavigationLink {
                        RouteTesterView()
                    } label: {
                        Label(appState.t("routing.tester"), systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                    }
                    NavigationLink {
                        OutboundGroupsView()
                    } label: {
                        Label(appState.t("routing.groups"), systemImage: "square.stack.3d.up")
                    }
                    NavigationLink {
                        ClashDashboardWebView()
                    } label: {
                        Label(appState.t("routing.dashboard"), systemImage: "gauge.with.dots.needle.67percent")
                    }
                    NavigationLink {
                        RuleSetBrowserView()
                    } label: {
                        Label("\(appState.t("routing.rulesets")) (\(RuleSetCatalog.shared.count))", systemImage: "list.bullet.rectangle")
                    }
                }

                Section(appState.t("routing.profiles")) {
                    ForEach(appState.routes) { rp in
                        HStack {
                            Button {
                                appState.settings.currentRouteId = rp.id
                                appState.saveSettingsQuietly()
                                appState.reloadAll()
                            } label: {
                                HStack {
                                    Image(systemName: appState.settings.currentRouteId == rp.id ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(appState.settings.currentRouteId == rp.id ? .green : .secondary)
                                    VStack(alignment: .leading) {
                                        Text(rp.name).foregroundStyle(.primary)
                                        Text("\(rp.rules.count) rules • final: \(OutboundIds.toName(rp.defaultOutboundId))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Spacer()
                            Button {
                                editingRoute = rp
                            } label: {
                                Image(systemName: "pencil.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                        .swipeActions {
                            if rp.id != 1 {
                                Button(role: .destructive) {
                                    appState.deleteRouteProfile(id: rp.id)
                                } label: {
                                    Label(appState.t("action.delete"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                Section(appState.t("routing.presets")) {
                    ForEach(RoutePresets.all(), id: \.name) { preset in
                        Button {
                            appState.saveRouteProfile(preset)
                            appState.toastMessage = appState.isRussian ? "Пресет добавлен" : "Preset added"
                        } label: {
                            Label(preset.name, systemImage: "plus.square.on.square")
                        }
                    }
                }
            }
            .navigationTitle(appState.t("routing.title"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isCreatingRoute = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $isCreatingRoute) {
                RouteProfileEditorView(route: RouteProfile())
            }
            .sheet(item: $editingRoute) { route in
                RouteProfileEditorView(route: route)
            }
        }
    }
}

public struct RouteProfileEditorView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var route: RouteProfile
    @State private var editingRuleIndex: Int?
    @State private var isAddingRule = false

    public init(route: RouteProfile) {
        _route = State(initialValue: route)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(appState.isRussian ? "Название" : "Name", text: $route.name)
                    Picker(appState.isRussian ? "Маршрут по умолчанию" : "Default Outbound", selection: $route.defaultOutboundId) {
                        Text("Proxy").tag(OutboundIds.proxy)
                        Text("Direct").tag(OutboundIds.direct)
                        Text("Block").tag(OutboundIds.block)
                    }
                }

                Section(appState.isRussian ? "Правила (\(route.rules.count))" : "Rules (\(route.rules.count))") {
                    ForEach(Array(route.rules.enumerated()), id: \.element.id) { idx, rule in
                        HStack {
                            Toggle("", isOn: Binding(
                                get: { !route.rules[idx].disabled },
                                set: { route.rules[idx].disabled = !$0 }
                            ))
                            .labelsHidden()
                            Button {
                                editingRuleIndex = idx
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(rule.name.isEmpty ? "Rule #\(idx + 1)" : rule.name)
                                        .foregroundStyle(.primary)
                                    Text("\(rule.action) → \(OutboundIds.toName(rule.outboundId))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onMove { from, to in
                        route.rules.move(fromOffsets: from, toOffset: to)
                    }
                    .onDelete { offsets in
                        route.rules.remove(atOffsets: offsets)
                    }

                    Button {
                        isAddingRule = true
                    } label: {
                        Label(appState.isRussian ? "Добавить правило" : "Add Rule", systemImage: "plus.circle")
                    }
                }
            }
            .navigationTitle(route.name.isEmpty ? appState.t("routing.new_profile") : route.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("action.cancel")) { dismiss() }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    EditButton()
                    Button(appState.t("action.save")) {
                        appState.saveRouteProfile(route)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $isAddingRule) {
                RouteRuleEditorView(rule: RouteRule()) { newRule in
                    route.rules.append(newRule)
                }
            }
            .sheet(isPresented: Binding(
                get: { editingRuleIndex != nil },
                set: { if !$0 { editingRuleIndex = nil } }
            )) {
                if let idx = editingRuleIndex, idx < route.rules.count {
                    RouteRuleEditorView(rule: route.rules[idx]) { updated in
                        route.rules[idx] = updated
                    }
                }
            }
        }
    }
}

public struct RouteRuleEditorView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var rule: RouteRule
    let onSave: (RouteRule) -> Void

    public init(rule: RouteRule, onSave: @escaping (RouteRule) -> Void) {
        _rule = State(initialValue: rule)
        self.onSave = onSave
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section(appState.isRussian ? "Действие" : "Action") {
                    TextField(appState.isRussian ? "Имя правила" : "Rule Name", text: $rule.name)
                    Picker("Action", selection: $rule.action) {
                        Text("route").tag("route")
                        Text("reject").tag("reject")
                        Text("sniff").tag("sniff")
                        Text("hijack-dns").tag("hijack-dns")
                    }
                    if rule.action == "route" {
                        Picker("Outbound", selection: $rule.outboundId) {
                            Text("Proxy").tag(OutboundIds.proxy)
                            Text("Direct").tag(OutboundIds.direct)
                            Text("Block").tag(OutboundIds.block)
                            ForEach(appState.allProfiles) { p in
                                Text("\(p.name) (\(p.type.displayName))").tag(p.id)
                            }
                        }
                    }
                    Toggle("Invert Match", isOn: $rule.invert)
                }

                Section(appState.isRussian ? "Условия (через запятую)" : "Matchers (comma-separated)") {
                    TextField("Domain", text: csvBinding($rule.domain))
                    TextField("Domain Suffix", text: csvBinding($rule.domainSuffix))
                    TextField("Domain Keyword", text: csvBinding($rule.domainKeyword))
                    TextField("IP CIDR", text: csvBinding($rule.ipCIDR))
                    Toggle("IP is Private", isOn: $rule.ipIsPrivate)
                    TextField("Ports", text: csvBinding($rule.port))
                    TextField("Rule-Set (e.g. geoip-ru,geosite-cn)", text: csvBinding($rule.ruleSet))
                    TextField("Protocol (http,tls,quic)", text: $rule.protocolNames)
                }
            }
            .navigationTitle(rule.name.isEmpty ? "Rule" : rule.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(appState.t("action.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(appState.t("action.save")) { onSave(rule); dismiss() }
                }
            }
        }
    }

    private func csvBinding(_ target: Binding<[String]>) -> Binding<String> {
        Binding(
            get: { target.wrappedValue.joined(separator: ",") },
            set: {
                target.wrappedValue = $0
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
        )
    }
}
