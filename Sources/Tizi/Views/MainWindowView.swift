import SwiftUI
import TiziCore

enum SidebarTab: String, CaseIterable, Identifiable {
    case overview
    case nodes
    case connections
    case diagnosis
    case rules
    case subscriptions
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return L10n.tr("网络活动")
        case .nodes: return L10n.tr("策略组")
        case .connections: return L10n.tr("连接")
        case .diagnosis: return L10n.tr("网络诊断")
        case .rules: return L10n.tr("分流规则")
        case .subscriptions: return L10n.tr("订阅")
        case .settings: return L10n.tr("设置")
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "waveform.path.ecg"
        case .nodes: return "square.3.layers.3d"
        case .connections: return "arrow.triangle.branch"
        case .diagnosis: return "gauge.with.dots.needle.50percent"
        case .rules: return "list.bullet"
        case .subscriptions: return "antenna.radiowaves.left.and.right"
        case .settings: return "gearshape"
        }
    }
}

struct MainWindowView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.tiziFrostedGlass) private var frostedGlass

    private var selectedTab: SidebarTab {
        SidebarTab(rawValue: appState.selectedTabRaw) ?? .overview
    }

    private var tabSelection: Binding<SidebarTab?> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                if let newValue {
                    appState.selectedTabRaw = newValue.rawValue
                }
            }
        )
    }

    private var useWindowGlass: Bool { frostedGlass && !reduceTransparency }

    private var detailGlassWash: some View {
        TiziAmbientGlassWash(
            status: appState.connectionIndicator,
            isTunActive: appState.isTunActive,
            frostedGlass: frostedGlass
        )
    }

    var body: some View {
        splitShell
            .frame(minWidth: 740, minHeight: 520)
            .overlay(alignment: .bottom) {
                Group {
                    if let toast = appState.toast {
                        ToastBannerView(toast: toast)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                    }
                }
                .animation(reduceMotion ? nil : TiziMotion.smooth, value: appState.toast?.id)
            }
    }

    @ViewBuilder
    private var splitShell: some View {
        let content = NavigationSplitView {
            sidebar
        } detail: {
            detailContent
                .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
                .background { detailGlassWash }
                .navigationTitle(selectedTab.title)
                .toolbar {
                    if selectedTab != .overview {
                        ToolbarItem(placement: .automatic) {
                            toolbarConnectionButton
                        }
                        if #available(macOS 26.0, *) {
                            ToolbarSpacer(.fixed)
                        }
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)

        if #available(macOS 15.0, *) {
            if useWindowGlass {
                content.containerBackground(.ultraThinMaterial, for: .window)
            } else {
                content.containerBackground(Color.tiziCanvas, for: .window)
            }
        } else {
            content
        }
    }

    // MARK: - Sidebar

    @State private var quickPanel = false

    private var sidebar: some View {
        let inactive = controlActiveState == .inactive
        return List(selection: tabSelection) {
            sidebarItem(.overview)
            ConnectionsSidebarRow(inactive: inactive)
                .tag(SidebarTab.connections)
            sidebarItem(.diagnosis)
            Section {
                sidebarItem(.nodes)
                sidebarItem(.rules)
                sidebarItem(.subscriptions)
            } header: {
                Text(L10n.tr("配置"))
                    .padding(.bottom, 4)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(frostedGlass ? .hidden : .automatic)
        .padding(.top, 10)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                Button {
                    appState.selectedTabRaw = SidebarTab.settings.rawValue
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: SidebarTab.settings.symbol)
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(inactive ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.tiziAccent))
                            .frame(width: 18, alignment: .center)
                        Text(L10n.tr("设置"))
                            .font(.system(size: 13, weight: selectedTab == .settings ? .medium : .regular))
                            .foregroundStyle(inactive ? .secondary : .primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background {
                        if selectedTab == .settings {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    inactive
                                        ? Color.primary.opacity(0.08)
                                        : (colorScheme == .dark ? Color.white.opacity(0.13) : Color.tiziAccent.opacity(0.13))
                                )
                        }
                    }
                }
                .buttonStyle(HoverHighlightButtonStyle(radius: 8))

                Divider()
                    .opacity(0.65)
                    .padding(.horizontal, 6)

                Button { quickPanel.toggle() } label: {
                    HStack(spacing: 9) {
                        TiziLogo(size: 26)
                            .opacity(inactive ? 0.65 : 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Tizi")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(inactive ? .secondary : .primary)
                            HStack(spacing: 4) {
                                StatusDot(status: appState.connectionIndicator, isTunActive: appState.isTunActive, size: 6)
                                Text(appState.connectionLabel)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .buttonStyle(HoverHighlightButtonStyle(radius: 10))
                .accessibilityLabel(L10n.tr("Tizi 快捷面板"))
                .help(L10n.tr("打开快捷控制面板"))
                .popover(isPresented: $quickPanel, arrowEdge: .trailing) {
                    MenuBarPopoverView(showsToastOverlay: false)
                        .environment(\.locale, appState.settings.language.locale)
                        .environment(\.tiziFrostedGlass, frostedGlass)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
            .padding(.top, 4)
        }
        .navigationSplitViewColumnWidth(min: 176, ideal: 196, max: 246)
    }

    private func sidebarItem(_ tab: SidebarTab) -> some View {
        let inactive = controlActiveState == .inactive
        return Label {
            Text(tab.title)
        } icon: {
            Image(systemName: tab.symbol)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(inactive ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.tiziAccent))
        }
        .padding(.vertical, 5)
        .tag(tab)
    }

    // MARK: - Detail & Toolbar

    @ViewBuilder
    private var detailContent: some View {
        switch selectedTab {
        case .overview:
            OverviewView()
        case .nodes:
            NodesView()
        case .connections:
            ConnectionsView()
        case .rules:
            RulesView()
        case .diagnosis:
            @Bindable var state = appState
            NetworkDiagnosisView(address: $state.diagnosisHost, embedded: true)
        case .subscriptions:
            SubscriptionsView()
        case .settings:
            SettingsView()
        }
    }

    @ViewBuilder
    private var toolbarConnectionButton: some View {
        let status = appState.connectionStatus
        if appState.hasPendingChanges && status.isConnected {
            Button {
                appState.applyPendingChanges()
            } label: {
                Label(L10n.tr("立即重连"), systemImage: "arrow.triangle.2.circlepath")
                    .labelStyle(.titleAndIcon)
            }
            .tint(.orange)
            .help(L10n.tr("重连并应用更改，当前网络连接会短暂中断"))
        } else {
            let canToggle = !status.isConnecting && (appState.selectedNode != nil || status.isConnected)
            let connectBtn = Button { appState.toggleConnection() } label: {
                HStack(spacing: 5) {
                    if status.isConnecting {
                        ProgressView().controlSize(.mini)
                    } else if status.isConnected {
                        StatusDot(status: appState.connectionIndicator, isTunActive: appState.isTunActive, size: 7.5)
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
            .help(status.isConnected ? L10n.tr("点击断开代理连接  ⇧⌘P") : L10n.tr("连接代理  ⇧⌘P"))
            .accessibilityLabel(status.isConnected ? L10n.tr("断开代理连接") : L10n.tr("连接代理"))
            .accessibilityValue(appState.connectionLabel)

            if !status.isConnected && !status.isConnecting {
                if #available(macOS 26.0, *) {
                    connectBtn
                        .buttonStyle(.glassProminent)
                        .tint(.tiziControl)
                } else {
                    connectBtn
                        .buttonStyle(.borderedProminent)
                        .tint(.tiziControl)
                }
            } else {
                connectBtn
            }
        }
    }
}

private struct ConnectionsSidebarRow: View {
    @Environment(AppState.self) private var appState
    let inactive: Bool

    var body: some View {
        Label {
            Text(SidebarTab.connections.title)
        } icon: {
            Image(systemName: SidebarTab.connections.symbol)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(inactive ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.tiziAccent))
        }
        .badge(appState.connectionStatus.isConnected ? appState.activeConnectionCount : 0)
        .padding(.vertical, 5)
    }
}
