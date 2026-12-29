import AppKit
import SwiftUI
import TiziCore

struct ProxySwitches: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: 7) {
            Text(L10n.tr("系统代理"))
            Toggle("", isOn: Binding(
                get: { appState.isSystemProxyEnabled },
                set: { appState.setSystemProxy(enabled: $0) }
            ))
            .accessibilityLabel(L10n.tr("系统代理"))
            .disabled(!appState.connectionStatus.isConnected || appState.isTunActive)
            .help(L10n.tr("连接后可切换系统代理，TUN 接管时不可用"))
            Text("TUN").padding(.leading, 6)
            Toggle("", isOn: Binding(
                get: { appState.settings.tunEnabled },
                set: { appState.setTunEnabled($0) }
            ))
            .accessibilityLabel(L10n.tr("TUN 虚拟网卡"))
            .tint(.tiziTun)
            .help(L10n.tr("使用虚拟网卡接管流量，下一次连接时生效"))
        }
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.small)
        .disabled(appState.connectionStatus.isConnecting)
    }
}

struct OverviewView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlActiveState) private var controlActiveState
    @State private var showNodePicker = false
    @State private var showNetworkDetails = false

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 704
            let spacing: CGFloat = compact ? 14 : 18
            ScrollView {
                VStack(spacing: spacing) {
                    if let node = appState.selectedNode {
                        networkRow(node, compact: compact)
                    } else {
                        let welcome = HStack(spacing: 12) {
                            TiziLogo(size: 36)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(L10n.tr("欢迎使用 Tizi")).font(.headline)
                                Text(L10n.tr("导入订阅或节点即可开始使用")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        let actions = HStack(spacing: 12) {
                            Button(L10n.tr("从剪贴板导入")) { appState.importFromClipboard() }
                                .buttonStyle(.borderedProminent)
                            Button(L10n.tr("添加订阅")) { appState.selectedTabRaw = SidebarTab.subscriptions.rawValue }
                            Button(L10n.tr("添加节点")) { appState.selectedTabRaw = SidebarTab.nodes.rawValue }
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 16) {
                                welcome
                                Spacer(minLength: 0)
                                actions
                            }
                            VStack(alignment: .leading, spacing: 14) {
                                welcome
                                actions
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(compact ? 14 : 20)
                        .tiziInsetGroup(cornerRadius: 16)
                    }
                    notices
                    ActivityPanel(compact: compact, spacing: spacing)
                }
                .frame(maxWidth: 1100)
                .padding(.horizontal, compact ? 16 : 24)
                .padding(.vertical, spacing)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .top)
            }
            .tiziSoftScrollEdge()
        }
        .toolbar {
            overviewToolbar
        }
    }

    @ToolbarContentBuilder
    private var overviewToolbar: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .automatic) {
                toolbarStatusLabel
            }
            .sharedBackgroundVisibility(.hidden)

            ToolbarSpacer(.fixed)

            ToolbarItemGroup(placement: .automatic) {
                toolbarSystemProxyToggle
                toolbarTunToggle
            }

            ToolbarSpacer(.fixed)

            ToolbarItem(placement: .primaryAction) {
                toolbarPrimaryConnectButton
            }

            ToolbarSpacer(.fixed)

            ToolbarItemGroup(placement: .primaryAction) {
                toolbarAppearanceButton
                toolbarMoreMenu
            }
        } else {
            ToolbarItem(placement: .automatic) {
                toolbarStatusLabel
                    .padding(.trailing, 12)
            }
            ToolbarItemGroup(placement: .automatic) {
                toolbarSystemProxyToggle
                toolbarTunToggle
            }
            ToolbarItemGroup(placement: .primaryAction) {
                toolbarPrimaryConnectButton
                toolbarAppearanceButton
                toolbarMoreMenu
            }
        }
    }

    private var toolbarStatusLabel: some View {
        HStack(spacing: 6) {
            StatusDot(status: appState.connectionIndicator, isTunActive: appState.isTunActive, size: 7.5)
            Text(appState.connectionLabel)
                .fontWeight(.medium)
                .foregroundStyle(appState.connectionStatus.isConnected ? .primary : .secondary)
            if appState.mainWindowVisible, let since = appState.connectedSince {
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    Text(Formatters.duration(time.date.timeIntervalSince(since)))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .fixedSize()
        .padding(.horizontal, 4)
    }

    private var toolbarSystemProxyToggle: some View {
        let on = appState.isSystemProxyEnabled
        let disabled = appState.connectionStatus.isConnecting || !appState.connectionStatus.isConnected || appState.isTunActive
        let active = on && controlActiveState != .inactive
        return Button {
            appState.setSystemProxy(enabled: !on)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "network")
                    .font(.system(size: 12.5, weight: on ? .semibold : .regular))
                    .foregroundStyle(active ? Color.tiziConnected : .secondary)
                Text(L10n.tr("系统代理"))
                    .font(.system(size: 12.5, weight: on ? .medium : .regular))
                    .foregroundStyle(active ? .primary : .secondary)
            }
            .padding(.horizontal, 2)
        }
        .disabled(disabled)
        .accessibilityLabel(L10n.tr("系统代理"))
        .accessibilityValue(on ? L10n.tr("已开启", "On") : L10n.tr("已关闭", "Off"))
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(L10n.tr("连接后可切换系统代理，TUN 接管时不可用"))
    }

    private var toolbarTunToggle: some View {
        let on = appState.settings.tunEnabled
        let active = on && controlActiveState != .inactive
        return Button {
            appState.setTunEnabled(!on)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "shield.lefthalf.filled" : "shield")
                    .font(.system(size: 12.5, weight: on ? .semibold : .regular))
                    .foregroundStyle(active ? Color.tiziTun : .secondary)
                Text("TUN")
                    .font(.system(size: 12.5, weight: on ? .medium : .regular))
                    .foregroundStyle(active ? .primary : .secondary)
            }
            .padding(.horizontal, 2)
        }
        .disabled(appState.connectionStatus.isConnecting)
        .accessibilityLabel(L10n.tr("TUN 虚拟网卡"))
        .accessibilityValue(on ? L10n.tr("已开启", "On") : L10n.tr("已关闭", "Off"))
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(L10n.tr("使用虚拟网卡接管流量，下一次连接时生效"))
    }

    @ViewBuilder
    private var toolbarPrimaryConnectButton: some View {
        let status = appState.connectionStatus
        let canToggle = !status.isConnecting && (appState.selectedNode != nil || status.isConnected)
        let btn = Button { appState.toggleConnection() } label: {
            HStack(spacing: 5) {
                if status.isConnecting {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "power")
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(status.isConnecting ? status.label : (status.isConnected ? L10n.tr("断开连接") : L10n.tr("连接代理")))
                    .font(.system(size: 12.5, weight: .medium))
            }
            .padding(.horizontal, 2)
        }
        .disabled(!canToggle)
        .accessibilityLabel(status.isConnected ? L10n.tr("断开代理连接") : L10n.tr("连接代理"))
        .accessibilityValue(appState.connectionLabel)
        .help(status.isConnected ? L10n.tr("断开代理连接  ⇧⌘P") : L10n.tr("连接代理  ⇧⌘P"))

        if !status.isConnected && !status.isConnecting {
            if #available(macOS 26.0, *) {
                btn
                    .buttonStyle(.glassProminent)
                    .tint(.tiziControl)
            } else {
                btn
                    .buttonStyle(.borderedProminent)
                    .tint(.tiziControl)
            }
        } else {
            btn
        }
    }

    private var toolbarAppearanceButton: some View {
        Button {
            appState.setAppearance(scheme == .dark ? .light : .dark)
        } label: {
            Label(
                L10n.tr("切换外观"),
                systemImage: scheme == .dark ? "sun.max" : "moon"
            )
        }
        .help(L10n.tr("切换浅色与深色外观"))
    }

    private var toolbarMoreMenu: some View {
        Menu {
            Button(L10n.tr("复制终端代理命令")) { appState.copyShellProxyCommand() }
            Button(L10n.tr("复制本地端口 \(String(appState.activeMixedPort))", "Copy Local Port \(String(appState.activeMixedPort))")) {
                appState.copyToClipboard(String(appState.activeMixedPort), toastText: L10n.tr("已复制本地端口"))
            }
            Divider()
            Toggle(L10n.tr("动态毛玻璃"), isOn: Binding(
                get: { appState.settings.frostedGlassEnabled },
                set: {
                    appState.settings.frostedGlassEnabled = $0
                    appState.saveSettings()
                }
            ))
            Toggle(L10n.tr("隐私模式"), isOn: Binding(
                get: { appState.settings.hideServerAddress },
                set: {
                    appState.settings.hideServerAddress = $0
                    appState.saveSettings()
                }
            ))
            Picker(L10n.tr("外观"), selection: Binding(get: { appState.settings.appearance }, set: { appState.setAppearance($0) })) {
                ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
            }
            Picker(L10n.tr("语言"), selection: Binding(get: { appState.settings.language }, set: { appState.setLanguage($0) })) {
                ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            Label(L10n.tr("更多"), systemImage: "ellipsis")
        }
        .menuIndicator(.hidden)
        .help(L10n.tr("复制终端命令、动态毛玻璃、隐私模式与外观"))
    }

    private func networkRow(_ node: ProxyNode, compact: Bool) -> some View {
        let hidden = appState.settings.hideServerAddress
        let label = RegionFormatter.nodeLabel(node, hidden: hidden)
        let isConnected = appState.connectionStatus.isConnected
        return HStack(spacing: compact ? 8 : 12) {
            if !compact {
                let info = appState.networkInfo
                Button {
                    appState.refreshNetworkInfo()
                    showNetworkDetails.toggle()
                } label: {
                    MaxWidthLayout(maxWidth: 196) {
                        HStack(spacing: 5.5) {
                            Image(systemName: info.symbolName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(info.isConnected ? Color.secondary : Color.orange)
                            Text(info.barTitle)
                                .font(.callout)
                                .foregroundStyle(info.isConnected ? Color.secondary : Color.orange)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if let bsd = info.barBSDName {
                                Text(bsd)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary.opacity(0.75))
                                    .fixedSize()
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .buttonStyle(HoverHighlightButtonStyle(radius: 8))
                .accessibilityIdentifier("overview.networkInterfaceButton")
                .accessibilityLabel(L10n.tr("当前网卡"))
                .accessibilityValue(info.accessibilitySummary)
                .help(info.tooltip(hidden: hidden))
                .popover(isPresented: $showNetworkDetails, arrowEdge: .bottom) {
                    NetworkInterfacePopover()
                }

                Divider().frame(height: 15).opacity(0.6)
            }

            Menu {
                Picker(L10n.tr("分流方式"), selection: Binding(
                    get: { appState.activeRoutingMode }, set: { appState.setRoutingMode($0) }
                )) {
                    ForEach(RoutingMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "signpost.right")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.tiziAccent)
                    Text(appState.activeRoutingMode.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Divider().frame(height: 15).opacity(0.6)

            Button { showNodePicker.toggle() } label: {
                HStack(spacing: 6) {
                    if let flag = label.flag {
                        Text(flag).font(.system(size: 16))
                    } else {
                        Image(systemName: "globe")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    if appState.settings.autoSelectEnabled {
                        Text(L10n.tr("自动 ·"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Text(label.title)
                        .font(.callout.weight(.medium))
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
            }
            .buttonStyle(HoverHighlightButtonStyle(radius: 8))
            .help(L10n.tr("选择默认代理"))
            .popover(isPresented: $showNodePicker, arrowEdge: .bottom) {
                QuickNodePicker {
                    showNodePicker = false
                    appState.selectedTabRaw = SidebarTab.nodes.rawValue
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 7) {
                Text(L10n.tr("出口 IP"))
                    .foregroundStyle(.secondary)
                if hidden {
                    Text("•••.•••.•••.•••")
                        .foregroundStyle(.secondary)
                } else if appState.isCheckingExitIP {
                    ProgressView().controlSize(.mini)
                } else if let exit = appState.exitIPInfo {
                    Text(exit.ip)
                        .monospacedDigit()
                        .truncationMode(.middle)
                        .help(exit.locationSummary)
                } else {
                    Text("—")
                        .foregroundStyle(.tertiary)
                }
                Button {
                    appState.settings.hideServerAddress.toggle()
                    appState.saveSettings()
                } label: {
                    Image(systemName: hidden ? "eye.slash" : "eye")
                        .font(.system(size: 12.5))
                        .foregroundStyle(isConnected || hidden ? .secondary : .tertiary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(HoverHighlightButtonStyle(radius: 6))
                .accessibilityLabel(hidden ? L10n.tr("显示网络信息") : L10n.tr("隐藏网络信息"))
                .help(L10n.tr("显示或隐藏 IP、应用名称和连接地址"))
            }
            .font(.callout)
            .contextMenu {
                if let exit = appState.exitIPInfo, !hidden {
                    Button(L10n.tr("复制出口 IP")) { appState.copyToClipboard(exit.ip, toastText: L10n.tr("已复制出口 IP")) }
                }
                Button(L10n.tr("刷新出口 IP")) { appState.refreshExitIP(reportFailure: true) }
                    .disabled(!appState.connectionStatus.isConnected)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, compact ? 10 : 14)
        .frame(height: compact ? 44 : 48)
        .tiziInsetGroup(cornerRadius: 14)
    }

    @ViewBuilder
    private var notices: some View {
        if !appState.connectionStatus.isConnected && !appState.connectionStatus.isConnecting && !appState.isMixedPortAvailable {
            inlineNotice(
                symbol: "exclamationmark.triangle.fill",
                color: .orange,
                text: L10n.tr(
                    "本地端口 \(String(appState.settings.mixedPort)) 已被占用",
                    "Local port \(String(appState.settings.mixedPort)) is already in use"
                )
            ) {
                Button(L10n.tr("自动换端口")) {
                    appState.autoSwitchToAvailableMixedPort()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        } else if let message = appState.connectionStatus.errorMessage {
            inlineNotice(
                symbol: "exclamationmark.triangle.fill",
                color: .red,
                text: message
            ) {
                HStack(spacing: 6) {
                    Button(L10n.tr("日志")) { appState.openLogsInSettings() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button(L10n.tr("重试")) { appState.toggleConnection() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
        }

        if appState.connectionStatus.isConnected {
            if !appState.isTunActive && !appState.isSystemProxyEnabled && (appState.settings.autoSystemProxy || appState.awaitingProxyApproval) {
                inlineNotice(
                    symbol: "exclamationmark.shield.fill",
                    color: .orange,
                    text: appState.awaitingProxyApproval
                        ? L10n.tr("等待 macOS 后台运行权限以自动启用系统代理")
                        : L10n.tr("仅本地端口可用，系统代理未开启")
                ) {
                    Button(appState.awaitingProxyApproval ? L10n.tr("重新检查") : L10n.tr("开启系统代理")) {
                        appState.setSystemProxy(enabled: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if appState.hasPendingChanges {
                let message = appState.pendingNodeName.map {
                    L10n.tr("待切换到 \($0)，重连后生效", "Switching to \($0) — reconnect to apply")
                } ?? L10n.tr("配置已修改，重连后生效")
                inlineNotice(
                    symbol: "clock.badge.exclamationmark",
                    color: .orange,
                    text: message
                ) {
                    Button(L10n.tr("立即重连")) {
                        appState.applyPendingChanges()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help(L10n.tr("重连并应用更改，当前网络连接会短暂中断"))
                }
            }

            if appState.hasProxyConnectivityIssue {
                inlineNotice(
                    symbol: "wifi.exclamationmark",
                    color: .orange,
                    text: L10n.tr("当前节点外网探测不可达，建议切换节点或运行诊断")
                ) {
                    Button(L10n.tr("网络诊断")) {
                        appState.openDiagnosis()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func inlineNotice<Action: View>(
        symbol: String,
        color: Color,
        text: String,
        @ViewBuilder action: () -> Action
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .font(.system(size: 13))
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .tiziInsetGroup(cornerRadius: 12, tint: color)
    }

}

private struct ActivityPanel: View {
    @Environment(AppState.self) private var appState
    let compact: Bool
    let spacing: CGFloat
    @State private var duration = 60
    @State private var frozen: (traffic: [TrafficSample], apps: [ActivitySnapshot])?
    @State private var hover: CGFloat?
    @State private var selected: CGFloat?

    private var samples: [TrafficSample] {
        let history = frozen?.traffic ?? (appState.mainWindowVisible ? appState.trafficHistory : [])
        guard let end = history.last?.timestamp else { return [] }
        let start = end.addingTimeInterval(-Double(duration))
        let first = history.lastIndex(where: { $0.timestamp < start }).map { $0 + 1 } ?? 0
        let slice = Array(history[first...])
        return TrafficSparklineView.downsamplePreservingPeaks(slice, maxPoints: 300)
    }

    private func index(in data: [TrafficSample]) -> Int? {
        guard let fraction = selected ?? hover, let end = data.last?.timestamp else { return nil }
        let target = end.addingTimeInterval((fraction - 1) * Double(duration))
        guard let first = data.first, target >= first.timestamp.addingTimeInterval(-0.5) else { return nil }
        return data.lastIndex { $0.timestamp <= target.addingTimeInterval(0.5) }
    }

    private func inspectedApps(at sample: TrafficSample?) -> [ActivitySnapshot]? {
        guard frozen != nil || sample != nil else { return nil }
        let history = frozen?.apps ?? appState.applicationHistory
        let frame = sample.map { point in
            history.lastIndex { $0.timestamp <= point.timestamp.addingTimeInterval(0.5) }
        } ?? history.indices.last
        return frame.map { Array(history[...$0].suffix(22)) } ?? []
    }

    var body: some View {
        let data = samples
        let cursor = index(in: data)
        let inspected = cursor.map { data[$0] }
        let recent = inspectedApps(at: inspected)
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: compact ? 12 : 32) {
                let reading = inspected ?? data.last
                metric(L10n.tr("下载"), value: Formatters.speed(reading?.downBytesPerSec ?? 0), icon: "arrow.down", color: .tiziDownload)
                metric(L10n.tr("上传"), value: Formatters.speed(reading?.upBytesPerSec ?? 0), icon: "arrow.up", color: .tiziUpload)
                Button { appState.showConnections() } label: {
                    let count = recent.map { $0.last?.apps.values.reduce(0) { $0 + $1.count } ?? 0 }
                        ?? appState.activeConnectionCount
                    metric(L10n.tr("活跃连接"), value: String(count), icon: "chevron.right", color: .secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("查看当前连接"))
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    ChartRangePicker(duration: $duration)
                        .controlSize(compact ? .small : .regular)
                        .onChange(of: duration) { selected = nil }

                    if !data.isEmpty || frozen != nil {
                        Button {
                            frozen = frozen == nil ? (appState.trafficHistory, appState.applicationHistory) : nil
                            selected = nil
                            hover = nil
                        } label: {
                            Image(systemName: frozen == nil ? "pause.circle" : "play.circle.fill")
                                .font(.system(size: 19))
                                .foregroundStyle(frozen == nil ? Color.secondary : .tiziDownload)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(frozen == nil ? L10n.tr("暂停图表") : L10n.tr("恢复实时"))
                        .help(frozen == nil ? L10n.tr("暂停图表与应用速率，继续采样") : L10n.tr("恢复实时"))
                    }
                }
                .padding(.top, 2)
            }
            chart(data, cursor: cursor)
        }
        .padding(.horizontal, compact ? 16 : 22)
        .padding(.top, spacing)
        .padding(.bottom, 16)
        .tiziInsetGroup(cornerRadius: 16)
        .onChange(of: appState.connectedSince) {
            frozen = nil
            selected = nil
            hover = nil
        }

        HStack(alignment: .top, spacing: spacing) {
            ApplicationRates(compact: compact, inspected: recent, time: inspected?.timestamp ?? frozen?.traffic.last?.timestamp)
            VStack(spacing: spacing) {
                ActivityLatencyCard(compact: compact)
                ActivityUsageCard(compact: compact)
            }
            .frame(minWidth: compact ? 220 : 272, maxWidth: compact ? 256 : 340)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func metric(_ title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if icon != "chevron.right" { Image(systemName: icon).foregroundStyle(color).fontWeight(.bold) }
                Text(title)
                if icon == "chevron.right" { Image(systemName: icon).font(.caption2.weight(.medium)) }
            }
            .foregroundStyle(.secondary)
            .font(.callout)
            TrafficValue(formatted: value, size: compact ? 22 : 26)
        }
        .frame(minWidth: compact ? 60 : 94, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func chart(_ data: [TrafficSample], cursor: Int?) -> some View {
        let peak = data.reduce(Int64(16 * 1024)) { max($0, max($1.upBytesPerSec, $1.downBytesPerSec)) }
        let inspectedSample = cursor.map { data[$0] }
        return Grid(horizontalSpacing: 10, verticalSpacing: 6) {
            GridRow {
                TrafficSparklineView(samples: data, duration: Double(duration), showsCursor: false)
                    .equatable()
                    .frame(minHeight: compact ? 96 : 64, maxHeight: 240)
                    .overlay {
                        TrafficCursorOverlay(
                            sample: inspectedSample ?? data.last,
                            endTimestamp: data.last?.timestamp,
                            duration: Double(duration),
                            peak: peak,
                            showLine: inspectedSample != nil
                        )
                        .allowsHitTesting(false)
                    }
                    .overlay {
                        GeometryReader { geo in
                            let width = max(1, geo.size.width - 8)
                            Color.clear.contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let p): hover = min(1, max(0, (p.x - 4) / width))
                                    case .ended: hover = nil
                                    }
                                }
                                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                                    guard let first = data.first, let last = data.last else { return }
                                    if frozen == nil { frozen = (appState.trafficHistory, appState.applicationHistory) }
                                    let left = 1 - last.timestamp.timeIntervalSince(first.timestamp) / Double(duration)
                                    selected = min(1, max(left, (event.location.x - 4) / width))
                                })
                            if let sample = inspectedSample, let last = data.last {
                                let fraction = 1 - last.timestamp.timeIntervalSince(sample.timestamp) / Double(duration)
                                Text(Formatters.standardTime(sample.timestamp))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .tiziFloatingMaterial(in: Capsule())
                                    .position(x: min(width - 38, max(42, width * fraction + 4)), y: 14)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .overlay {
                        if data.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: appState.connectionStatus.isConnected ? "waveform.path.ecg" : "chart.xyaxis.line")
                                    .font(.system(size: 11.5, weight: .medium))
                                Text(appState.connectionStatus.isConnected ? L10n.tr("正在采样实时速率…") : L10n.tr("连接后显示实时速率"))
                            }
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            }
                        }
                    }

                VStack(alignment: .trailing, spacing: 0) {
                    Text(Formatters.speed(peak))
                    Spacer(minLength: 0)
                    Text(Formatters.speed(peak / 2))
                        .opacity(data.isEmpty ? 0.5 : 1)
                    Spacer(minLength: 0)
                    Text("0")
                }
                .frame(width: 62, alignment: .trailing)
                .gridCellUnsizedAxes(.vertical)
            }

            GridRow {
                HStack(spacing: 0) {
                    ForEach(0..<5) { tick in
                        if tick > 0 { Spacer() }
                        if tick == 4 && frozen == nil {
                            Text(L10n.tr("现在"))
                        } else if let end = data.last?.timestamp {
                            let date = end.addingTimeInterval(Double(tick - 4) * Double(duration) / 4)
                            Text(duration == 3600 ? Formatters.shortTime(date) : Formatters.standardTime(date))
                        } else {
                            Text("−\(duration * (4 - tick) / 4) s")
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }

}

private struct ChartRangePicker: View {
    @Binding var duration: Int

    var body: some View {
        Picker(L10n.tr("图表范围"), selection: $duration) {
            Text(L10n.tr("1 分钟")).tag(60)
            Text(L10n.tr("5 分钟")).tag(300)
            Text(L10n.tr("1 小时")).tag(3600)
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
    }
}

private struct ApplicationRates: View {
    @Environment(AppState.self) private var appState
    let compact: Bool
    let inspected: [ActivitySnapshot]?
    let time: Date?
    @State private var proxyOnly = false

    var body: some View {
        // Keep the row closures from retaining the entire hour of history between polls.
        let history = inspected ?? (appState.mainWindowVisible ? Array(appState.applicationHistory.suffix(22)) : [])
        let rate: KeyPath<ApplicationTraffic, Int64> = proxyOnly ? \.proxyRate : \.rate
        let count: KeyPath<ApplicationTraffic, Int> = proxyOnly ? \.proxyCount : \.count
        let apps = (history.last?.apps ?? [:]).values.filter { $0[keyPath: count] > 0 }.sorted { a, b in
            if a[keyPath: rate] != b[keyPath: rate] { return a[keyPath: rate] > b[keyPath: rate] }
            return a.id < b.id
        }
        return VStack(spacing: 0) {
            HStack(alignment: .center) {
                if let time {
                    Text(Formatters.standardTime(time)).font(.headline.monospacedDigit())
                } else {
                    Text(L10n.tr("应用速率")).font(.headline)
                }
                Spacer()
                ApplicationScopePicker(proxyOnly: $proxyOnly)
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 12)

            if apps.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "macwindow.on.rectangle")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.secondary.opacity(0.8))
                    Text(proxyOnly ? L10n.tr("暂无使用代理的应用") : L10n.tr("暂无活跃应用"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(L10n.tr("连接代理并访问网络后显示各应用速率"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(apps.prefix(5)) { app in
                    if app.id != apps.first?.id { Divider().padding(.leading, 46).padding(.trailing, 8) }
                    Button { appState.showConnections(app: app.id, proxyOnly: proxyOnly) } label: {
                        HStack(spacing: 9) {
                            ApplicationIcon(path: app.bundlePath)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(appState.applicationTitle(app.id)).font(.body.weight(.medium)).truncationMode(.middle)
                                let appConnCount = app[keyPath: count]
                                Text(L10n.tr("\(appConnCount) 条连接", "\(appConnCount) \(appConnCount == 1 ? "connection" : "connections")"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if !compact {
                                let series = history.map { frame in
                                    TrafficSample(timestamp: frame.timestamp, upBytesPerSec: 0,
                                                  downBytesPerSec: frame.apps[app.id]?[keyPath: rate] ?? 0)
                                }
                                TrafficSparklineView(samples: series, height: 27, compact: true, downloadOnly: true)
                                    .frame(width: 62)
                            }
                            Text(Formatters.speed(app[keyPath: rate])).font(.callout.monospacedDigit())
                                .frame(width: 78, alignment: .trailing)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 7).frame(height: 49)
                        .contentShape(Rectangle())
                    }
                    .lineLimit(1)
                    .buttonStyle(HoverHighlightButtonStyle(radius: 9))
                    .help(L10n.tr("查看 \(appState.applicationTitle(app.id)) 当前的连接", "View active connections for \(appState.applicationTitle(app.id))"))
                }
                Spacer(minLength: 0)
                if apps.count > 5 {
                    Button(L10n.tr("查看全部连接")) { appState.showConnections(proxyOnly: proxyOnly) }
                        .buttonStyle(.link)
                        .padding(.top, 4)
                }
            }
        }
        .padding(.horizontal, compact ? 10 : 16)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .tiziInsetGroup(cornerRadius: 16)
    }
}

private struct ApplicationScopePicker: View {
    @Binding var proxyOnly: Bool

    var body: some View {
        Picker(L10n.tr("应用范围"), selection: $proxyOnly) {
            Text(L10n.tr("全部")).tag(false)
            Text(L10n.tr("仅代理")).tag(true)
        }
        .labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
    }
}

private struct TrafficCursorOverlay: View {
    let sample: TrafficSample?
    let endTimestamp: Date?
    let duration: TimeInterval
    let peak: Int64
    let showLine: Bool

    var body: some View {
        Canvas { context, size in
            guard let sample, let end = endTimestamp else { return }
            let insetX: CGFloat = 4
            let top: CGFloat = 6
            let bottom = size.height - 6
            let right = size.width - insetX
            let cx = right - (right - insetX) * end.timeIntervalSince(sample.timestamp) / duration
            func y(_ value: Int64) -> CGFloat {
                bottom - CGFloat(value) / CGFloat(max(1, peak)) * (bottom - top)
            }
            if showLine {
                var cursor = Path()
                cursor.move(to: CGPoint(x: cx, y: top))
                cursor.addLine(to: CGPoint(x: cx, y: bottom))
                context.stroke(cursor, with: .color(Color.primary.opacity(0.26)), lineWidth: 1)
            }
            for (value, color) in [(sample.downBytesPerSec, Color.tiziDownload), (sample.upBytesPerSec, Color.tiziUpload)] {
                let pt = CGPoint(x: cx, y: y(value))
                let dot = CGRect(origin: pt, size: .zero)
                context.fill(Path(ellipseIn: dot.insetBy(dx: -5.5, dy: -5.5)), with: .color(color.opacity(0.18)))
                context.fill(Path(ellipseIn: dot.insetBy(dx: -3.8, dy: -3.8)), with: .color(Color.tiziCardBackground))
                context.fill(Path(ellipseIn: dot.insetBy(dx: -2.4, dy: -2.4)), with: .color(color))
            }
        }
    }
}

private struct ActivityLatencyCard: View {
    @Environment(AppState.self) private var appState
    let compact: Bool

    var body: some View {
        let delays = appState.recentDelays
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(appState.activeRoutingMode == .direct ? L10n.tr("直连延迟") : L10n.tr("代理延迟")).font(.headline)
                Spacer()
                Button { appState.openDiagnosis() } label: {
                    HStack(spacing: 3) {
                        Text(L10n.tr("诊断"))
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }
                }
                .buttonStyle(.link)
            }

            Spacer(minLength: 8)

            HStack(alignment: .center, spacing: 12) {
                if appState.hasProxyConnectivityIssue {
                    Text(L10n.tr("不可达")).foregroundStyle(.orange).font(.title3.weight(.semibold))
                } else {
                    TrafficValue(formatted: appState.routeDelay.map { "\($0) ms" } ?? "—", size: 24)
                }
                Spacer(minLength: 0)
                if delays.isEmpty {
                    Text(appState.connectionStatus.isConnected ? L10n.tr("正在探测…") : L10n.tr("连接后探测"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    let peak = Double(max(delays.max() ?? 0, 1))
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(0..<20, id: \.self) { i in
                            let j = delays.count + i - 20
                            Capsule()
                                .fill(j < 0 ? Color.secondary.opacity(0.16) : Color.tiziConnected.opacity(0.84))
                                .frame(width: 4)
                                .frame(height: j < 0 ? 4 : max(5, Double(delays[j]) / peak * 26))
                        }
                    }
                    .frame(height: 26, alignment: .bottom)
                    .help(L10n.tr("最近的连通性检测结果"))
                }
            }

            Spacer(minLength: 8)
            Divider().opacity(0.7)
            Spacer(minLength: 8)

            HStack(spacing: 8) {
                latencyValue(L10n.tr("路由器"), appState.gatewayDelay)
                    .frame(maxWidth: .infinity, alignment: .leading)
                latencyValue("DNS", appState.dnsDelay)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if appState.activeRoutingMode == .direct {
                    latencyValue(L10n.tr("代理"), nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    latencyValue(L10n.tr("国内"), appState.connectivityResults.first(where: \.expectsDirect)?.latencyMs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, compact ? 14 : 20)
        .padding(.vertical, 16)
        .frame(minHeight: 150, maxHeight: .infinity, alignment: .top)
        .tiziInsetGroup(cornerRadius: 16)
    }

    private func latencyValue(_ name: String, _ value: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value.map { "\($0) ms" } ?? "—")
                .font(.callout.monospacedDigit())
                .foregroundStyle(value == nil ? .tertiary : .primary)
        }
    }
}

private struct ActivityUsageCard: View {
    @Environment(AppState.self) private var appState
    let compact: Bool
    @State private var monthly = false

    var body: some View {
        let record = appState.mainWindowVisible ? (monthly ? appState.monthTraffic : appState.todayTraffic) : DailyTrafficRecord()
        let observed = record.observedProxy != nil
        let first = record.observedProxy ?? record.downBytes
        let second = record.observedDirect ?? record.upBytes
        let total = first + second
        let ratio = total > 0 ? Double(first) / Double(total) : 0
        let percent = Int((ratio * 100).rounded())
        let secondColor: Color = observed ? .tiziConnected : .tiziUpload
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(L10n.tr("累计流量")).font(.headline)
                Spacer()
                TrafficPeriodPicker(monthly: $monthly)
            }

            Spacer(minLength: 8)

            HStack(alignment: .firstTextBaseline) {
                TrafficValue(formatted: Formatters.bytes(record.totalBytes), size: 24)
                Spacer()
                if observed { Text(L10n.tr("采样占比")).font(.caption).foregroundStyle(.secondary) }
            }

            Spacer(minLength: 10)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    if total > 0 {
                        HStack(spacing: 1.5) {
                            if first > 0 {
                                Capsule().fill(Color.tiziDownload)
                                    .frame(width: max(4, geo.size.width * ratio))
                            }
                            if second > 0 {
                                Capsule().fill(secondColor)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .clipShape(Capsule())
                    }
                }
            }
            .frame(height: 6)

            Spacer(minLength: 10)

            HStack(spacing: 5) {
                Circle()
                    .fill(total > 0 ? Color.tiziDownload : Color.tiziDownload.opacity(0.45))
                    .frame(width: 7, height: 7)
                Text(observed ? L10n.tr("代理 \(percent)%", "Proxy \(percent)%") : L10n.tr("下载 \(Formatters.bytes(first))", "Down \(Formatters.bytes(first))"))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Circle()
                    .fill(total > 0 ? secondColor : secondColor.opacity(0.45))
                    .frame(width: 7, height: 7)
                Text(observed ? L10n.tr("直连 \(100 - percent)%", "Direct \(100 - percent)%") : L10n.tr("上传 \(Formatters.bytes(second))", "Up \(Formatters.bytes(second))"))
                    .foregroundStyle(.secondary)
            }
            .help(observed ? L10n.tr("分线路统计来自活跃连接采样，可能遗漏短连接和旧版记录。") : L10n.tr("当前没有分线路采样，显示下载和上传。"))
            .font(.caption.monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, compact ? 14 : 20)
        .padding(.vertical, 16)
        .frame(minHeight: 150, maxHeight: .infinity, alignment: .top)
        .tiziInsetGroup(cornerRadius: 16)
    }
}

private struct TrafficPeriodPicker: View {
    @Binding var monthly: Bool

    var body: some View {
        Picker(L10n.tr("统计周期"), selection: $monthly) {
            Text(L10n.tr("今日")).tag(false)
            Text(L10n.tr("本月")).tag(true)
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize().controlSize(.small)
    }
}

struct ApplicationIcon: View {
    @Environment(AppState.self) private var appState
    let path: String?

    @MainActor
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 128
        return c
    }()

    @MainActor
    private static func cachedIcon(for path: String) -> NSImage {
        let key = path as NSString
        if let existing = cache.object(forKey: key) {
            return existing
        }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 60, height: 60)
        cache.setObject(icon, forKey: key)
        return icon
    }

    var body: some View {
        if let path, !appState.settings.hideServerAddress {
            Image(nsImage: Self.cachedIcon(for: path))
                .resizable().frame(width: 30, height: 30)
        } else {
            Image(systemName: appState.settings.hideServerAddress ? "lock.fill" : "terminal")
                .font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 27, height: 27)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                .frame(width: 30, height: 30)
        }
    }
}

struct TrafficValue: View {
    let formatted: String
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let parts = formatted.split(separator: " ", maxSplits: 1)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(parts[0])
                .font(.system(size: size, weight: .semibold).monospacedDigit())
                .numericRoll(reduceMotion: reduceMotion)
            if parts.count > 1 {
                Text(parts[1])
                    .font(.system(size: min(13, max(11, size * 0.60)), weight: .regular))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

struct SpeedSummary: View {
    @Environment(AppState.self) private var appState
    @State private var showTraffic = false
    var inMenu = false
    var isVisible: Bool

    var body: some View {
        let down = Formatters.speed(isVisible ? appState.currentDownSpeed : 0)
        let up = Formatters.speed(isVisible ? appState.currentUpSpeed : 0)
        Button { showTraffic.toggle() } label: {
            HStack(spacing: 8) {
                if appState.connectionStatus.isConnected {
                    rate(down, symbol: "arrow.down", color: .tiziDownload)
                    if isVisible && appState.trafficHistory.count > 1 {
                        TrafficSparklineView(samples: Array(appState.trafficHistory.suffix(60)), height: inMenu ? 24 : 30, compact: true)
                            .frame(width: inMenu ? 64 : 88)
                    }
                    rate(up, symbol: "arrow.up", color: .tiziUpload)
                } else {
                    usage(L10n.tr("今日"), bytes: appState.todayTraffic.totalBytes)
                    Divider().frame(height: 14)
                    usage(L10n.tr("本月"), bytes: appState.monthTraffic.totalBytes)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: inMenu ? 36 : 44)
        }
        .buttonStyle(HoverHighlightButtonStyle(radius: 8))
        .accessibilityLabel(
            appState.connectionStatus.isConnected
                ? L10n.tr("下载 \(down)，上传 \(up)，查看流量统计", "Download \(down), upload \(up), view traffic details")
                : L10n.tr(
                    "查看流量统计，今日 \(Formatters.bytes(appState.todayTraffic.totalBytes))，本月 \(Formatters.bytes(appState.monthTraffic.totalBytes))",
                    "View traffic details, today \(Formatters.bytes(appState.todayTraffic.totalBytes)), this month \(Formatters.bytes(appState.monthTraffic.totalBytes))"
                )
        )
        .help(L10n.tr("查看实时速率和流量统计"))
        .popover(isPresented: $showTraffic, arrowEdge: .trailing) {
            TrafficDetails()
                .frame(width: 396)
        }
    }

    private func usage(_ label: String, bytes: Int64) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            TrafficValue(formatted: Formatters.bytes(bytes), size: inMenu ? 12.5 : 14)
        }
        .frame(maxWidth: .infinity)
    }

    private func rate(_ speed: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
            TrafficValue(formatted: speed, size: inMenu ? 12.5 : 14)
        }
        .frame(maxWidth: .infinity)
    }
}

struct QuickNodePicker: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let onManage: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(L10n.tr("常用节点"))
                    .font(.headline)
                Menu {
                    Picker(L10n.tr("排序"), selection: Binding(
                        get: { appState.settings.quickNodeSortOrder },
                        set: {
                            appState.settings.quickNodeSortOrder = $0
                            appState.saveSettings()
                        }
                    )) {
                        ForEach(NodeSortOrder.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(L10n.tr("常用节点排序"))
                .help(appState.settings.quickNodeSortOrder.title)

                Spacer()

                Button(L10n.tr("全部节点"), action: onManage)
                    .buttonStyle(.link)
                    .font(.callout)
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)

            if appState.nodes.count > 1 {
                AutomaticNodeRow()
                Divider().padding(.horizontal, 6)
            }

            ForEach(appState.quickNodes) { node in
                NodeShortcut(node: node) { dismiss() }
            }

            if let node = appState.selectedNode {
                Divider().padding(.horizontal, 6)
                DisclosureGroup(L10n.tr("当前节点详情")) {
                    NodeDetails(node: node)
                        .padding(10)
                }
                .disclosureGroupStyle(RowDisclosureStyle(height: 30))
            }
        }
        .padding(10)
        .frame(width: 354)
    }
}

struct TrafficDetails: View {
    @Environment(AppState.self) private var appState
    @State private var hoverFraction: CGFloat?

    var body: some View {
        let live = appState.connectionStatus.isConnected
        let usage = appState.todayTraffic
        let samples = live ? Array(appState.trafficHistory.suffix(60)) : []
        let inspectedIndex: Int? = hoverFraction.flatMap { frac in
            samples.isEmpty ? nil : Int((frac * CGFloat(samples.count - 1)).rounded())
        }
        let inspected = inspectedIndex.map { samples[$0] }
        let hasChart = live && !samples.isEmpty
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                metric(
                    live ? L10n.tr("下载速率") : L10n.tr("今日下载"),
                    icon: "arrow.down.circle.fill",
                    color: .tiziDownload,
                    formatted: live ? Formatters.speed(inspected?.downBytesPerSec ?? appState.currentDownSpeed)
                                    : Formatters.bytes(usage.downBytes)
                )
                Divider().frame(height: 30)
                metric(
                    live ? L10n.tr("上传速率") : L10n.tr("今日上传"),
                    icon: "arrow.up.circle.fill",
                    color: .tiziUpload,
                    formatted: live ? Formatters.speed(inspected?.upBytesPerSec ?? appState.currentUpSpeed)
                                    : Formatters.bytes(usage.upBytes)
                )
                Divider().frame(height: 30)
                metric(L10n.tr("今日流量"), icon: "chart.bar.fill", color: .tiziTun, formatted: Formatters.bytes(usage.totalBytes))
                if !live {
                    Divider().frame(height: 30)
                    metric(L10n.tr("本月流量"), icon: "calendar", color: .secondary, formatted: Formatters.bytes(appState.monthTraffic.totalBytes))
                }
            }

            if live {
                if hasChart { trafficChart(samples: samples, inspectedIndex: inspectedIndex) }
                Divider()
                HStack {
                    Text(L10n.tr("今日下载 \(Formatters.bytes(usage.downBytes))", "Today Down \(Formatters.bytes(usage.downBytes))"))
                    Spacer()
                    Text(L10n.tr("今日上传 \(Formatters.bytes(usage.upBytes))", "Today Up \(Formatters.bytes(usage.upBytes))"))
                    Spacer()
                    Text(L10n.tr("本月 \(Formatters.bytes(appState.monthTraffic.totalBytes))", "Month \(Formatters.bytes(appState.monthTraffic.totalBytes))"))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 15)
    }

    private func trafficChart(samples: [TrafficSample], inspectedIndex: Int?) -> some View {
        let peakBytesPerSec: Int64? = samples.isEmpty
            ? nil
            : samples.reduce(Int64(0)) { max($0, max($1.downBytesPerSec, $1.upBytesPerSec)) }
        return VStack(spacing: 1) {
            TrafficSparklineView(samples: samples, height: 86, inspectedIndex: inspectedIndex)
                .overlay {
                    GeometryReader { geometry in
                        Color.clear
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    hoverFraction = min(1, max(0, (location.x - 4) / max(1, geometry.size.width - 8)))
                                case .ended:
                                    hoverFraction = nil
                                }
                            }
                    }
                }
            HStack {
                if let first = samples.first {
                    Text(Formatters.standardTime(first.timestamp))
                    Spacer()
                }
                if let inspectedIndex {
                    Text(Formatters.standardTime(samples[inspectedIndex].timestamp))
                        .foregroundStyle(Color.tiziAccent)
                } else if let peakBytesPerSec {
                    Text(L10n.tr("峰值 \(Formatters.speed(peakBytesPerSec))", "Peak \(Formatters.speed(peakBytesPerSec))"))
                }
                Spacer()
                Text(L10n.tr("现在"))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .onDisappear { hoverFraction = nil }
    }

    private func metric(_ name: String, icon: String, color: Color, formatted: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(color)
                Text(name)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            TrafficValue(formatted: formatted, size: 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(formatted)
    }
}

private struct MaxWidthLayout: Layout {
    var maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let cap = proposal.width.map { min($0, maxWidth) } ?? maxWidth
        let size = subview.sizeThatFits(ProposedViewSize(width: cap, height: proposal.height))
        return CGSize(width: min(size.width, cap), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

struct NetworkInterfacePopover: View {
    @Environment(AppState.self) private var appState

    private var info: NetworkInterfaceSnapshot { appState.networkInfo }
    private var hidden: Bool { appState.settings.hideServerAddress }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header

            if info.isConnected, let primary = info.primary {
                Divider()
                primaryDetails(primary)
            } else {
                Divider()
                Text(info.isConnected ? L10n.tr("已检测到可用网络，但未读取到具体物理网卡配置。") : L10n.tr("当前没有活动的网络连接，请检查 Wi-Fi 或有线网卡。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !info.otherActiveInterfaces.isEmpty {
                Divider()
                otherInterfacesSection(info.otherActiveInterfaces)
            }

            Divider()
            footer
        }
        .padding(14)
        .frame(width: 332)
    }

    private var header: some View {
        HStack(spacing: 10) {
            SettingsIconBadge(
                symbol: info.symbolName,
                color: info.isConnected ? .tiziAccent : .orange,
                size: 28
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(info.isConnected ? (info.primary?.displayName ?? info.fallbackKind.label) : L10n.tr("网络已断开"))
                    .font(.headline)
                    .lineLimit(2)
                if info.isConnected, let primary = info.primary {
                    Text("\(primary.kind.label) · \(primary.bsdName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(info.isConnected ? L10n.tr("已连接") : L10n.tr("无可用网络连接"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            if info.isConnected, info.primary != nil {
                StatusBadgePill(text: L10n.tr("主网卡"), tint: .tiziConnected)
            } else if !info.isConnected {
                StatusBadgePill(text: L10n.tr("离线"), tint: .orange)
            }

            Button {
                appState.refreshNetworkInfo()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(HoverHighlightButtonStyle(radius: 6))
            .accessibilityLabel(L10n.tr("刷新网卡信息"))
            .help(L10n.tr("刷新网卡信息"))
        }
    }

    @ViewBuilder
    private func primaryDetails(_ primary: NetworkInterfaceDetail) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let hardware = primary.distinctHardwareName {
                detailRow(L10n.tr("硬件端口"), value: hardware)
            }
            if !primary.ipv4Addresses.isEmpty || primary.ipv6Addresses.isEmpty {
                detailRow(
                    L10n.tr("IPv4 地址"),
                    value: hidden ? "•••.•••.•••.•••" : (primary.ipv4Addresses.isEmpty ? "—" : primary.ipv4Addresses.joined(separator: ", ")),
                    monospaced: true
                )
            }
            if let mask = primary.subnetMask {
                detailRow(L10n.tr("子网掩码"), value: hidden ? "•••.•••.•••.•••" : mask, monospaced: true)
            }
            if let router = primary.router {
                detailRow(L10n.tr("默认网关"), value: hidden ? "•••.•••.•••.•••" : router, monospaced: true)
            }
            if !primary.ipv6Addresses.isEmpty {
                detailRow(
                    L10n.tr("IPv6 地址"),
                    value: hidden ? "••••:••••:••••" : primary.ipv6Addresses.prefix(2).joined(separator: "\n"),
                    monospaced: true
                )
            }
            if !primary.dnsServers.isEmpty {
                detailRow(
                    "DNS",
                    value: hidden ? "•••.•••.•••.•••" : primary.dnsServers.prefix(3).joined(separator: ", "),
                    monospaced: true
                )
            }
            if let mac = primary.macAddress {
                detailRow(L10n.tr("MAC 地址"), value: hidden ? "••:••:••:••:••:••" : mac, monospaced: true)
            }
            if appState.isTunActive {
                detailRow(L10n.tr("流量接管"), value: L10n.tr("TUN 虚拟网卡"))
            } else if appState.isSystemProxyEnabled && appState.activeProxyServices.contains(primary.displayName) {
                detailRow(L10n.tr("系统代理"), value: L10n.tr("已应用于此网卡"))
            }
        }
        .font(.callout)
        .textSelection(.enabled)
    }

    private func detailRow(_ label: String, value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .fixedSize()
            Spacer(minLength: 8)
            Text(value)
                .font(monospaced ? .callout.monospacedDigit() : .callout)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private func otherInterfacesSection(_ interfaces: [NetworkInterfaceDetail]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("其他活动网卡"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            ForEach(interfaces) { iface in
                HStack(spacing: 6) {
                    Image(systemName: iface.kind.symbolName)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 15)
                    Text(iface.displayName)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if iface.showsSeparateBSDName {
                        Text(iface.bsdName)
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                    }
                    Spacer(minLength: 6)
                    Text(hidden ? "•••.•••.•••.•••" : (iface.primaryIP ?? "—"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if info.isConnected, let primary = info.primary, !hidden {
                if let ip = primary.primaryIP {
                    Button {
                        appState.copyToClipboard(ip, toastText: L10n.tr("已复制本机 IP"))
                    } label: {
                        Label(L10n.tr("复制 IP"), systemImage: "doc.on.doc")
                    }
                }
                if let mac = primary.macAddress {
                    Button(L10n.tr("复制 MAC")) {
                        appState.copyToClipboard(mac, toastText: L10n.tr("已复制 MAC 地址"))
                    }
                }
            }
            Spacer(minLength: 0)
            Button(L10n.tr("网络设置")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
