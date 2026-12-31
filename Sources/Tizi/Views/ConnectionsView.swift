import SwiftUI
import TiziCore

enum ConnectionFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case proxy = "代理"
    case direct = "直连"

    var id: String { rawValue }
    var title: String { L10n.tr(rawValue) }
}

enum ConnectionSortOrder: String, CaseIterable, Identifiable {
    case traffic
    case count
    case host

    var id: String { rawValue }

    var title: String {
        switch self {
        case .traffic: return L10n.tr("按流量排序")
        case .count: return L10n.tr("按连接数")
        case .host: return L10n.tr("按域名")
        }
    }
}

private extension ActiveConnectionItem {
    var canRouteDomain: Bool { host != destinationIP && host != "unknown" }
}

struct ConnectionsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var diagnosisHost = ""
    @State private var showDiagnosis = false
    @State private var isSearchPresented = false
    @State private var selectedGroup: GroupID?
    @State private var undo: DomainChange?

    private struct GroupID: Hashable {
        let host: String
        let app: String
        let chains: [String]
        let rule: String
    }

    private var filter: ConnectionFilter {
        ConnectionFilter(rawValue: appState.connectionsFilterRaw) ?? .all
    }

    private var sortOrder: ConnectionSortOrder {
        ConnectionSortOrder(rawValue: appState.connectionsSortRaw) ?? .traffic
    }

    private func computeScopedAndCounts() -> (scoped: [ActiveConnectionItem], proxy: Int, direct: Int) {
        let scoped: [ActiveConnectionItem]
        if let name = appState.connectionsApp {
            scoped = appState.activeConnections.filter { $0.application == name }
        } else {
            scoped = appState.activeConnections
        }
        var proxy = 0
        var direct = 0
        for item in scoped {
            if item.isProxy { proxy += 1 }
            if item.isDirect { direct += 1 }
        }
        return (scoped, proxy, direct)
    }

    private func filterConnections(_ scoped: [ActiveConnectionItem], sorted: Bool) -> [ActiveConnectionItem] {
        var list: [ActiveConnectionItem]
        switch filter {
        case .all: list = scoped
        case .proxy: list = scoped.filter(\.isProxy)
        case .direct: list = scoped.filter(\.isDirect)
        }
        let q = appState.connectionsSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter {
                $0.application.localizedCaseInsensitiveContains(q)
                    || $0.host.localizedCaseInsensitiveContains(q)
                    || $0.destinationIP?.localizedCaseInsensitiveContains(q) == true
                    || $0.rule.localizedCaseInsensitiveContains(q)
                    || $0.outboundLabel.localizedCaseInsensitiveContains(q)
                    || appState.exitLabel(for: $0)?.localizedCaseInsensitiveContains(q) == true
            }
        }
        guard sorted else { return list }
        switch sortOrder {
        case .traffic, .count:
            return list.sorted { a, b in
                let ta = a.download + a.upload
                let tb = b.download + b.upload
                return ta == tb ? a.host.localizedCompare(b.host) == .orderedAscending : ta > tb
            }
        case .host:
            return list.sorted { a, b in
                let cmp = a.host.localizedCompare(b.host)
                return cmp == .orderedSame ? (a.download + a.upload) > (b.download + b.upload) : cmp == .orderedAscending
            }
        }
    }

    var body: some View {
        @Bindable var appState = appState
        Group {
            if !appState.connectionStatus.isConnected {
                disconnectedState
            } else {
                let stats = computeScopedAndCounts()
                let items = filterConnections(stats.scoped, sorted: !appState.connectionsGroupByHost)
                VStack(spacing: 0) {
                    scopeBar(total: stats.scoped.count, proxy: stats.proxy, direct: stats.direct)
                    if let app = appState.connectionsApp {
                        HStack {
                            Button {
                                appState.connectionsApp = nil
                            } label: {
                                Label(appState.applicationTitle(app), systemImage: "xmark.circle.fill")
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: TiziLayout.controlSize)
                                    .background(Color.tiziAccent.opacity(0.1), in: Capsule())
                            }
                            .buttonStyle(HoverHighlightButtonStyle(radius: TiziLayout.controlSize / 2))
                            .accessibilityLabel(L10n.tr("清除应用筛选"))
                            .accessibilityValue(appState.applicationTitle(app))
                            .help(L10n.tr("清除应用筛选"))
                            Spacer()
                        }
                        .padding(.horizontal, TiziLayout.pageInset).padding(.bottom, TiziLayout.compactGap)
                    }
                    Divider()
                    if items.isEmpty {
                        emptyConnectionsState
                    } else {
                        connectionsList(items)
                    }
                }
                .searchable(
                    text: $appState.connectionsSearchText,
                    isPresented: $isSearchPresented,
                    placement: .toolbar,
                    prompt: L10n.tr("搜索应用、域名、IP 或分流规则")
                )
            }
        }
        .onChange(of: appState.searchRequested, initial: true) { _, requested in
            guard requested else { return }
            appState.searchRequested = false
            if appState.connectionStatus.isConnected {
                isSearchPresented = true
            }
        }
        .toolbar {
            if appState.connectionStatus.isConnected {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        appState.connectionsPaused.toggle()
                    } label: {
                        Label(
                            appState.connectionsPaused ? L10n.tr("继续刷新") : L10n.tr("暂停刷新"),
                            systemImage: appState.connectionsPaused ? "play.fill" : "pause.fill"
                        )
                    }
                    .help(appState.connectionsPaused ? L10n.tr("继续刷新连接列表") : L10n.tr("仅暂停列表刷新，保留网络连接"))

                    Button(role: .destructive) {
                        appState.closeAllConnections()
                    } label: {
                        Label(L10n.tr("断开全部连接"), systemImage: "trash")
                    }
                    .disabled(appState.activeConnections.isEmpty)
                    .help(L10n.tr("断开当前所有活跃连接"))
                }

                if #available(macOS 26.0, *) {
                    ToolbarSpacer(.fixed)
                }

                ToolbarItemGroup(placement: .automatic) {
                    Button {
                        diagnosisHost = appState.connectionsSearchText
                        showDiagnosis = true
                    } label: {
                        Label(L10n.tr("网络诊断"), systemImage: "stethoscope")
                    }
                    .help(L10n.tr("连通性检测、网站选路诊断与带宽测速"))

                    Menu {
                        Picker(L10n.tr("排序方式"), selection: $appState.connectionsSortRaw) {
                            ForEach(ConnectionSortOrder.allCases) { order in
                                Text(order.title).tag(order.rawValue)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label(L10n.tr("排序方式"), systemImage: "ellipsis")
                    }
                    .menuIndicator(.hidden)
                    .help(L10n.tr("调整连接列表排序"))
                }
            }
        }
        .onDisappear { appState.connectionsPaused = false }
        .onChange(of: appState.connectionStatus.isConnected) { _, connected in
            if !connected { showDiagnosis = false }
        }
        .sheet(isPresented: $showDiagnosis) {
            NetworkDiagnosisView(address: $diagnosisHost)
        }
    }

    // MARK: - Scope Bar

    private func scopeBar(total: Int, proxy: Int, direct: Int) -> some View {
        HStack(spacing: 12) {
            Picker(L10n.tr("连接类型"), selection: Binding(
                get: { filter },
                set: { appState.connectionsFilterRaw = $0.rawValue }
            )) {
                Text("\(ConnectionFilter.all.title) \(total)").tag(ConnectionFilter.all)
                Text("\(ConnectionFilter.proxy.title) \(proxy)").tag(ConnectionFilter.proxy)
                Text("\(ConnectionFilter.direct.title) \(direct)").tag(ConnectionFilter.direct)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()

            ScopeToggleButton(
                title: L10n.tr("按域名分组"),
                icon: "rectangle.3.group",
                selected: appState.connectionsGroupByHost
            ) {
                appState.connectionsGroupByHost.toggle()
            }

            Spacer(minLength: 8)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    liveStatus
                    Divider().frame(height: 12)
                    Label(Formatters.bytes(appState.connectionSummary.totalDown), systemImage: "arrow.down")
                        .foregroundStyle(Color.tiziDownload)
                    Label(Formatters.bytes(appState.connectionSummary.totalUp), systemImage: "arrow.up")
                        .foregroundStyle(Color.tiziUpload)
                }
                liveStatus
            }
            .font(.subheadline.monospacedDigit())
            .numericRoll(reduceMotion: reduceMotion)
        }
        .padding(.horizontal, TiziLayout.pageInset)
        .padding(.vertical, TiziLayout.compactGap)
    }

    private var liveStatus: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(appState.connectionsPaused ? Color.orange : .green)
                .frame(width: 7, height: 7)
            Text(appState.connectionsPaused ? L10n.tr("已暂停") : L10n.tr("实时"))
                .foregroundStyle(appState.connectionsPaused ? Color.orange : .secondary)
        }
    }

    // MARK: - List Content

    @ViewBuilder
    private func connectionsList(_ items: [ActiveConnectionItem]) -> some View {
        if appState.connectionsGroupByHost {
            let groups = Dictionary(grouping: items) { item in
                GroupID(host: item.host.lowercased(), app: item.application, chains: item.chains, rule: item.rule)
            }
            let totals = groups.mapValues { $0.reduce(Int64(0)) { $0 + $1.download + $1.upload } }
            let keys = groups.keys.sorted { a, b in
                if sortOrder == .count, groups[a]!.count != groups[b]!.count {
                    return groups[a]!.count > groups[b]!.count
                }
                if sortOrder != .host, totals[a] != totals[b] { return totals[a]! > totals[b]! }
                return (a.host, a.app) < (b.host, b.app)
            }
            let current = selectedGroup.flatMap { groups[$0] != nil ? $0 : nil } ?? keys.first!
            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(keys, id: \.self) { key in
                            let group = groups[key]!
                            let first = group[0]
                            let appName = appState.applicationTitle(key.app)
                            let summary = L10n.tr(
                                "\(appName) · \(group.count) 条连接",
                                "\(appName) · \(group.count) \(group.count == 1 ? "connection" : "connections")"
                            )
                            Button { selectedGroup = key } label: {
                                HStack(spacing: 8) {
                                    ApplicationIcon(path: first.appBundlePath)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(appState.settings.hideServerAddress ? L10n.tr("已隐藏地址") : key.host)
                                            .font(.body.weight(key == current ? .semibold : .medium)).truncationMode(.middle)
                                        ViewThatFits(in: .horizontal) {
                                            Text(summary)
                                            Text("\(appName) · \(group.count)").truncationMode(.middle)
                                        }
                                        .font(.subheadline)
                                        .foregroundStyle(TiziCardSurface.secondaryLabel)
                                        .accessibilityLabel(summary)
                                        .help(summary)
                                    }
                                    Spacer(minLength: 2)
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text(Formatters.bytes(totals[key]!)).monospacedDigit()
                                        Text(first.outboundLabel).font(.subheadline)
                                            .foregroundStyle(first.isDirect ? Color.tiziConnected : .tiziAccent)
                                    }
                                    .fixedSize()
                                }
                                .lineLimit(1)
                                .padding(TiziLayout.compactGap)
                                .tiziRowSelection(key == current)
                            }
                            .buttonStyle(HoverHighlightButtonStyle())
                            .accessibilityAddTraits(key == current ? .isSelected : [])
                            .contextMenu { groupContextMenu(host: key.host, items: group) }
                        }
                    }
                    .padding(8)
                    .modifier(TiziCardSurface(compact: true))
                }
                .tiziSoftScrollEdge()
                .frame(maxWidth: .infinity)
                ScrollView {
                    inspector(groups[current]!)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .modifier(TiziCardSurface())
                }
                .tiziSoftScrollEdge()
                .frame(minWidth: 215, maxWidth: 314)
            }
            .tiziGlassContainer()
            .padding(.horizontal, TiziLayout.pageInset).padding(.vertical, TiziLayout.pageInset)
            .onAppear { selectedGroup = current }
            .onChange(of: current) { selectedGroup = current }
        } else {
            let peak = items.reduce(Int64(1)) { max($0, $1.download + $1.upload) }
            ScrollView {
                LazyVStack(spacing: 0) { rows(items, peak: peak) }
                    .padding(8)
                    .modifier(TiziCardSurface(compact: true))
                    .padding(.horizontal, TiziLayout.pageInset)
                    .padding(.vertical, TiziLayout.pageInset)
            }
            .tiziSoftScrollEdge()
        }
    }

    private func inspector(_ items: [ActiveConnectionItem]) -> some View {
        let item = items[0]
        let hidden = appState.settings.hideServerAddress
        let rule = L10n.tr(item.rule.components(separatedBy: " => ").first?.nonEmpty ?? "默认规则")
        let exit = appState.exitLabel(for: item) ?? (item.isDirect ? L10n.tr("直连") : "—")
        let protocols = Set(items.map { "\($0.network) \($0.destinationPort)" }).sorted().joined(separator: L10n.isEnglish ? ", " : "、")
        let policy = item.chains.contains("proxy") ? L10n.tr("默认代理") : (appState.exitLabel(for: item) ?? item.outboundLabel)
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                ApplicationIcon(path: item.appBundlePath)
                VStack(alignment: .leading, spacing: 3) {
                    Text(hidden ? L10n.tr("已隐藏地址") : item.host).font(.headline).textSelection(.enabled)
                    Text("\(appState.applicationTitle(item.application)) · \(protocols)").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Menu { groupContextMenu(host: item.host, items: items) } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L10n.tr("连接操作"))
            }
            HStack {
                Label(Formatters.bytes(items.reduce(0) { $0 + $1.download }), systemImage: "arrow.down")
                    .foregroundStyle(Color.tiziDownload)
                Spacer()
                Label(Formatters.bytes(items.reduce(0) { $0 + $1.upload }), systemImage: "arrow.up")
                    .foregroundStyle(Color.tiziUpload)
            }
            .font(.callout.monospacedDigit())
            Divider()
            routeStep(L10n.tr("命中规则"), value: hidden ? L10n.tr("已隐藏") : rule, symbol: "list.bullet")
                .help(hidden ? L10n.tr("已隐藏") : item.rule)
            routeStep(L10n.tr("使用策略"), value: policy, symbol: "square.3.layers.3d")
            routeStep(L10n.tr("实际出口"), value: exit, symbol: "arrow.up.right.circle")
            Divider()
            let domain = item.host.lowercased()
            let affected = item.canRouteDomain ? appState.activeConnections.reduce(0) { acc, conn in
                let host = conn.host.lowercased()
                return acc + ((host == domain || host.hasSuffix("." + domain)) ? 1 : 0)
            } : 0
            ConnectionRoutingSection(
                host: item.host,
                canRouteDomain: item.canRouteDomain,
                affectedCount: affected,
                undo: $undo
            )
            Button(L10n.tr("查看分流规则")) { appState.selectedTabRaw = SidebarTab.rules.rawValue }
                .buttonStyle(.link)
        }
    }

    private func routeStep(_ title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbol).foregroundStyle(Color.tiziAccent).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline).foregroundStyle(TiziCardSurface.secondaryLabel)
                Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func groupContextMenu(host: String, items: [ActiveConnectionItem]) -> some View {
        let hidden = appState.settings.hideServerAddress
        let canDiagnose = appState.canDiagnoseWebsite && items.contains { $0.destinationPort == "443" && $0.network == "TCP" }
        if canDiagnose {
            Button(L10n.tr("诊断此网站…")) {
                diagnosisHost = host
                showDiagnosis = true
            }
            Divider()
        }
        if items[0].canRouteDomain {
            Button {
                appState.addCustomRoutingRule(forHost: host, direct: false)
            } label: {
                Label(
                    hidden ? L10n.tr("加入强制代理") : L10n.tr("将 \(host) 加入强制代理", "Force Proxy for \(host)"),
                    systemImage: "globe"
                )
            }
            Button {
                appState.addCustomRoutingRule(forHost: host, direct: true)
            } label: {
                Label(
                    hidden ? L10n.tr("加入强制直连") : L10n.tr("将 \(host) 加入强制直连", "Force Direct for \(host)"),
                    systemImage: "arrow.right.circle"
                )
            }
            Divider()
        }
        Button(L10n.tr("复制域名")) {
            appState.copyToClipboard(host, toastText: L10n.tr("已复制域名"))
        }
        Button(L10n.tr("断开此组连接（\(items.count)）", "Close Group (\(items.count))"), role: .destructive) {
            for item in items {
                appState.closeConnection(id: item.id)
            }
        }
    }

    private func rows(_ list: [ActiveConnectionItem], peak: Int64) -> some View {
        ForEach(list) { item in
            ConnectionRowCard(
                item: item,
                exitName: appState.exitLabel(for: item),
                hidden: appState.settings.hideServerAddress,
                trafficShare: Double(item.download + item.upload) / Double(peak),
                onForceProxy: { appState.addCustomRoutingRule(forHost: item.host, direct: false) },
                onForceDirect: { appState.addCustomRoutingRule(forHost: item.host, direct: true) },
                onDiagnose: appState.canDiagnoseWebsite && item.destinationPort == "443" && item.network == "TCP" ? {
                    diagnosisHost = item.host
                    showDiagnosis = true
                } : nil,
                onCopyHost: { appState.copyToClipboard(item.host, toastText: L10n.tr("已复制域名")) },
                onClose: { appState.closeConnection(id: item.id) }
            )
        }
    }

    // MARK: - Empty States

    private var disconnectedState: some View {
        TiziEmptyStateView(
            appState.connectionStatus.isConnecting ? appState.connectionStatus.label : L10n.tr("代理尚未连接"),
            systemImage: "arrow.triangle.branch",
            description: L10n.tr("连接后可查看活跃连接的线路、流量和分流规则。")
        ) {
            if appState.connectionStatus.isConnecting {
                ProgressView()
                    .controlSize(.small)
            } else if appState.nodes.isEmpty {
                Button(L10n.tr("添加节点")) {
                    appState.selectedTabRaw = SidebarTab.nodes.rawValue
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button(L10n.tr("连接代理")) {
                    appState.toggleConnection()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var emptyConnectionsState: some View {
        Group {
            if appState.connectionsApp != nil || !appState.connectionsSearchText.isEmpty || filter != .all {
                TiziEmptyStateView(
                    L10n.tr("没有匹配的连接"),
                    systemImage: "magnifyingglass",
                    description: L10n.tr("尝试更改搜索词或切换筛选范围。")
                ) {
                    Button(L10n.tr("显示全部连接")) {
                        appState.connectionsApp = nil
                        appState.connectionsSearchText = ""
                        appState.connectionsFilterRaw = ConnectionFilter.all.rawValue
                    }
                    .buttonStyle(.bordered)
                }
            } else if appState.connectionsPaused {
                TiziEmptyStateView(
                    L10n.tr("已暂停刷新"),
                    systemImage: "pause.circle",
                    description: L10n.tr("连接列表已暂停更新，网络流量不受影响。"),
                    symbolColor: .orange
                ) {
                    Button(L10n.tr("继续刷新")) {
                        appState.connectionsPaused = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                TiziEmptyStateView(
                    L10n.tr("当前暂无活跃连接"),
                    systemImage: "arrow.triangle.branch",
                    description: L10n.tr("访问网页或使用网络应用后，这里会显示实时分流详情。"),
                    symbolColor: .secondary
                )
            }
        }
    }
}

private struct ConnectionRoutingSection: View {
    @Environment(AppState.self) private var appState
    let host: String
    let canRouteDomain: Bool
    let affectedCount: Int
    @Binding var undo: DomainChange?

    var body: some View {
        if appState.activeRoutingMode != .rule {
            Button(L10n.tr("切回智能分流以编辑规则")) { appState.setRoutingMode(.rule) }
        } else if canRouteDomain {
            HStack {
                Text(L10n.tr("更改线路")).font(.headline)
                Spacer()
                if let undo, undo.domain == host.lowercased() {
                    Button(L10n.tr("撤销")) {
                        appState.updateDomain(undo.domain, route: undo.previous)
                        self.undo = nil
                    }.buttonStyle(.link)
                }
            }
            DomainPicker(host: host, undo: $undo)
            Text(
                L10n.tr(
                    "该域名和子域名当前有 \(affectedCount) 条连接。新规则将在重连后生效。",
                    "\(affectedCount) active \(affectedCount == 1 ? "connection" : "connections") for this domain and its subdomains. New rules apply after reconnecting."
                )
            )
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            Text(L10n.tr("仅获取到 IP，无法设置域名规则。")).font(.callout).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Network Diagnosis Sheet

private enum DiagnosisTab: String, CaseIterable, Identifiable {
    case diagnosis = "连通性与诊断"
    case bandwidth = "带宽测速"

    var id: String { rawValue }
    var title: String { L10n.tr(rawValue) }
}

struct NetworkDiagnosisView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var address: String
    var embedded = false
    @State private var tab: DiagnosisTab = .diagnosis
    @State private var checking = false
    @State private var report = ""
    @State private var diagnosisTask: Task<Void, Never>?

    var body: some View {
        Group {
            if embedded {
                if !appState.connectionStatus.isConnected {
                    TiziEmptyStateView(
                        appState.connectionStatus.isConnecting ? appState.connectionStatus.label : L10n.tr("代理尚未连接"),
                        systemImage: "gauge.with.dots.needle.50percent",
                        description: L10n.tr("连接后可检测网络连通性、网站选路与实时带宽。")
                    ) {
                        if appState.connectionStatus.isConnecting {
                            ProgressView()
                                .controlSize(.small)
                        } else if appState.selectedNode == nil {
                            Button(L10n.tr("添加节点")) {
                                appState.selectedTabRaw = SidebarTab.nodes.rawValue
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button(L10n.tr("连接代理")) {
                                appState.toggleConnection()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: TiziLayout.sectionGap) {
                            HStack {
                                Picker(L10n.tr("诊断模式"), selection: $tab) {
                                    ForEach(DiagnosisTab.allCases) { item in
                                        Text(item.title).tag(item)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.segmented)
                                .fixedSize()
                                Spacer()
                            }

                            VStack(alignment: .leading, spacing: 16) {
                                if tab == .diagnosis {
                                    diagnosisContent
                                } else {
                                    BandwidthTestSection()
                                }
                            }
                            .padding(TiziLayout.pageInset)
                            .modifier(TiziCardSurface())
                        }
                        .frame(maxWidth: 780)
                        .padding(.horizontal, TiziLayout.pageInset)
                        .padding(.vertical, TiziLayout.pageInset)
                        .frame(maxWidth: .infinity)
                    }
                    .tiziSoftScrollEdge()
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(L10n.tr("网络诊断"))
                            .font(.title3.weight(.semibold))
                        Spacer()
                        Picker(L10n.tr("诊断模式"), selection: $tab) {
                            ForEach(DiagnosisTab.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }

                    if !appState.connectionStatus.isConnected {
                        TiziEmptyStateView(
                            L10n.tr("代理尚未连接"),
                            systemImage: "gauge.with.dots.needle.50percent",
                            description: L10n.tr("连接后可检测网络连通性和带宽。")
                        ) {
                            if appState.selectedNode == nil {
                                Button(L10n.tr("添加节点")) { appState.selectedTabRaw = SidebarTab.nodes.rawValue }
                                    .buttonStyle(.borderedProminent)
                            } else {
                                Button(L10n.tr("连接代理")) { appState.toggleConnection() }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(appState.connectionStatus.isConnecting)
                            }
                        }
                        .frame(minHeight: 240)
                    } else if tab == .diagnosis {
                        diagnosisContent
                    } else {
                        BandwidthTestSection()
                    }

                    HStack {
                        Spacer()
                        Button(L10n.tr("完成")) { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
                .padding(20)
                .frame(width: 500)
            }
        }
        .onDisappear {
            diagnosisTask?.cancel()
            diagnosisTask = nil
            checking = false
            if appState.isTestingBandwidth { appState.resetBandwidthTest() }
        }
    }

    @ViewBuilder
    private var diagnosisContent: some View {
        HStack {
            Text(L10n.tr("连通性"))
                .font(.headline)
            Spacer()
            if appState.isCheckingConnectivity {
                ProgressView().controlSize(.small)
            }
            Button(L10n.tr("重新检测")) {
                appState.runConnectivityCheck()
                appState.refreshExitIP(reportFailure: true)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(appState.isCheckingConnectivity || appState.isTestingBandwidth)
        }

        HStack(spacing: 8) {
            ForEach(ConnectivityTarget.defaults) { target in
                let result = appState.connectivityResults.first { $0.id == target.id }
                let statusColor = connectivityColor(for: result)
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(target.name)
                            .font(.callout.weight(.medium))
                    }
                    Text(result?.latencyMs.map { "\($0) ms" } ?? (result == nil ? "—" : L10n.tr("不可达")))
                        .font(.subheadline.monospacedDigit())
                        .numericRoll(reduceMotion: reduceMotion)
                        .foregroundStyle(
                            result?.isReachable == false ? Color.orange : TiziCardSurface.secondaryLabel
                        )
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .diagnosisBackground()
            }
        }

        Divider().opacity(0.65)

        if appState.canDiagnoseWebsite {
            Text(L10n.tr("网站诊断"))
                .font(.headline)
            HStack {
                TextField(L10n.tr("输入域名或 HTTPS 网址"), text: $address)
                    .textFieldStyle(.roundedBorder)
                    .disabled(checking)
                    .onChange(of: address) { _, _ in report = "" }
                Button(L10n.tr("诊断并选路")) {
                    diagnosisTask?.cancel()
                    checking = true
                    let target = address
                    diagnosisTask = Task {
                        let result = await appState.diagnoseWebsite(target)
                        guard !Task.isCancelled else { return }
                        report = result
                        checking = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(checking || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text(L10n.tr("仅探测网站根地址，不发送登录信息或文件。直连探测会让网站看到本机出口 IP。"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if checking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.tr("正在对比直连和代理…"))
                        .font(.callout)
                }
            } else if !report.isEmpty {
                Text(report)
                    .font(.callout.monospacedDigit())
                    .lineSpacing(4)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .diagnosisBackground()
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text(L10n.tr("网站诊断需要使用智能分流，并在高级设置中允许直连探测。"))
                .font(.callout)
                .foregroundStyle(TiziCardSurface.secondaryLabel)
        }
    }

    private func connectivityColor(for result: ConnectivityResult?) -> Color {
        guard let result else { return Color.secondary.opacity(0.4) }
        guard let ms = result.latencyMs, ms > 0 else { return .orange }
        if ms < 350 { return .green }
        if ms < 700 { return .orange }
        return .red
    }
}

private struct BandwidthTestSection: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var route: String {
        switch appState.activeRoutingMode {
        case .direct: return L10n.tr("直连")
        case .rule: return L10n.tr("智能分流")
        case .global: return appState.selectedNode.map(appState.nodeTitle) ?? L10n.tr("全局代理")
        }
    }

    var body: some View {
        let running = appState.isTestingBandwidth
        let sample = appState.bandwidth

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.tr("实时吞吐测速"))
                    .font(.headline)
                Spacer()
                Text("\(route) → Cloudflare")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(spacing: 12) {
                speedColumn(upload: false)
                speedColumn(upload: true)
            }

            HStack {
                Group {
                    if let error = appState.bandwidthError {
                        Text(error).foregroundStyle(.red)
                    } else if running {
                        Text(sample.isUploading ? L10n.tr("正在测试上传…") : L10n.tr("正在测试下载…"))
                    } else if !appState.canTestBandwidth {
                        Text(L10n.tr("请等待当前操作完成"))
                    } else {
                        Text(
                            L10n.tr(
                                "单次测试数据最多 \(ConnectivityChecker.bandwidthLimitMB) MB",
                                "Uses up to \(ConnectivityChecker.bandwidthLimitMB) MB per test"
                            )
                        )
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)

                Spacer()

                if running {
                    Button {
                        appState.resetBandwidthTest()
                    } label: {
                        Label(L10n.tr("停止测速"), systemImage: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        appState.startBandwidthTest()
                    } label: {
                        Label(
                            sample.uploadMbps == nil && appState.bandwidthError == nil ? L10n.tr("开始测速") : L10n.tr("重新测速"),
                            systemImage: "speedometer"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!appState.canTestBandwidth)
                }
            }
        }
    }

    private func speedColumn(upload: Bool) -> some View {
        let sample = appState.bandwidth
        let current = sample.isUploading == upload
        let mbps = upload ? sample.uploadMbps : sample.downloadMbps
        let speed = current && appState.bandwidthError != nil ? nil : mbps

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(upload ? Color.tiziUpload : Color.tiziDownload)
                Text(upload ? L10n.tr("上传") : L10n.tr("下载"))
                    .font(.subheadline.weight(.medium))
                if current && appState.isTestingBandwidth {
                    ProgressView().controlSize(.mini)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: speed.map { String(format: $0 < 1 ? "%.2f" : "%.1f", $0) } ?? "—")
                    .font(.system(size: 24, weight: .semibold).monospacedDigit())
                    .numericRoll(reduceMotion: reduceMotion)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("Mbps")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text(verbatim: speed.map { String(format: "%.2f MB/s", $0 / 8) } ?? "— MB/s")
                .font(.subheadline.monospacedDigit())
                .numericRoll(reduceMotion: reduceMotion)
                .foregroundStyle(.secondary)
        }
        .padding(TiziLayout.compactGap)
        .frame(maxWidth: .infinity, alignment: .leading)
        .diagnosisBackground()
    }
}

private extension View {
    func diagnosisBackground() -> some View {
        background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: TiziLayout.insetRadius, style: .continuous))
    }
}

// MARK: - Connection Row

private struct ConnectionRowCard: View {
    let item: ActiveConnectionItem
    let exitName: String?
    let hidden: Bool
    let trafficShare: Double
    let onForceProxy: () -> Void
    let onForceDirect: () -> Void
    let onDiagnose: (() -> Void)?
    let onCopyHost: () -> Void
    let onClose: () -> Void

    @State private var isHovered = false

    private var outboundColor: Color {
        if item.isDirect { return .tiziConnected }
        if item.isBlocked { return .tiziError }
        return .tiziAccent
    }

    var body: some View {
        HStack(spacing: 10) {
            StatusBadgePill(text: item.outboundLabel, tint: outboundColor)
                .frame(minWidth: 54)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(hidden ? L10n.tr("已隐藏地址") : item.endpointDisplay)
                        .font(.body.weight(.medium).monospacedDigit())
                        .lineLimit(1)
                        .truncationMode(.middle)
                    ProtocolBadge(text: item.network)
                }

                let ip = item.destinationIP == item.host ? nil : item.destinationIP
                let details = [hidden ? nil : item.application, exitName, hidden ? nil : ip, hidden ? nil : item.rule.nonEmpty]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                if !details.isEmpty {
                    Text(details)
                        .font(.subheadline)
                        .foregroundStyle(TiziCardSurface.secondaryLabel)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 10) {
                Text("↓ \(Formatters.bytes(item.download))")
                    .foregroundStyle(Color.tiziDownload)
                    .frame(minWidth: 78, alignment: .trailing)
                Text("↑ \(Formatters.bytes(item.upload))")
                    .foregroundStyle(Color.tiziUpload)
                    .frame(minWidth: 78, alignment: .trailing)
            }
            .font(.subheadline.monospacedDigit())
            .fixedSize()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: TiziLayout.controlSize, height: TiziLayout.controlSize)
            }
            .buttonStyle(HoverHighlightButtonStyle())
            .accessibilityLabel(L10n.tr("断开此连接"))
            .help(L10n.tr("断开此连接"))
        }
        .padding(.horizontal, TiziLayout.compactGap)
        .padding(.vertical, 8)
        .background {
            let shape = RoundedRectangle(cornerRadius: TiziLayout.rowRadius, style: .continuous)
            ZStack(alignment: .leading) {
                if isHovered {
                    shape.fill(Color.primary.opacity(0.045))
                }
                GeometryReader { geo in
                    Rectangle()
                        .fill(outboundColor.opacity(isHovered ? 0.10 : 0.055))
                        .frame(width: geo.size.width * trafficShare)
                }
                .clipShape(shape)
            }
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            if let onDiagnose {
                Button(L10n.tr("诊断此网站…"), action: onDiagnose)
                Divider()
            }
            if item.canRouteDomain {
                Button {
                    onForceProxy()
                } label: {
                    Label(
                        hidden ? L10n.tr("加入强制代理") : L10n.tr("将 \(item.host) 加入强制代理", "Force Proxy for \(item.host)"),
                        systemImage: "globe"
                    )
                }

                Button {
                    onForceDirect()
                } label: {
                    Label(
                        hidden ? L10n.tr("加入强制直连") : L10n.tr("将 \(item.host) 加入强制直连", "Force Direct for \(item.host)"),
                        systemImage: "arrow.right.circle"
                    )
                }

                Divider()

            }
            Button(L10n.tr("复制域名"), action: onCopyHost)
            Button(L10n.tr("断开此连接"), role: .destructive, action: onClose)
        }
    }
}
