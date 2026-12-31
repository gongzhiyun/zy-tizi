import AppKit
import ServiceManagement
import SwiftUI
import TiziCore

private struct SettingsGroupStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            configuration.label
            configuration.content
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .modifier(TiziCardSurface())
        }
    }
}

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showWebsiteRules = false
    @State private var showAdvanced = false
    @State private var showLogs = false
    @State private var portInput = ""
    @State private var bypassText = ""
    @State private var testURL = ""

    private var websiteRuleCount: Int {
        appState.settings.domainRoutes.count
            + appState.settings.serviceRoutes.count
    }

    private func preference<Value>(_ key: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { appState.settings[keyPath: key] },
            set: {
                appState.settings[keyPath: key] = $0
                appState.saveSettings()
            }
        )
    }

    var body: some View {
        ScrollViewReader { scroll in
            preferences
                .safeAreaInset(edge: .top, spacing: 0) {
                    if appState.hasPendingChanges && appState.connectionStatus.isConnected {
                        PendingChangesBanner()
                            .padding(.horizontal, TiziLayout.pageInset)
                            .padding(.top, 12)
                            .padding(.bottom, 4)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : TiziMotion.smooth, value: appState.hasPendingChanges)
                .onChange(of: showAdvanced) { _, expanded in
                    if expanded {
                        if reduceMotion {
                            scroll.scrollTo("advanced", anchor: .top)
                        } else {
                            withAnimation(TiziMotion.smooth) {
                                scroll.scrollTo("advanced", anchor: .top)
                            }
                        }
                    }
                }
                .onChange(of: appState.openLogsRequested, initial: true) { _, requested in
                    guard requested else { return }
                    appState.openLogsRequested = false
                    showAdvanced = true
                    showLogs = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 80_000_000)
                        if reduceMotion {
                            scroll.scrollTo("logs", anchor: .bottom)
                        } else {
                            withAnimation(TiziMotion.smooth) {
                                scroll.scrollTo("logs", anchor: .bottom)
                            }
                        }
                    }
                }
        }
        .sheet(isPresented: $showWebsiteRules) {
            WebsiteRulesView()
        }
        .onAppear {
            appState.refreshEnvironment()
        }
    }

    private func settingsLabel(_ title: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 8) {
            SettingsIconBadge(symbol: symbol, color: color, size: 22)
            Text(title)
        }
    }

    private var preferences: some View {
        Form {
            Section(L10n.tr("通用")) {
                LabeledContent {
                    Picker(L10n.tr("外观"), selection: Binding(
                        get: { appState.settings.appearance },
                        set: { appState.setAppearance($0) }
                    )) {
                        ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                } label: {
                    settingsLabel(L10n.tr("外观"), symbol: "circle.lefthalf.filled", color: .indigo)
                }

                LabeledContent {
                    Picker(L10n.tr("语言"), selection: Binding(
                        get: { appState.settings.language },
                        set: { appState.setLanguage($0) }
                    )) {
                        ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                } label: {
                    settingsLabel(L10n.tr("语言"), symbol: "globe", color: .blue)
                }

                Toggle(isOn: preference(\.frostedGlassEnabled)) {
                    HStack(alignment: .center, spacing: 10) {
                        SettingsIconBadge(symbol: "sparkles.rectangle.stack", color: .cyan, size: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L10n.tr("动态毛玻璃"))
                            Text(L10n.tr("窗口与卡片实时呈现桌面磨砂通透质感"))
                                .font(.subheadline)
                                .foregroundStyle(TiziCardSurface.secondaryLabel)
                        }
                    }
                }
                .accessibilityLabel(L10n.tr("动态毛玻璃"))

                Toggle(isOn: Binding(
                    get: { appState.launchAtLoginEnabled },
                    set: { appState.setLaunchAtLogin($0) }
                )) {
                    settingsLabel(L10n.tr("开机自动启动"), symbol: "power.circle.fill", color: .gray)
                }

                Toggle(isOn: preference(\.autoConnectOnLaunch)) {
                    settingsLabel(L10n.tr("启动后自动连接"), symbol: "bolt.fill", color: .green)
                }

                Toggle(isOn: preference(\.showSpeedInMenuBar)) {
                    settingsLabel(L10n.tr("菜单栏显示网速"), symbol: "gauge.with.dots.needle.67percent", color: .blue)
                }
            }

            Section(L10n.tr("网络")) {
                Picker(selection: Binding(
                    get: { appState.activeRoutingMode },
                    set: { appState.setRoutingMode($0) }
                )) {
                    ForEach(RoutingMode.allCases) { Text($0.title).tag($0) }
                } label: {
                    settingsLabel(L10n.tr("分流方式"), symbol: appState.activeRoutingMode.symbolName, color: .blue)
                }
                .disabled(appState.connectionStatus.isConnecting)

                Toggle(isOn: Binding(
                    get: { appState.settings.tunEnabled },
                    set: { appState.setTunEnabled($0) }
                )) {
                    settingsLabel(L10n.tr("TUN 虚拟网卡"), symbol: "shield.lefthalf.filled", color: .indigo)
                }
                .disabled(appState.connectionStatus.isConnecting)
                .help(L10n.tr("内置核心与系统代理共用一次授权，自定义核心每次连接都需要授权"))

                LabeledContent {
                    Toggle("", isOn: preference(\.adBlockEnabled))
                        .labelsHidden()
                        .accessibilityLabel(L10n.tr("广告拦截"))
                } label: {
                    HStack(alignment: .center, spacing: 10) {
                        SettingsIconBadge(symbol: "hand.raised.fill", color: .orange, size: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L10n.tr("广告拦截"))
                            Text(L10n.tr("智能分流时自动过滤常见广告与追踪域名"))
                                .font(.subheadline)
                                .foregroundStyle(TiziCardSurface.secondaryLabel)
                        }
                    }
                }

                Button {
                    showWebsiteRules = true
                } label: {
                    HStack {
                        settingsLabel(L10n.tr("自定义网站规则"), symbol: "list.bullet.rectangle.portrait", color: .teal)
                        Spacer()
                        Text(
                            websiteRuleCount > 0
                                ? L10n.tr("\(websiteRuleCount) 条规则", "\(websiteRuleCount) \(websiteRuleCount == 1 ? "rule" : "rules")")
                                : L10n.tr("未添加")
                        )
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: TiziLayout.controlSize)
                }
                .buttonStyle(HoverHighlightButtonStyle())
            }

            Section(L10n.tr("数据与高级")) {
                Button {
                    appState.selectedTabRaw = SidebarTab.subscriptions.rawValue
                } label: {
                    HStack {
                        settingsLabel(L10n.tr("订阅管理"), symbol: "antenna.radiowaves.left.and.right", color: .orange)
                        Spacer()
                        if !appState.subscriptions.isEmpty {
                            let count = appState.subscriptions.count
                            Text(L10n.tr("\(count) 个订阅", "\(count) \(count == 1 ? "subscription" : "subscriptions")"))
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: TiziLayout.controlSize)
                }
                .buttonStyle(HoverHighlightButtonStyle())

                LabeledContent {
                    HStack(spacing: 8) {
                        Button(L10n.tr("导出备份…")) { appState.exportBackupInteractively() }
                        Button(L10n.tr("恢复备份…")) { appState.restoreBackupInteractively() }
                    }
                } label: {
                    settingsLabel(L10n.tr("备份与恢复"), symbol: "externaldrive.fill", color: .blue)
                }

                Button {
                    if reduceMotion {
                        showAdvanced.toggle()
                    } else {
                        withAnimation(TiziMotion.smooth) {
                            showAdvanced.toggle()
                        }
                    }
                } label: {
                    HStack {
                        settingsLabel(showAdvanced ? L10n.tr("收起高级设置") : L10n.tr("高级设置"), symbol: "slider.horizontal.3", color: .gray)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                    }
                    .frame(minHeight: TiziLayout.controlSize)
                }
                .buttonStyle(HoverHighlightButtonStyle())
                .accessibilityValue(showAdvanced ? L10n.tr("已展开") : L10n.tr("已折叠"))
                .id("advanced")
            }

            if showAdvanced {
                networkSection
                testingSection
                advancedSection
            }
        }
        .formStyle(.grouped)
        .groupBoxStyle(SettingsGroupStyle())
        .scrollContentBackground(.hidden)
        .tiziSoftScrollEdge()
        .toggleStyle(.switch)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var networkSection: some View {
        Section(L10n.tr("代理与端口")) {
            Toggle(L10n.tr("连接时自动设置系统代理"), isOn: Binding(
                get: { appState.settings.autoSystemProxy },
                set: { appState.setAutoSystemProxy($0) }
            ))

            if appState.proxyHelperStatus != .notFound {
                LabeledContent(L10n.tr("系统代理与 TUN 辅助服务")) {
                    if appState.proxyHelperStatus == .enabled {
                        Label(L10n.tr("已启用"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Color.tiziConnected)
                    } else {
                        Button(appState.proxyHelperStatus == .requiresApproval ? L10n.tr("前往授权") : L10n.tr("启用")) {
                            appState.setUpProxyHelper()
                        }
                    }
                }
            }

            LabeledContent(L10n.tr("HTTP / SOCKS5 端口")) {
                HStack(spacing: 6) {
                    TextField(L10n.tr("端口"), text: $portInput)
                        .labelsHidden()
                        .frame(width: 76)
                        .onSubmit { applyPort() }
                    if portInput != String(appState.settings.mixedPort) {
                        Button(L10n.tr("确定")) { applyPort() }
                    } else if !appState.isMixedPortAvailable {
                        Button(L10n.tr("换空闲端口")) { appState.autoSwitchToAvailableMixedPort() }
                    }
                }
            }
            .onChange(of: appState.settings.mixedPort, initial: true) { _, port in
                portInput = String(port)
            }

            Toggle(L10n.tr("允许局域网设备连接"), isOn: preference(\.allowLAN))

            LabeledContent(L10n.tr("系统代理绕过域名")) {
                HStack(spacing: 6) {
                    TextField(L10n.tr("以逗号分隔"), text: $bypassText)
                        .labelsHidden()
                        .onSubmit { applyBypass() }
                    if bypassText != appState.settings.bypassDomains.joined(separator: ", ") {
                        Button(L10n.tr("确定")) { applyBypass() }
                    }
                }
            }
            .onChange(of: appState.settings.bypassDomains, initial: true) { _, domains in
                bypassText = domains.joined(separator: ", ")
            }

            if appState.settings.tunEnabled {
                Picker(L10n.tr("TUN 协议栈"), selection: preference(\.tunStack)) {
                    ForEach(TunStack.allCases) { Text($0.title).tag($0) }
                }
                Toggle(L10n.tr("严格路由"), isOn: preference(\.tunStrictRoute))
            }
        }

        Section(L10n.tr("智能分流与隐私")) {
            Toggle(isOn: preference(\.smartRoutingEnabled)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("使用本地 DNS 识别国内服务"))
                    Text(L10n.tr("未匹配规则的域名会先交给本地 DNS 查询。"))
                        .font(.subheadline)
                        .foregroundStyle(TiziCardSurface.secondaryLabel)
                }
            }

            Toggle(isOn: preference(\.adaptiveRoutingEnabled)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("允许直连探测"))
                    Text(L10n.tr("HTTPS 多次失败时对比直连与代理，结果保留 30 分钟。目标网站可看到本机出口 IP。"))
                        .font(.subheadline)
                        .foregroundStyle(TiziCardSurface.secondaryLabel)
                }
            }

            Toggle(L10n.tr("隐藏节点、应用名称和连接地址"), isOn: preference(\.hideServerAddress))
        }
    }

    private var testingSection: some View {
        Section(L10n.tr("节点测速")) {
            Toggle(L10n.tr("面板可见时刷新延迟"), isOn: preference(\.autoRefreshLatency))

            Picker(L10n.tr("自动选择地区"), selection: Binding(
                get: { appState.settings.autoSelectRegion },
                set: { appState.setAutoRegion($0) }
            )) {
                Text(L10n.tr("所有地区")).tag(String?.none)
                ForEach(appState.availableRegions, id: \.self) { flag in
                    Text(RegionFormatter.label(for: flag)).tag(Optional(flag))
                }
            }
            .disabled(appState.connectionStatus.isConnecting)

            LabeledContent(L10n.tr("HTTPS 测速地址")) {
                HStack(spacing: 6) {
                    TextField(AppSettings.defaultLatencyTestURL, text: $testURL)
                        .labelsHidden()
                        .onSubmit { applyTestURL() }
                    if testURL != appState.settings.latencyTestURL {
                        Button(L10n.tr("确定")) { applyTestURL() }
                    }
                }
            }
            .onChange(of: appState.settings.latencyTestURL, initial: true) { _, value in
                testURL = value
            }
        }
    }

    @ViewBuilder
    private var advancedSection: some View {
        Section(L10n.tr("Dock 与快捷键")) {
            Toggle(L10n.tr("关闭窗口时隐藏 Dock 图标"), isOn: preference(\.hideDockIconWhenClosed))

            Toggle(isOn: Binding(
                get: { appState.settings.globalHotkeysEnabled },
                set: { appState.setGlobalHotkeysEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("全局快捷键"))
                    Text(L10n.tr("⌃⌥T 开关代理    ⌃⌥M 切换分流方式"))
                        .font(.subheadline)
                        .foregroundStyle(TiziCardSurface.secondaryLabel)
                }
            }
        }

        Section(L10n.tr("内核与数据")) {
            if appState.settings.rulesDirectory.isEmpty {
                LabeledContent {
                    Button(appState.isUpdatingRules ? L10n.tr("更新中…") : L10n.tr("检查更新")) {
                        appState.updateRuleSets()
                    }
                    .disabled(appState.isUpdatingRules)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.rulesStatusLabel)
                        if let date = appState.rulesUpdatedAt {
                            let formatted = Formatters.dateTime(date, date: .abbreviated, time: .shortened)
                            Text(L10n.tr("每周自动更新 · \(formatted)", "Auto-updates weekly · \(formatted)"))
                                .font(.subheadline)
                                .foregroundStyle(TiziCardSurface.secondaryLabel)
                        }
                    }
                }
            }

            pathRow("sing-box", key: \.singBoxPath, directoriesOnly: false)
            pathRow(L10n.tr("规则目录"), key: \.rulesDirectory, directoriesOnly: true)

            Button(L10n.tr("打开数据目录")) {
                appState.openDataDirectoryInFinder()
            }

            RuntimeLogsDisclosure(isExpanded: $showLogs)
                .id("logs")
        }
    }

    private func pathRow(_ title: String, key: WritableKeyPath<AppSettings, String>, directoriesOnly: Bool) -> some View {
        let path = preference(key)
        let current = path.wrappedValue
        let version = appState.environmentInfo.singBoxVersion.map { "v\($0)" } ?? L10n.tr("未找到")
        return LabeledContent(title) {
            HStack(spacing: 6) {
                Text(current.isEmpty ? (directoriesOnly ? L10n.tr("自动管理") : L10n.tr("内置 \(version)", "Bundled \(version)")) : current)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                if !current.isEmpty {
                    Button(L10n.tr("恢复默认")) {
                        path.wrappedValue = ""
                        appState.refreshEnvironment()
                    }
                }
                Button(L10n.tr("选择…")) {
                    pickFile(directoriesOnly: directoriesOnly) { value in
                        path.wrappedValue = value
                        appState.refreshEnvironment()
                    }
                }
            }
        }
    }

    private func applyBypass() {
        let domains = parseDomainList(bypassText)
        appState.settings.bypassDomains = domains
        appState.saveSettings()
        bypassText = domains.joined(separator: ", ")
        if appState.isSystemProxyEnabled {
            appState.setSystemProxy(enabled: true, silent: true)
        }
    }

    private func applyTestURL() {
        let value = testURL.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? AppSettings.defaultLatencyTestURL
        guard let url = URL(string: value), url.scheme?.lowercased() == "https", url.host?.nonEmpty != nil else {
            appState.showToast(L10n.tr("请输入有效的 HTTPS 地址"), isError: true)
            return
        }
        appState.settings.latencyTestURL = value
        appState.saveSettings()
        testURL = value
    }

    private func applyPort() {
        guard let port = Int(portInput.trimmingCharacters(in: .whitespaces)), (1024...65535).contains(port) else {
            appState.showToast(L10n.tr("端口范围需在 1024–65535 之间"), symbol: "exclamationmark.triangle.fill", isError: true)
            portInput = String(appState.settings.mixedPort)
            return
        }
        guard port != appState.settings.mixedPort else { return }
        guard port == appState.activeMixedPort || SingBoxProcessManager.isPortAvailable(port) else {
            appState.showToast(L10n.tr("端口 \(port) 已被占用", "Port \(port) is already in use"), symbol: "exclamationmark.triangle.fill", isError: true)
            return
        }
        appState.settings.mixedPort = port
        appState.saveSettings()
    }

    private func pickFile(directoriesOnly: Bool, completion: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !directoriesOnly
        panel.canChooseDirectories = directoriesOnly
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            completion(url.path)
        }
    }
}

