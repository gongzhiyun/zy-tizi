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
    @Environment(\.tiziUsesGlass) private var useWindowGlass
    @Environment(\.controlActiveState) private var controlActiveState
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

    private var detailGlassWash: some View {
        TiziAmbientGlassWash(
            status: appState.connectionIndicator,
            isTunActive: appState.isTunActive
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
            content.containerBackground(
                useWindowGlass ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.tiziCanvas),
                for: .window
            )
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
            ConnectionsSidebarRow()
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
        .scrollContentBackground(useWindowGlass ? .hidden : .automatic)
        .padding(.top, 8)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                Button {
                    appState.selectedTabRaw = SidebarTab.settings.rawValue
                } label: {
                    Label(SidebarTab.settings.title, systemImage: SidebarTab.settings.symbol)
                        .font(.body.weight(selectedTab == .settings ? .semibold : .regular))
                        .foregroundStyle(inactive ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .tiziRowSelection(selectedTab == .settings, tint: inactive ? .secondary : .accentColor)
                }
                .buttonStyle(HoverHighlightButtonStyle())
                .accessibilityAddTraits(selectedTab == .settings ? .isSelected : [])
                .help("\(SidebarTab.settings.title)  ⌘,")

                Divider()
                    .opacity(0.65)
                    .padding(.horizontal, 6)

                Button { quickPanel.toggle() } label: {
                    HStack(spacing: 8) {
                        TiziLogo(size: 26)
                            .opacity(inactive ? 0.65 : 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Tizi")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(inactive ? .secondary : .primary)
                            HStack(spacing: 4) {
                                StatusDot(status: appState.connectionIndicator, isTunActive: appState.isTunActive, size: 6)
                                Text(appState.connectionLabel)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .buttonStyle(HoverHighlightButtonStyle())
                .accessibilityLabel(L10n.tr("Tizi 快捷面板"))
                .accessibilityValue(appState.connectionLabel)
                .help(L10n.tr("打开快捷控制面板"))
                .popover(isPresented: $quickPanel, arrowEdge: .trailing) {
                    MenuBarPopoverView(showsToastOverlay: false)
                        .environment(\.locale, appState.settings.language.locale)
                        .environment(\.tiziFrostedGlass, frostedGlass)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
            .padding(.top, 4)
        }
        .navigationSplitViewColumnWidth(min: 176, ideal: 196, max: 246)
    }

    private func sidebarItem(_ tab: SidebarTab) -> some View {
        Label(tab.title, systemImage: tab.symbol)
            .padding(.vertical, 4)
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
            ConnectionButton(placement: .toolbar)
        }
    }
}

private struct ConnectionsSidebarRow: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Label(SidebarTab.connections.title, systemImage: SidebarTab.connections.symbol)
            .badge(appState.connectionStatus.isConnected ? appState.activeConnectionCount : 0)
            .padding(.vertical, 4)
    }
}
