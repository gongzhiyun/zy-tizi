import AppKit
import SwiftUI
import TiziCore

struct MenuBarPopoverView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var showsToastOverlay = true
    var isVisible = true
    @State private var showNodeDetails = false

    var body: some View {
        VStack(spacing: 12) {
            headerSection
            SpeedSummary(inMenu: true, isVisible: isVisible)
                .tiziInsetGroup(cornerRadius: 12)
            routingSection
            noticesSection
            Divider()
            nodesSection
            footerSection
        }
        .padding(14)
        .frame(width: 342)
        .overlay(alignment: .bottom) {
            if showsToastOverlay {
                Group {
                    if let toast = appState.toast {
                        ToastBannerView(toast: toast)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 44)
                    }
                }
                .animation(reduceMotion ? nil : TiziMotion.smooth, value: appState.toast?.id)
            }
        }
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            TiziLogo(size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    StatusDot(status: appState.connectionIndicator, isTunActive: appState.isTunActive)
                    Text(appState.connectionLabel).font(.headline)
                    if appState.isTunActive && appState.connectionStatus.isConnected { TunBadge() }
                }
                Group {
                    if isVisible, let since = appState.connectedSince {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(Formatters.duration(context.date.timeIntervalSince(since)))
                                .monospacedDigit()
                                .numericRoll(reduceMotion: reduceMotion)
                        }
                    } else {
                        Text("Tizi")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if appState.selectedNode == nil && !appState.connectionStatus.isConnected {
                Button(L10n.tr("添加节点")) { openMain(.nodes) }
                    .buttonStyle(.borderedProminent)
            } else {
                ConnectionButton(compact: true)
            }
        }
        .padding(.horizontal, 3)
        .padding(.top, 3)
    }

    // MARK: - Notices

    @ViewBuilder
    private var noticesSection: some View {
        if appState.connectionStatus.isConnected {
            if !appState.isTunActive && !appState.isSystemProxyEnabled {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text(appState.awaitingProxyApproval ? L10n.tr("系统代理待授权") : L10n.tr("系统代理未开启"))
                        .font(.caption)
                    Spacer(minLength: 4)
                    Button(appState.awaitingProxyApproval ? L10n.tr("重试") : L10n.tr("开启")) {
                        appState.setSystemProxy(enabled: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .tiziInsetGroup(cornerRadius: 8, tint: .orange)
            }

            if appState.hasPendingChanges {
                PendingChangesBanner()
            }
        } else if let message = appState.connectionStatus.errorMessage {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                Text(message)
                    .font(.caption)
                    .lineLimit(2)
                    .help(message)
                Spacer(minLength: 4)
                Button(L10n.tr("日志")) {
                    appState.openLogsInSettings()
                    openMainWindow()
                    dismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .tiziInsetGroup(cornerRadius: 8, tint: .red)
        }
    }

    // MARK: - Routing & TUN

    private var routingSection: some View {
        VStack(spacing: 10) {
            RoutingModePicker()

            ProxySwitches()
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Active & Quick Nodes

    private var nodesSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let node = appState.selectedNode {
                let label = RegionFormatter.nodeLabel(node, hidden: appState.settings.hideServerAddress)
                let isDark = colorScheme == .dark

                HStack {
                    Text(L10n.tr("节点"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if appState.nodes.count > 1 {
                        HStack(spacing: 6) {
                            Text(L10n.tr("自动选择"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Toggle("", isOn: Binding(
                                get: { appState.settings.autoSelectEnabled },
                                set: { appState.setAutoSelectEnabled($0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .disabled(appState.connectionStatus.isConnecting)
                            .accessibilityLabel(L10n.tr("自动选择节点"))
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 3)

                Button { showNodeDetails.toggle() } label: {
                    HStack(spacing: 8) {
                        if let flag = label.flag {
                            Text(flag)
                                .font(.system(size: 15))
                                .frame(width: 22)
                        } else if node.regionFlag == nil {
                            Image(systemName: "globe")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 22)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text(label.title)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text((!appState.settings.hideServerAddress ? appState.exitIPInfo?.locationSummary : nil) ?? node.displayBadge)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        LatencyPill(node: node, isTesting: appState.testingNodeIds.contains(node.id))

                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                            .frame(width: 22)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 48)
                    .contentShape(Rectangle())
                    .background(Color.tiziAccent.opacity(isDark ? 0.16 : 0.10), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(HoverHighlightButtonStyle(radius: 10))
                .accessibilityLabel(L10n.tr("当前节点详情，\(label.title)", "Selected node details, \(label.title)"))
                .help(L10n.tr("当前节点详情"))
                .popover(isPresented: $showNodeDetails, arrowEdge: .trailing) {
                    NodeDetails(node: node)
                        .padding(14)
                        .frame(width: 296)
                }

                if !appState.menuNodes.isEmpty {
                    ForEach(appState.menuNodes) { item in
                        NodeShortcut(node: item)
                    }
                }
            } else {
                Button {
                    openMain(.nodes)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle")
                            .foregroundStyle(Color.tiziAccent)
                        Text(L10n.tr("添加节点或订阅…"))
                            .font(.system(size: 13))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                }
                .buttonStyle(HoverHighlightButtonStyle(radius: 7))
            }
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack(spacing: 6) {
            Button {
                openMain(.overview)
            } label: {
                HStack(spacing: 5.5) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(L10n.tr("打开网络活动"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 9)
                .frame(height: 26)
            }
            .buttonStyle(HoverHighlightButtonStyle(radius: 7))

            Spacer()

            if !appState.nodes.isEmpty {
                Button {
                    openMain(.nodes)
                } label: {
                    Text(L10n.tr("策略组"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.86))
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                }
                .buttonStyle(HoverHighlightButtonStyle(radius: 7))
            }

            ProxyMoreMenu(showQuit: true)
        }
    }

    private func openMain(_ tab: SidebarTab) {
        appState.selectedTabRaw = tab.rawValue
        openMainWindow()
        dismiss()
    }

    private func openMainWindow() {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