// MARK: - Website Rules Sheet

struct RulesView: View {
    @Environment(AppState.self) private var appState
    @State private var editing = false
    @State private var undo: DomainChange?

    private func serviceRouteLabel(_ route: ServiceRoute?) -> String {
        switch route {
        case nil: return L10n.tr("自动分流")
        case .direct: return L10n.tr("直连")
        case .proxy: return L10n.tr("默认代理")
        }
    }

    var body: some View {
        let domains = appState.settings.domainRoutes.keys.sorted()
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if appState.activeRoutingMode != .rule {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Color.tiziAccent)
                        Text(
                            L10n.tr(
                                "当前使用\(appState.activeRoutingMode.title)，自定义规则仅在智能分流下生效",
                                "Currently using \(appState.activeRoutingMode.title). Custom rules apply only in Smart Routing mode."
                            )
                        )
                            .font(.callout)
                        Spacer()
                        Button(L10n.tr("切换到智能分流")) { appState.setRoutingMode(.rule) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .tiziInsetGroup(tint: .tiziAccent)
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center) {
                        Text(L10n.tr("网站规则"))
                            .font(.headline)
                        if !domains.isEmpty {
                            Text(L10n.tr("\(domains.count) 条", "\(domains.count)"))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(TiziCardSurface.secondaryLabel)
                        }
                        Spacer()
                        if let undo {
                            Button(L10n.tr("撤销")) {
                                appState.updateDomain(undo.domain, route: undo.previous)
                                self.undo = nil
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Button(L10n.tr("编辑规则…")) { editing = true }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                    }

                    if domains.isEmpty {
                        HStack(spacing: 12) {
                            SettingsIconBadge(symbol: "globe", color: .tiziAccent, size: 32)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(L10n.tr("暂无自定义域名规则"))
                                    .font(.callout.weight(.medium))
                                Text(L10n.tr("智能分流时生效，域名规则包含子域名并优先于服务规则。可在「连接」中右键添加，或点击「编辑规则…」。"))
                                    .font(.subheadline)
                                    .foregroundStyle(TiziCardSurface.secondaryLabel)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(20)
                        .modifier(TiziCardSurface())
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(domains, id: \.self) { domain in
                                HStack {
                                    Label(appState.settings.hideServerAddress ? L10n.tr("已隐藏地址") : domain, systemImage: "globe")
                                        .lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    DomainPicker(host: domain, undo: $undo)
                                }
                                .padding(.horizontal, TiziLayout.pageInset)
                                .padding(.vertical, TiziLayout.compactGap)
                                if domain != domains.last {
                                    Divider()
                                        .opacity(0.6)
                                        .padding(.horizontal, TiziLayout.pageInset)
                                }
                            }
                        }
                        .modifier(TiziCardSurface())

                        Text(L10n.tr("智能分流时生效。域名规则包含子域名，优先于服务规则。连接期间的修改将在重连后生效。"))
                            .font(.subheadline)
                            .foregroundStyle(TiziCardSurface.secondaryLabel)
                            .padding(.horizontal, 4)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.tr("服务规则"))
                        .font(.headline)

                    VStack(spacing: 0) {
                        ForEach(RoutingService.allCases, id: \.self) { service in
                            let current = appState.settings.serviceRoutes[service]
                            HStack(alignment: .top, spacing: 12) {
                                DisclosureGroup {
                                    Text(service.domainSuffixes.joined(separator: L10n.isEnglish ? ", " : "、"))
                                        .font(.subheadline)
                                        .foregroundStyle(TiziCardSurface.secondaryLabel)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(.top, 6)
                                        .padding(.bottom, 2)
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(service.title)
                                            .font(.body.weight(.medium))
                                        let suffixCount = service.domainSuffixes.count
                                        Text(L10n.tr("\(suffixCount) 个域名", "\(suffixCount) \(suffixCount == 1 ? "domain" : "domains")"))
                                            .font(.subheadline.monospacedDigit())
                                            .foregroundStyle(TiziCardSurface.secondaryLabel)
                                    }
                                }

                                Menu {
                                    Picker(service.title, selection: Binding(
                                        get: { appState.settings.serviceRoutes[service] },
                                        set: { appState.settings.serviceRoutes[service] = $0; appState.saveSettings() }
                                    )) {
                                        Text(L10n.tr("自动分流")).tag(ServiceRoute?.none)
                                        Text(L10n.tr("直连")).tag(Optional(ServiceRoute.direct))
                                        Text(L10n.tr("默认代理")).tag(Optional(ServiceRoute.proxy))
                                    }
                                    .pickerStyle(.inline)
                                } label: {
                                    TiziMenuPillLabel(
                                        title: serviceRouteLabel(current),
                                        active: current != nil
                                    )
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                                .accessibilityLabel(L10n.tr("\(service.title) 分流策略", "\(service.title) routing policy"))
                            }
                            .padding(.horizontal, TiziLayout.pageInset)
                            .padding(.vertical, TiziLayout.compactGap)
                            if service != RoutingService.allCases.last {
                                Divider()
                                    .opacity(0.6)
                                    .padding(.horizontal, TiziLayout.pageInset)
                            }
                        }
                    }
                    .modifier(TiziCardSurface())
                }
            }
            .frame(maxWidth: 780)
            .padding(.horizontal, TiziLayout.pageInset)
            .padding(.vertical, TiziLayout.pageInset)
            .frame(maxWidth: .infinity)
            .tiziGlassContainer()
        }
        .tiziSoftScrollEdge()
        .sheet(isPresented: $editing) { WebsiteRulesView() }
        .onChange(of: editing) { if editing { undo = nil } }
    }
}

struct DomainChange {
    let domain: String
    let previous: DomainRoute?
}

struct DomainPicker: View {
    @Environment(AppState.self) private var appState
    let host: String
    @Binding var undo: DomainChange?

    var body: some View {
        let domain = host.lowercased()
        let current = appState.settings.domainRoutes[domain]
        Menu {
            option(nil, title: appState.routeTitle(nil), current: current)
            option(.direct, title: appState.routeTitle(.direct), current: current)
            option(.proxy, title: appState.routeTitle(.proxy), current: current)
            Divider()
            ForEach(appState.nodes) { node in
                option(.node(node.id), title: appState.nodeTitle(node), current: current, latency: node.latencyMs)
            }
        } label: {
            TiziMenuPillLabel(
                title: appState.routeTitle(current),
                active: current != nil
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.tr("更改线路"))
        .help(L10n.tr("为这个域名和子域名指定线路"))
    }

    private func option(_ route: DomainRoute?, title: String, current: DomainRoute?, latency: Int? = nil) -> some View {
        let delay = latency.map { $0 > 0 ? "  ·  \($0) ms" : L10n.tr("  ·  超时") } ?? ""
        let name = title + delay
        return Button {
            guard route != current else { return }
            undo = DomainChange(domain: host.lowercased(), previous: current)
            appState.updateDomain(host, route: route)
        } label: {
            if current == route { Label(name, systemImage: "checkmark") }
            else { Text(name) }
        }
    }
}

private struct WebsiteRulesView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var direct = ""
    @State private var proxy = ""
    @State private var services: [RoutingService: ServiceRoute] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: TiziLayout.sectionGap) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("自定义网站规则"))
                    .font(.title3.weight(.semibold))
                Text(L10n.tr("仅在智能分流下生效。域名规则优先于服务规则，包含子域名。每行一个域名，或用逗号分隔。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            domainField(title: L10n.tr("强制直连域名"), placeholder: L10n.tr("例如 example.cn"), text: $direct)
            domainField(title: L10n.tr("强制代理域名"), placeholder: L10n.tr("例如 example.org"), text: $proxy)

            Divider()

            if !services.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(RoutingService.allCases.filter { services[$0] != nil }, id: \.self) { service in
                            HStack(alignment: .top) {
                                DisclosureGroup(service.title) {
                                    Text(service.domainSuffixes.joined(separator: L10n.isEnglish ? ", " : "、"))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer()
                                Picker(service.title, selection: $services[service]) {
                                    Text(L10n.tr("自动")).tag(ServiceRoute?.none)
                                    Text(L10n.tr("直连")).tag(Optional(ServiceRoute.direct))
                                    Text(L10n.tr("代理")).tag(Optional(ServiceRoute.proxy))
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                        }
                    }
                }
                .frame(maxHeight: 150)
            }

            HStack {
                if services.count < RoutingService.allCases.count {
                    Menu(L10n.tr("添加服务规则")) {
                        ForEach(RoutingService.allCases.filter { services[$0] == nil }, id: \.self) { service in
                            Menu(service.title) {
                                Button(L10n.tr("直连")) { services[service] = .direct }
                                Button(L10n.tr("代理")) { services[service] = .proxy }
                            }
                        }
                    }
                    .fixedSize()
                }
                Spacer()
                Button(L10n.tr("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("完成")) {
                    let directList = parseDomainList(direct)
                    let directSet = Set(directList)
                    let proxyList = parseDomainList(proxy).filter { !directSet.contains($0) }
                    appState.settings.customDirectDomains = directList
                    appState.settings.customProxyDomains = proxyList
                    for domain in directList + proxyList {
                        appState.settings.domainNodes[domain] = nil
                    }
                    appState.settings.serviceRoutes = services
                    appState.saveSettings()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 516)
        .onAppear {
            direct = appState.settings.customDirectDomains.joined(separator: "\n")
            proxy = appState.settings.customProxyDomains.joined(separator: "\n")
            services = appState.settings.serviceRoutes
        }
    }

    private func domainField(title: String, placeholder: String, text: Binding<String>) -> some View {
        let count = parseDomainList(text.wrappedValue).count
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.callout.weight(.medium))
                Spacer()
                if count > 0 {
                    Text(L10n.tr("\(count) 个域名", "\(count) \(count == 1 ? "domain" : "domains")"))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: text)
                    .accessibilityLabel(title)
                    .font(.callout.monospaced())
                    .scrollContentBackground(.hidden)
                    .padding(6)
                if text.wrappedValue.isEmpty {
                    Text(placeholder)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 68)
            .tiziEditorSurface()
        }
    }
}

private struct RuntimeLogsDisclosure: View {
    @Environment(AppState.self) private var appState
    @Binding var isExpanded: Bool

    var body: some View {
        let entries = appState.logs
        DisclosureGroup(L10n.tr("运行日志（\(entries.count)）", "Runtime Logs (\(entries.count))"), isExpanded: $isExpanded) {
            HStack(spacing: 8) {
                Text(
                    entries.isEmpty
                        ? L10n.tr("暂无输出")
                        : L10n.tr("最近 \(entries.count) 行内核日志", "Last \(entries.count) core log lines")
                )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("复制")) {
                    appState.copyToClipboard(entries.map(\.text).joined(separator: "\n"), toastText: L10n.tr("已复制运行日志"))
                }
                .controlSize(.small)
                .disabled(entries.isEmpty)
                Button(L10n.tr("清空")) {
                    appState.clearLogs()
                }
                .controlSize(.small)
                .disabled(entries.isEmpty)
            }
            .padding(.top, 4)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if entries.isEmpty {
                        Text(L10n.tr("暂无日志"))
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(entries) { entry in
                            Text(entry.text)
                                .font(.subheadline.monospaced())
                                .foregroundStyle(entry.isError ? .red : (entry.isWarning ? .orange : .primary))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: 180)
            .tiziEditorSurface()
        }
    }
}

private func parseDomainList(_ raw: String) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for part in raw.components(separatedBy: CharacterSet(charactersIn: ",\n;，")) {
        let normalized = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalized.isEmpty, seen.insert(normalized).inserted {
            result.append(normalized)
        }
    }
    return result
}
