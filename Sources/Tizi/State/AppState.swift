import AppKit
import Foundation
import Network
import Observation
import ServiceManagement
import SwiftUI
import TiziCore
import UniformTypeIdentifiers

public enum ConnectionStatus: Equatable, Sendable {
    case disconnected
    case connecting
    case disconnecting
    case connected(since: Date)
    case error(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isConnecting: Bool {
        self == .connecting || self == .disconnecting
    }

    public var label: String {
        switch self {
        case .disconnected: return L10n.tr("未连接")
        case .connecting: return L10n.tr("正在连接…")
        case .disconnecting: return L10n.tr("正在断开…")
        case .connected: return L10n.tr("已连接")
        case .error: return L10n.tr("连接异常")
        }
    }

    public var errorMessage: String? {
        if case .error(let msg) = self { return msg }
        return nil
    }
}

public struct LogEntry: Identifiable, Equatable, Sendable {
    public let id: Int
    public let text: String
    public let isError: Bool
    public let isWarning: Bool

    public init(id: Int, text: String) {
        self.id = id
        self.text = text
        let upper = text.uppercased()
        self.isError = upper.contains("FATAL") || upper.contains("ERROR")
        self.isWarning = !self.isError && upper.contains("WARN")
    }
}

public struct ToastMessage: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let text: String
    public let symbol: String
    public let isError: Bool

    public init(_ text: String, symbol: String = "checkmark.circle.fill", isError: Bool = false) {
        self.text = text
        self.symbol = symbol
        self.isError = isError
    }
}

@MainActor
@Observable
public final class AppState {
    public var nodes: [ProxyNode] = []
    public var subscriptions: [SubscriptionItem] = []
    public var settings: AppSettings {
        didSet {
            if oldValue.latencyTestURL != settings.latencyTestURL {
                latencyHistory.removeAll()
                cancelRouteCheck()
                invalidatePanelLatencies()
            } else if oldValue.autoRefreshLatency != settings.autoRefreshLatency
                        || oldValue.quickNodeSortOrder != settings.quickNodeSortOrder {
                schedulePanelRefresh()
            }
            if oldValue.adaptiveRoutingEnabled != settings.adaptiveRoutingEnabled {
                if !settings.adaptiveRoutingEnabled { adaptiveRouting?.reset() }
                restartConnectionPolling()
            }
            if oldValue.mixedPort != settings.mixedPort {
                refreshMixedPortAvailability()
            }
        }
    }

    public var connectionStatus: ConnectionStatus = .disconnected {
        didSet {
            if oldValue != connectionStatus {
                switch connectionStatus {
                case .disconnected, .error:
                    refreshMixedPortAvailability()
                case .connected:
                    if runningSettings?.mixedPort == settings.mixedPort {
                        isMixedPortAvailable = true
                    }
                case .connecting, .disconnecting:
                    break
                }
            }
        }
    }
    public private(set) var isMixedPortAvailable: Bool = true
    public var isSystemProxyEnabled: Bool = false
    private(set) var proxyHelperStatus: SMAppService.Status = .notFound
    private(set) var awaitingProxyApproval = false
    public var isTunActive: Bool = false
    public var activeProxyServices: [String] = []
    public var environmentInfo: LocalEnvironmentInfo

    // Live telemetry
    public var currentUpSpeed: Int64 = 0
    public var currentDownSpeed: Int64 = 0
    public var trafficHistory: [TrafficSample] = []
    public var connectionSummary: ConnectionSummary = ConnectionSummary()
    public private(set) var activeConnectionCount: Int = 0
    public var activeConnections: [ActiveConnectionItem] = []
    private(set) var applicationHistory: [ActivitySnapshot] = []
    @ObservationIgnored private var lastCounters: [String: Int64] = [:]
    @ObservationIgnored private var knownProcessPaths: [String: String] = [:]
    @ObservationIgnored private var lastProcessLookup = Date.distantPast
    private(set) var networkInfo: NetworkInterfaceSnapshot = .initial
    private(set) var gatewayDelay: Int?
    private(set) var dnsDelay: Int?
    private(set) var recentDelays: [Int] = []
    var connectionsApp: String?
    var diagnosisHost = ""

    public var exitIPInfo: ExitIPInfo?
    public var isCheckingExitIP: Bool = false
    public var connectivityResults: [ConnectivityResult] = []
    public var isCheckingConnectivity: Bool = false
    private(set) var bandwidth = BandwidthMeasurement()
    private(set) var bandwidthError: String?
    public var trafficLedger: TrafficLedgerData = TrafficLedgerData()

    // Navigation & focus triggers
    public var selectedTabRaw: String = "overview" {
        didSet {
            if oldValue != selectedTabRaw {
                if oldValue == SidebarTab.connections.rawValue {
                    connectionsPaused = false
                    if !activeConnections.isEmpty { activeConnections = [] }
                }
                restartConnectionPolling()
                schedulePanelRefresh()
            }
        }
    }
    var searchRequested = false
    var openLogsRequested = false

    // Transient UI filter/sort state preserved across tab switches
    var nodesSearchText = ""
    var nodesPinnedOnly = false
    var nodesReachableOnly = false
    var nodesSelectedGroupId: UUID? = nil
    var nodesSelectedRegion: String? = nil
    var nodesSortOrder: NodeSortOrder = .original
    var connectionsSearchText = ""
    var connectionsGroupByHost = true
    var connectionsFilterRaw = "全部"
    var connectionsSortRaw = "traffic"

    public func openLogsInSettings() {
        openLogsRequested = true
        selectedTabRaw = SidebarTab.settings.rawValue
    }

    public func openDiagnosis(_ host: String = "") {
        diagnosisHost = host
        selectedTabRaw = SidebarTab.diagnosis.rawValue
    }

    func showConnections(app: String? = nil, proxyOnly: Bool = false) {
        connectionsApp = app
        connectionsSearchText = ""
        connectionsFilterRaw = (proxyOnly ? ConnectionFilter.proxy : .all).rawValue
        connectionsGroupByHost = true
        selectedTabRaw = SidebarTab.connections.rawValue
    }

    // A running listener can still be disconnected upstream. Keep the power button usable.
    var connectionIndicator: ConnectionStatus {
        guard connectionStatus.isConnected else { return connectionStatus }
        if lastInterfaceSignature == "" { return .error(L10n.tr("网络已断开")) }
        if coreUnresponsive { return .error(L10n.tr("核心无响应")) }
        if hasProxyConnectivityIssue { return .error(L10n.tr("代理不可达")) }
        if isCheckingConnectivity && !connectivityResults.contains(where: {
            $0.isReachable && $0.expectsDirect == (activeRoutingMode == .direct)
        }) { return .connecting }
        return connectionStatus
    }

    var connectionLabel: String {
        guard connectionStatus.isConnected else { return connectionStatus.label }
        let indicator = connectionIndicator
        return indicator.errorMessage ?? (indicator.isConnecting ? L10n.tr("正在验证…") : indicator.label)
    }

    public var hasProxyConnectivityIssue: Bool {
        guard connectionStatus.isConnected, lastInterfaceSignature != "", activeRoutingMode != .direct else { return false }
        if routeUnavailable { return true }
        let proxyResults = connectivityResults.filter { !$0.expectsDirect }
        guard !proxyResults.isEmpty else { return false }
        return proxyResults.allSatisfy { !$0.isReachable }
    }

    // Async UI indicators
    public var testingNodeIds: Set<UUID> = []
    public var isTestingAll = false
    public var testProgress = 0
    public var testTotal = 0
    public var testProgressLabel: String { "\(testProgress)/\(testTotal)" }
    var mainWindowVisible = false {
        didSet {
            if oldValue != mainWindowVisible {
                restartConnectionPolling()
                schedulePanelRefresh()
            }
        }
    }
    public var connectionsPaused = false { didSet { restartConnectionPolling() } }
    public var isUpdatingRules: Bool = false
    public var updatingSubIds: Set<UUID> = []
    public var logs: [LogEntry] = []
    @ObservationIgnored private var nextLogID = 0
    public var toast: ToastMessage?
    public var launchAtLoginEnabled: Bool = false
    public var rulesStatusLabel: String = L10n.tr("应用内置规则")
    public var rulesUpdatedAt: Date?

    private let store: ConfigStore
    private let processManager: SingBoxProcessManager
    private let systemProxy: SystemProxyManager
    private let proxyService = SMAppService.daemon(plistName: ProxyHelper.serviceID + ".plist")
    private let proxyHelperRevision = 3
    private var proxyHelper: ProxyHelperClient?
    private var approvalTask: Task<Void, Never>?
    @ObservationIgnored private var helperRefreshTask: Task<Bool, Never>?
    @ObservationIgnored private var helperRecoveryTask: Task<Void, Never>?
    @ObservationIgnored private var helperRecoveryID: UUID?
    private let hotkeyManager = GlobalHotkeyManager()
    private var pathMonitor: NWPathMonitor?
    private var lastInterfaceSignature: String?
    private var wakeObserver: NSObjectProtocol?
    private var networkRecoveryTask: Task<Void, Never>?
    @ObservationIgnored private var networkRecoveryID: UUID?
    private var coreRecoveryTask: Task<Void, Never>?
    private var healthTask: Task<Void, Never>?
    private var routeCheckTask: Task<Void, Never>?
    private var routeUnavailable = false
    private var coreUnresponsive = false
    private var lastOutboundError = Date.distantPast
    private var lastRouteCheck = Date.distantPast
    private var lastRecoveryAttempt: Date?
    private var clashAPI: ClashAPIClient?
    private var adaptiveRouting: AdaptiveRouting?
    private var runningSettings: AppSettings? {
        didSet {
            if oldValue?.selectedNodeId != runningSettings?.selectedNodeId ||
                oldValue?.routingMode != runningSettings?.routingMode {
                adaptiveRouting?.reset()
                restartConnectionPolling()
            }
        }
    }
    private var runningNodes: [UUID: ProxyNode] = [:] {
        didSet {
            nodeIDsByTag = runningNodes.values.reduce(into: [:]) { $0[$1.singBoxTag] = $1.id }
        }
    }
    private var nodeIDsByTag: [String: UUID] = [:]
    private var nodeChangesPending = false
    private var ruleUpdatePending = false
    private var lastRuleUpdateAttempt: Date?
    private var switchingNode = false
    private var switchingMode = false
    private var exitIPTask: Task<Void, Never>?
    private var connectivityTask: Task<Void, Never>?
    private var bandwidthTask: Task<Void, Never>?
    private var trafficTask: Task<Void, Never>?
    private var connectionsTask: Task<Void, Never>?
    private var autoSelectTask: Task<Void, Never>?
    var menuVisible = false {
        didSet { if oldValue != menuVisible { schedulePanelRefresh() } }
    }
    @ObservationIgnored private var panelRefreshTask: Task<Void, Never>?
    private var latencyInvalidatedAt = Date.distantPast
    private var latencyTask: Task<Void, Never>?
    private var testGeneration = 0
    private var selectingBest = false
    private var backgroundTesting = false
    @ObservationIgnored private var activeProbes: [ObjectIdentifier: SingBoxProcessManager] = [:]
    @ObservationIgnored private var lastBackgroundNodesSave = Date.distantPast
    @ObservationIgnored private var backgroundNodesDirty = false
    @ObservationIgnored private var trafficLedgerDirty = false
    @ObservationIgnored private var runtimeServicesStarted = false
    @ObservationIgnored private var environmentTask: Task<Void, Never>?
    @ObservationIgnored private var portCheckTask: Task<Void, Never>?
    private var latencyHistory: [UUID: LatencyHistory] = [:]
    private var recoveryFailed = false
    private var subAutoUpdateTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var ledgerSampleTicks = 0
    private let maxHistoryPoints = 3600

    public init(store: ConfigStore = ConfigStore()) {
        self.store = store
        self.processManager = SingBoxProcessManager()
        self.systemProxy = SystemProxyManager(directory: store.baseDirectory)

        let loadedSettings = store.loadSettings()
        L10n.setLanguage(loadedSettings.language)
        self.settings = loadedSettings
        self.nodes = store.loadNodes()
        self.subscriptions = store.loadSubscriptions()
        self.trafficLedger = store.loadTrafficLedger()
        let resolvedSB = AppResources.resolveSingBoxPath(customOverride: loadedSettings.singBoxPath)
        let ruleInfo = AppResources.activeRulesSourceDescription(customDirectory: loadedSettings.rulesDirectory)
        self.environmentInfo = LocalEnvironmentInfo(
            singBoxPath: (!resolvedSB.isEmpty && FileManager.default.isExecutableFile(atPath: resolvedSB)) ? resolvedSB : nil,
            singBoxVersion: nil,
            rulesDirectory: ruleInfo.ready ? (loadedSettings.rulesDirectory.nonEmpty ?? AppResources.bundledRulesDirectory ?? AppResources.userRulesDirectory.path) : nil,
            v2rayNDatabasePath: nil,
            v2rayNNodeCount: 0,
            v2rayNSubCount: 0
        )
        self.rulesStatusLabel = ruleInfo.label
        self.rulesUpdatedAt = ruleInfo.updatedAt

        // Ensure a valid selected node if nodes exist
        if self.settings.selectedNodeId == nil, let first = self.nodes.first {
            self.settings.selectedNodeId = first.id
        }
        self.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)

        self.processManager.onLogLines = { [weak self] lines in
            Task { @MainActor [weak self] in
                guard let self, !lines.isEmpty else { return }
                let now = Date()
                let currentTag: String? = self.runningSettings?.selectedNodeId.flatMap { self.runningNodes[$0]?.singBoxTag }
                let adaptive = (self.canDiagnoseWebsite && self.lastInterfaceSignature != "") ? self.adaptiveRouting : nil
                let api = self.clashAPI
                var newEntries: [LogEntry] = []
                newEntries.reserveCapacity(lines.count)
                for line in lines {
                    self.nextLogID &+= 1
                    newEntries.append(LogEntry(id: self.nextLogID, text: line))
                    if let currentTag, line.contains("connection: open connection to "), line.contains("[\(currentTag)]") {
                        if now.timeIntervalSince(self.lastOutboundError) < 5,
                           now.timeIntervalSince(self.lastRouteCheck) > 5 {
                            self.checkRoute(suspectFailure: true)
                        }
                        self.lastOutboundError = now
                    }
                    if let adaptive, let api {
                        adaptive.observeError(line, api: api)
                    }
                }
                self.logs.append(contentsOf: newEntries)
                if self.logs.count > 300 {
                    self.logs.removeFirst(self.logs.count - 300)
                }
            }
        }
        self.processManager.onUnexpectedExit = { [weak self] code in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handleUnexpectedCoreExit(code: code)
            }
        }
    }

    private func startRuntimeServices() {
        guard !runtimeServicesStarted else { return }
        runtimeServicesStarted = true
        setupGlobalHotkeys()
        setupResilienceMonitors()
        startBackgroundUpdates()
        refreshEnvironment()
        refreshMixedPortAvailability()
    }

    public func finishLaunch() async {
        startRuntimeServices()
        refreshProxyHelper()
        // Replacing an app bundle does not replace a helper already running in launchd.
        if needsProxyHelperRefresh {
            _ = await refreshRegisteredProxyHelper()
        }
        recoveryFailed = !systemProxy.recoverIfNeeded()
        if recoveryFailed {
            showToast(L10n.tr("上次系统代理未能还原，请检查网络设置"), symbol: "exclamationmark.triangle", isError: true)
        } else if (settings.autoConnectOnLaunch || CommandLine.arguments.contains("--auto-connect")) && !nodes.isEmpty {
            await connect()
        }
    }

    public var todayTraffic: DailyTrafficRecord {
        trafficLedger.todayRecord()
    }

    public var monthTraffic: DailyTrafficRecord {
        trafficLedger.monthRecord()
    }

    /// Nodes ordered with pinned favorites first while preserving relative order.
    public var pinnedFirstNodes: [ProxyNode] {
        let pinned = nodes.filter(\.isPinned)
        let normal = nodes.filter { !$0.isPinned }
        return pinned + normal
    }

    func applicationTitle(_ name: String) -> String {
        settings.hideServerAddress ? L10n.tr("已隐藏应用") : name
    }

    public func nodeTitle(_ node: ProxyNode) -> String {
        node.title(hidden: settings.hideServerAddress)
    }

    var quickNodes: [ProxyNode] {
        let order = settings.quickNodeSortOrder
        let ordered = order == .original ? pinnedFirstNodes : order.sorted(nodes)
        var list = Array(ordered.prefix(4))
        if let active = selectedNode, !list.contains(where: { $0.id == active.id }) {
            if list.count == 4 { list.removeLast() }
            list.insert(active, at: 0)
        }
        return list
    }

    var menuNodes: [ProxyNode] {
        let recent = settings.recentNodeIDs.compactMap { id in nodes.first { $0.id == id } }
        var seen = Set<UUID>()
        if let id = selectedNode?.id { seen.insert(id) }
        return Array((recent + quickNodes + pinnedFirstNodes).filter { seen.insert($0.id).inserted }.prefix(3))
    }

    private func rememberNode(_ id: UUID) {
        settings.recentNodeIDs = [id] + settings.recentNodeIDs.filter { $0 != id }.prefix(4)
    }

    public func exitLabel(for item: ActiveConnectionItem) -> String? {
        for tag in item.chains {
            if let id = nodeIDsByTag[tag], let node = runningNodes[id] {
                return nodeTitle(node)
            }
        }
        return nil
    }

    public func requestSearchFocus() {
        if selectedTabRaw != SidebarTab.connections.rawValue || !connectionStatus.isConnected {
            selectedTabRaw = SidebarTab.nodes.rawValue
        }
        searchRequested = true
    }

    public func applyAppearance() {
        switch settings.appearance {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    public func setAppearance(_ appearance: AppAppearance) {
        settings.appearance = appearance
        saveSettings()
        applyAppearance()
    }

    public func setLanguage(_ language: AppLanguage) {
        settings.language = language
        saveSettings()
        L10n.setLanguage(language)
        rulesStatusLabel = AppResources.activeRulesSourceDescription(customDirectory: settings.rulesDirectory).label
    }

    private func startBackgroundUpdates() {
        subAutoUpdateTask?.cancel()
        subAutoUpdateTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_800_000_000_000) // check every 30 min
                guard let self, !Task.isCancelled else { break }
                self.updateRulesIfDue()
                let hours = self.settings.subscriptionAutoUpdate.rawValue
                guard hours > 0 else { continue }
                let threshold = TimeInterval(hours * 3600)
                let due = self.subscriptions.filter { sub in
                    guard sub.isEnabled else { return false }
                    guard let last = sub.lastUpdated else { return true }
                    return Date().timeIntervalSince(last) >= threshold
                }
                for sub in due {
                    await self.updateSubscription(sub, silent: true)
                }
            }
        }
    }

    // MARK: - Global Hotkeys & Wake/Network Resilience

    private func setupGlobalHotkeys() {
        hotkeyManager.onToggleProxy = { [weak self] in
            guard let self else { return }
            switch self.connectionStatus {
            case .disconnecting:
                return
            case .connecting where self.coreRecoveryTask == nil:
                return
            case .connected, .connecting:
                let wasTun = self.isTunActive
                let wasProxy = self.isSystemProxyEnabled
                self.disconnect()
                let disconnecting = self.connectionStatus == .disconnecting
                let subtitle: String
                if !disconnecting {
                    subtitle = L10n.tr("系统代理还原失败")
                } else if wasTun {
                    subtitle = L10n.tr("TUN 虚拟网卡已关闭")
                } else if wasProxy {
                    subtitle = L10n.tr("系统代理已还原")
                } else {
                    subtitle = L10n.tr("代理已关闭")
                }
                FloatingHUDController.shared.show(
                    symbol: "power",
                    title: disconnecting ? L10n.tr("Tizi 已断开") : L10n.tr("已保留当前连接"),
                    subtitle: subtitle,
                    tint: .secondary
                )
            case .disconnected, .error:
                guard self.prepareSelection() else { return }
                self.connectionStatus = .connecting
                Task { await self.connectWithSettings(useSystemProxy: self.settings.autoSystemProxy) }
                FloatingHUDController.shared.show(
                    symbol: "network",
                    title: L10n.tr("Tizi 正在连接"),
                    subtitle: self.selectedNode.map(self.nodeTitle),
                    tint: .green
                )
            }
        }

        hotkeyManager.onCycleMode = { [weak self] in
            guard let self else { return }
            let all = RoutingMode.allCases
            let idx = all.firstIndex(of: self.activeRoutingMode) ?? 0
            let next = all[(idx + 1) % all.count]
            self.setRoutingMode(next, showHUD: true)
        }

        hotkeyManager.setEnabled(settings.globalHotkeysEnabled)
    }

    public func setGlobalHotkeysEnabled(_ enabled: Bool) {
        settings.globalHotkeysEnabled = enabled
        saveSettings()
        hotkeyManager.setEnabled(enabled)
    }

    private func setupResilienceMonitors() {
        // 1. macOS Sleep/Wake recovery
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshNetworkInfo()
                self?.scheduleNetworkRecovery(interfaceChanged: false)
            }
        }

        // 2. Active interface switch recovery (e.g. Wi-Fi <-> Ethernet / Hotspot)
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "com.tizi.netmonitor")
        monitor.pathUpdateHandler = { [weak self] path in
            let interfaces = path.availableInterfaces.filter { path.usesInterfaceType($0.type) }.map(\.name)
            let isConnected = path.status == .satisfied
            let fallbackKind: NetworkInterfaceKind = path.usesInterfaceType(.wifi) ? .wifi
                : path.usesInterfaceType(.wiredEthernet) ? .wiredEthernet
                : path.usesInterfaceType(.cellular) ? .cellular : .other
            let snapshot = NetworkInterfaceInspector.currentSnapshot(
                isConnected: isConnected,
                preferredBSDNames: interfaces,
                fallbackKind: fallbackKind
            )
            let gateways = path.gateways.map { String(describing: $0) }
            let sig = path.status == .satisfied ? (interfaces + gateways).sorted().joined(separator: ",") : ""
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.networkInfo != snapshot {
                    self.networkInfo = snapshot
                }
                let previous = self.lastInterfaceSignature
                self.lastInterfaceSignature = sig
                guard sig != previous else { return }
                if previous != nil {
                    self.adaptiveRouting?.reset()
                    self.latencyHistory.removeAll()
                }
                if sig.isEmpty {
                    self.networkRecoveryTask?.cancel()
                    self.resetChecks()
                    self.cancelLatencyTests(silent: true)
                    self.stopPanelRefresh()
                } else if previous != nil {
                    self.scheduleNetworkRecovery(interfaceChanged: true)
                }
            }
        }
        monitor.start(queue: queue)
        self.pathMonitor = monitor
    }

    public func refreshNetworkInfo() {
        let path = pathMonitor?.currentPath
        let isConnected = path.map { $0.status == .satisfied } ?? networkInfo.isConnected
        let interfaces = path.map { current in
            current.availableInterfaces.filter { current.usesInterfaceType($0.type) }.map(\.name)
        } ?? []
        let fallbackKind: NetworkInterfaceKind
        if let path {
            fallbackKind = path.usesInterfaceType(.wifi) ? .wifi
                : path.usesInterfaceType(.wiredEthernet) ? .wiredEthernet
                : path.usesInterfaceType(.cellular) ? .cellular : .other
        } else {
            fallbackKind = networkInfo.fallbackKind
        }
        Task.detached(priority: .userInitiated) {
            let snapshot = NetworkInterfaceInspector.currentSnapshot(
                isConnected: isConnected,
                preferredBSDNames: interfaces,
                fallbackKind: fallbackKind
            )
            await MainActor.run { [weak self] in
                guard let self, self.networkInfo != snapshot else { return }
                self.networkInfo = snapshot
            }
        }
    }

    private func scheduleNetworkRecovery(interfaceChanged: Bool = false) {
        resetChecks()
        cancelLatencyTests(silent: true)
        invalidatePanelLatencies()
        guard connectionStatus.isConnected else { return }
        networkRecoveryTask?.cancel()
        let recoveryID = UUID()
        networkRecoveryID = recoveryID
        networkRecoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled, self.lastInterfaceSignature != "", let api = self.clashAPI,
                  await self.checkCore(api) else { return }
            if !self.isTunActive && interfaceChanged && self.selectedNode?.protocolType == .wireguard {
                await self.reloadCoreAfterNetworkChange(recoveryID: recoveryID)
                return
            } else if !self.isTunActive && self.isSystemProxyEnabled {
                self.setSystemProxy(enabled: true, silent: true)
            }
            self.checkRoute(suspectFailure: true)
            self.runConnectivityCheck()
            self.refreshExitIP(reportFailure: false)
        }
    }

    private func startHealthMonitor(api: ClashAPIClient) {
        healthTask?.cancel()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self, self.clashAPI === api else { return }
                guard self.lastInterfaceSignature != "", await self.checkCore(api) else { continue }
                let interval: TimeInterval = self.hasProxyConnectivityIssue ? 10 : 30
                if Date().timeIntervalSince(self.lastRouteCheck) >= interval {
                    self.checkRoute(suspectFailure: self.hasProxyConnectivityIssue)
                }
            }
        }
    }

    private func checkCore(_ api: ClashAPIClient) async -> Bool {
        var healthy = await api.healthCheck()
        if !healthy && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            healthy = await api.healthCheck()
        }
        guard !Task.isCancelled, clashAPI === api, lastInterfaceSignature != "" else { return false }
        coreUnresponsive = !healthy
        if !healthy && !switchingNode && !switchingMode {
            recoverCore(reason: L10n.tr("代理核心无响应"))
        }
        return healthy
    }

    private func reloadCoreAfterNetworkChange(recoveryID: UUID) async {
        guard let live = runningSettings, !switchingNode, !switchingMode else { return }
        _ = await replaceCore(
            with: live,
            sourceNodes: Array(runningNodes.values),
            toast: L10n.tr("网络已切换，代理核心已自动重连"),
            callerRecoveryID: recoveryID
        )
    }

    /// Keep the old listener, proxy snapshot and learned rules intact until sing-box accepts the new configuration.
    private func replaceCore(
        with next: AppSettings,
        sourceNodes: [ProxyNode],
        toast: String? = nil,
        callerRecoveryID: UUID? = nil
    ) async -> Bool {
        guard let api = clashAPI, let previous = runningSettings, !switchingNode, !switchingMode else { return false }
        switchingNode = true
        defer { switchingNode = false }
        let oldNodes = runningNodes
        let previousRuleUpdate = ruleUpdatePending
        let originalSettings = settings
        do {
            var directory: URL?
            if next.adaptiveRoutingEnabled {
                if let adaptiveRouting {
                    directory = adaptiveRouting.directory
                } else {
                    directory = try AdaptiveRouting(directory: store.baseDirectory.appendingPathComponent("adaptive"),
                                                    settings: next).directory
                }
            }
            try await SingBoxProcessManager.check(.init(
                nodes: sourceNodes, selectedNodeId: next.selectedNodeId, settings: next,
                clashAPIPort: next.clashAPIPort, clashAPISecret: UUID().uuidString,
                cacheFilePath: next.tunEnabled ? store.tunCacheDBURL.path : store.cacheDBURL.path,
                adaptiveRuleDirectory: directory
            ))
        } catch {
            if clashAPI === api {
                showToast(
                    L10n.tr(
                        "新配置校验失败，已保留原连接。\(error.localizedDescription)",
                        "New configuration failed validation; kept current connection. \(error.localizedDescription)"
                    ),
                    isError: true
                )
            }
            return false
        }
        guard !Task.isCancelled, clashAPI === api, settings == originalSettings else { return false }
        let wasSystemProxy = isSystemProxyEnabled
        let useProxy = previous.tunEnabled ? next.autoSystemProxy : wasSystemProxy
        if !clearSystemProxyBeforeStopping() { return false }

        if let callerRecoveryID, callerRecoveryID == networkRecoveryID {
            networkRecoveryTask = nil
            networkRecoveryID = nil
        }
        connectionStatus = .connecting
        endSession()
        await processManager.stopAsync()
        runningSettings = next
        let usable = sourceNodes.filter { WireGuardHelper.validationError(for: $0) == nil }
        runningNodes = Dictionary(usable.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        nodeChangesPending = nodes.count != runningNodes.count || nodes.contains { !isLoaded($0) }
        ruleUpdatePending = false
        await startCore(settings: next, nodes: sourceNodes, useSystemProxy: useProxy, connectedToastOverride: toast)
        if connectionStatus.isConnected { return true }

        // Do not repeat an administrator prompt that the user just cancelled.
        if previous.tunEnabled && connectionStatus == .disconnected { return false }
        let reason = connectionStatus.errorMessage ?? L10n.tr("已取消授权")
        runningSettings = previous
        runningNodes = oldNodes
        nodeChangesPending = nodes.count != oldNodes.count || nodes.contains { !isLoaded($0) }
        ruleUpdatePending = previousRuleUpdate
        await startCore(
            settings: previous,
            nodes: Array(oldNodes.values),
            useSystemProxy: wasSystemProxy,
            connectedToastOverride: L10n.tr("已恢复原连接。\(reason)", "Restored previous connection. \(reason)")
        )
        return false
    }

    // MARK: - Computed Properties

    public var isAutoSelectRunning: Bool {
        connectionStatus.isConnected
            && runningSettings?.autoSelectEnabled == true
            && !runningNodes.isEmpty
    }

    public var selectedNode: ProxyNode? {
        let id = runningSettings?.selectedNodeId ?? settings.selectedNodeId
        let saved = nodes.first { $0.id == id }
        if let id, let loaded = runningNodes[id], nodeChangesPending {
            if let saved, isLoaded(saved) { return saved }
            return loaded
        }
        return saved ?? nodes.first
    }

    public var activeMixedPort: Int {
        runningSettings?.mixedPort ?? settings.mixedPort
    }

    public var activeRoutingMode: RoutingMode {
        runningSettings?.routingMode ?? settings.routingMode
    }

    public func isUsing(_ node: ProxyNode) -> Bool {
        guard connectionStatus.isConnected else { return false }
        return runningSettings?.selectedNodeId == node.id
            && (!nodeChangesPending || isLoaded(node))
    }

    public var pendingNodeName: String? {
        guard connectionStatus.isConnected, nodeChangesPending,
              let next = nodes.first(where: { $0.id == settings.selectedNodeId }),
              !isUsing(next) else { return nil }
        return nodeTitle(next)
    }

    public var hasPendingChanges: Bool {
        guard let live = runningSettings else { return false }
        return nodeChangesPending || ruleUpdatePending || live.adBlockEnabled != settings.adBlockEnabled
            || live.selectedNodeId != settings.selectedNodeId || live.mixedPort != settings.mixedPort
            || live.allowLAN != settings.allowLAN || live.tunEnabled != settings.tunEnabled
            || live.routingMode != settings.routingMode
            || live.serviceRoutes != settings.serviceRoutes || live.domainRoutes != settings.domainRoutes
            || live.smartRoutingEnabled != settings.smartRoutingEnabled
            || (settings.adaptiveRoutingEnabled && !live.adaptiveRoutingEnabled)
            || live.autoSelectEnabled != settings.autoSelectEnabled || live.autoSelectRegion != settings.autoSelectRegion
            || live.latencyTestURL != settings.latencyTestURL
            || (live.tunEnabled && (live.tunStack != settings.tunStack || live.tunStrictRoute != settings.tunStrictRoute))
            || live.rulesDirectory != settings.rulesDirectory || live.singBoxPath != settings.singBoxPath
    }

    private func sameOutbound(_ other: ProxyNode, _ node: ProxyNode) -> Bool {
        other.hasSameOutboundConfig(as: node)
    }

    private func isLoaded(_ node: ProxyNode) -> Bool {
        guard let loaded = runningNodes[node.id] else { return false }
        return sameOutbound(loaded, node)
    }

    public var connectedSince: Date? {
        if case .connected(let since) = connectionStatus { return since }
        return nil
    }

    public var shellExportCommand: String {
        let p = activeMixedPort
        return "export https_proxy=http://127.0.0.1:\(p) http_proxy=http://127.0.0.1:\(p) all_proxy=socks5://127.0.0.1:\(p)"
    }

    public func refreshMixedPortAvailability() {
        let port = settings.mixedPort
        if runningSettings?.mixedPort == port {
            if !isMixedPortAvailable { isMixedPortAvailable = true }
            return
        }
        portCheckTask?.cancel()
        portCheckTask = Task { [weak self] in
            let available = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: SingBoxProcessManager.isPortAvailable(port))
                }
            }
            guard !Task.isCancelled, let self, self.settings.mixedPort == port else { return }
            let resolved = (self.runningSettings?.mixedPort == port) || available
            if self.isMixedPortAvailable != resolved {
                self.isMixedPortAvailable = resolved
            }
        }
    }

    // MARK: - Connection Lifecycle

    public func toggleConnection() {
        switch connectionStatus {
        case .connected:
            disconnect()
        case .disconnecting: break
        case .connecting:
            if coreRecoveryTask != nil { disconnect() }
        case .disconnected, .error:
            Task { await connect() }
        }
    }

    public func applyPendingChanges() {
        guard connectionStatus.isConnected, hasPendingChanges, !switchingNode, !switchingMode else { return }
        let portOK = (runningSettings?.mixedPort == settings.mixedPort)
            || SingBoxProcessManager.isPortAvailable(settings.mixedPort)
        if isMixedPortAvailable != portOK { isMixedPortAvailable = portOK }
        guard portOK else {
            showToast(L10n.tr("端口已被占用，请先更换端口"), symbol: "exclamationmark.triangle", isError: true)
            return
        }
        guard prepareSelection() else { return }
        Task { _ = await replaceCore(with: settings, sourceNodes: nodes) }
    }

    public func connect() async {
        guard !connectionStatus.isConnected, !connectionStatus.isConnecting, prepareSelection() else { return }
        await connectWithSettings(useSystemProxy: settings.autoSystemProxy)
    }

    private func prepareSelection() -> Bool {
        guard !nodes.isEmpty else {
            showToast(L10n.tr("请先导入或添加一个节点"), symbol: "exclamationmark.triangle.fill", isError: true)
            return false
        }

        let candidates = settings.autoSelectEnabled ? autoCandidates(nodes) : nodes
        guard let first = candidates.first else {
            showToast(L10n.tr("当前自动选择地区没有可用节点，请更换地区"), symbol: "globe", isError: true)
            return false
        }
        if !candidates.contains(where: { $0.id == settings.selectedNodeId }) {
            settings.selectedNodeId = first.id
            saveSettings()
        }
        if let node = candidates.first(where: { $0.id == settings.selectedNodeId }),
           let error = WireGuardHelper.validationError(for: node) {
            showToast(error, isError: true)
            return false
        }
        return true
    }

    private func connectWithSettings(useSystemProxy: Bool) async {
        lastRecoveryAttempt = nil
        cancelLatencyTests(silent: true)
        runningSettings = settings
        let usableNodes = nodes.filter { WireGuardHelper.validationError(for: $0) == nil }
        runningNodes = Dictionary(usableNodes.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        await startCore(settings: settings, nodes: nodes, useSystemProxy: useSystemProxy)
    }

    private func startCore(
        settings: AppSettings,
        nodes: [ProxyNode],
        useSystemProxy: Bool,
        connectedToastOverride: String? = nil
    ) async {
        connectionStatus = .connecting
        logs.removeAll()
        trafficHistory = []
        currentUpSpeed = 0
        currentDownSpeed = 0
        connectionSummary = ConnectionSummary()
        activeConnectionCount = 0

        let apiPort = SingBoxProcessManager.findAvailablePort(preferred: settings.clashAPIPort)
        let apiSecret = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)
        let wantsTUN = settings.tunEnabled
        let useTunHelper = wantsTUN && settings.isUsingBundledCore && currentProxyHelperStatus != .notFound

        do {
            let adaptive = settings.adaptiveRoutingEnabled
                ? try AdaptiveRouting(directory: store.baseDirectory.appendingPathComponent("adaptive"), settings: settings)
                : nil
            let options = SingBoxConfigBuilder.BuildOptions(
                nodes: nodes,
                selectedNodeId: settings.selectedNodeId,
                settings: settings,
                clashAPIPort: apiPort,
                clashAPISecret: String(apiSecret),
                cacheFilePath: useTunHelper ? nil : (wantsTUN ? store.tunCacheDBURL.path : store.cacheDBURL.path),
                adaptiveRuleDirectory: adaptive?.directory
            )
            let configData = try SingBoxConfigBuilder.buildJSONData(options: options, appManagedSelection: true)
            let api: ClashAPIClient
            if useTunHelper {
                guard await prepareTunHelper() else {
                    clearRunningConfiguration()
                    connectionStatus = .disconnected
                    return
                }
                api = try await processManager.startTun(
                    config: configData,
                    mixedPort: settings.mixedPort,
                    clashAPIPort: apiPort,
                    clashAPISecret: String(apiSecret)
                )
            } else if wantsTUN {
                api = try await processManager.startElevated(
                    binaryPath: settings.effectiveSingBoxPath,
                    configURL: try store.writeRuntimeConfig(configData),
                    mixedPort: settings.mixedPort,
                    clashAPIPort: apiPort,
                    clashAPISecret: String(apiSecret),
                    workingDirectory: store.baseDirectory
                )
            } else {
                api = try await processManager.start(
                    binaryPath: settings.effectiveSingBoxPath,
                    configURL: try store.writeRuntimeConfig(configData),
                    mixedPort: settings.mixedPort,
                    clashAPIPort: apiPort,
                    clashAPISecret: String(apiSecret)
                )
            }

            // sing-box can restore a cached selector and mode instead of the new config defaults.
            // Select an explicit outbound so the app's region and stability policy controls every switch.
            if let id = settings.selectedNodeId, let node = runningNodes[id] {
                try await api.selectNode(tag: node.singBoxTag)
            }
            try await api.setMode(settings.routingMode)
            self.clashAPI = api
            self.adaptiveRouting = adaptive
            self.isTunActive = wantsTUN
            self.connectionStatus = .connected(since: Date())

            if let id = settings.selectedNodeId, self.settings.recentNodeIDs.first != id {
                rememberNode(id)
                saveSettings()
            }
            startAutoSelection()
            schedulePanelRefresh()
            startTelemetryStreams(api: api)
            startHealthMonitor(api: api)
            refreshExitIP()
            runConnectivityCheck()
            if isAutoSelectRunning { checkRoute(suspectFailure: (selectedNode?.latencyMs ?? 0) < 0) }
            updateRulesIfDue()
            if let connectedToastOverride { showToast(connectedToastOverride) }
            if !wantsTUN && useSystemProxy {
                setSystemProxy(enabled: true, silent: true)
            }
        } catch SingBoxProcessError.authorizationCancelled {
            clearRunningConfiguration()
            self.connectionStatus = .disconnected
            showToast(L10n.tr("已取消 TUN 管理员授权"), symbol: "info.circle.fill")
        } catch {
            await processManager.stopAsync()
            clearRunningConfiguration()
            self.connectionStatus = .error(error.localizedDescription)
            showToast(error.localizedDescription, symbol: "xmark.circle.fill", isError: true)
        }
    }

    public func setTunEnabled(_ enabled: Bool) {
        guard settings.tunEnabled != enabled else { return }
        settings.tunEnabled = enabled
        saveSettings()
    }

    private func clearRunningConfiguration() {
        runningSettings = nil
        runningNodes = [:]
        nodeChangesPending = false
        ruleUpdatePending = false
    }

    private func clearSystemProxyBeforeStopping() -> Bool {
        if isSystemProxyEnabled {
            setSystemProxy(enabled: false, silent: true)
            guard !isSystemProxyEnabled else { return false }
        }
        if recoveryFailed {
            recoveryFailed = !systemProxy.recoverIfNeeded()
            if recoveryFailed {
                showToast(L10n.tr("还原系统代理失败，请检查网络设置"), symbol: "exclamationmark.triangle.fill", isError: true)
                return false
            }
        }
        return true
    }

    private func endSession() {
        healthTask?.cancel()
        healthTask = nil
        coreUnresponsive = false
        approvalTask?.cancel()
        awaitingProxyApproval = false
        cancelHelperRecovery()
        networkRecoveryTask?.cancel()
        networkRecoveryTask = nil
        networkRecoveryID = nil
        coreRecoveryTask?.cancel()
        coreRecoveryTask = nil
        stopTelemetryStreams()
        adaptiveRouting?.reset()
        adaptiveRouting = nil
        autoSelectTask?.cancel()
        autoSelectTask = nil
        cancelLatencyTests(silent: true)
        resetChecks()
        if trafficLedgerDirty {
            store.saveTrafficLedger(trafficLedger)
            trafficLedgerDirty = false
        }
        if backgroundNodesDirty {
            store.saveNodes(nodes)
            backgroundNodesDirty = false
            lastBackgroundNodesSave = Date()
        }
        clashAPI = nil
        isTunActive = false
        currentUpSpeed = 0
        currentDownSpeed = 0
        connectionSummary = ConnectionSummary()
        activeConnectionCount = 0
        activeConnections = []
        connectionsPaused = false
        trafficHistory = []
        if isSystemProxyEnabled {
            setSystemProxy(enabled: false, silent: true)
        } else if recoveryFailed {
            recoveryFailed = !systemProxy.recoverIfNeeded()
        }
    }

    public func disconnect() {
        guard connectionStatus != .disconnecting else { return }
        // Keep the local listener alive if macOS is still pointing at it.
        guard clearSystemProxyBeforeStopping() else { return }
        connectionStatus = .disconnecting
        endSession()
        clearRunningConfiguration()
        Task {
            await processManager.stopAsync()
            connectionStatus = .disconnected
        }
    }

    public func cleanupBeforeQuit() {
        panelRefreshTask?.cancel()
        subAutoUpdateTask?.cancel()
        environmentTask?.cancel()
        portCheckTask?.cancel()
        helperRefreshTask?.cancel()
        pathMonitor?.cancel()
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
        hotkeyManager.unregister()
        endSession()
        let probes = Array(activeProbes.values)
        activeProbes.removeAll()
        for probe in probes {
            probe.stop()
        }
        processManager.stop()
        store.flush()
    }

    private func handleUnexpectedCoreExit(code: Int32) {
        guard !processManager.isRunning else { return }
        recoverCore(reason: L10n.tr("代理核心已退出（代码 \(code)）", "Proxy core exited (code \(code))"))
    }

    private func recoverCore(reason: String) {
        guard connectionStatus.isConnected, let live = runningSettings else { return }
        let useSystemProxy = isSystemProxyEnabled
        guard clearSystemProxyBeforeStopping() else { return }
        connectionStatus = .connecting
        endSession()
        if let lastRecoveryAttempt, Date().timeIntervalSince(lastRecoveryAttempt) < 30 {
            connectionStatus = .disconnecting
            clearRunningConfiguration()
            Task {
                await processManager.stopAsync()
                connectionStatus = .error(L10n.tr("\(reason)，反复异常，请检查配置后连接", "\(reason) repeatedly — check configuration before reconnecting"))
            }
            return
        }

        showToast(L10n.tr("\(reason)，正在恢复", "\(reason) — recovering…"), symbol: "arrow.clockwise")
        coreRecoveryTask = Task { [weak self] in
            guard let self else { return }
            await self.processManager.stopAsync()
            guard !Task.isCancelled else { return }
            self.coreRecoveryTask = nil
            self.lastRecoveryAttempt = Date()
            await self.startCore(settings: live, nodes: Array(self.runningNodes.values), useSystemProxy: useSystemProxy)
        }
    }

    // MARK: - Live Hot Switching & Auto-Select

    public var availableRegions: [String] {
        var flags = Set(nodes.compactMap(\.regionIdentifier))
        if let current = settings.autoSelectRegion { flags.insert(current) }
        return flags.sorted()
    }

    private func autoCandidates(_ list: [ProxyNode]) -> [ProxyNode] {
        list.filter {
            (settings.autoSelectRegion == nil || $0.regionIdentifier == settings.autoSelectRegion)
                && WireGuardHelper.validationError(for: $0) == nil
        }
    }

    public func setAutoRegion(_ region: String?) {
        guard !connectionStatus.isConnecting, !switchingNode, settings.autoSelectRegion != region else { return }
        if selectingBest { cancelLatencyTests(silent: true) }
        settings.autoSelectRegion = region
        saveSettings()
        if settings.autoSelectEnabled {
            setAutoSelectEnabled(true)
        } else {
            runningSettings?.autoSelectRegion = region
        }
    }

    private func startAutoSelection() {
        autoSelectTask?.cancel()
        guard isAutoSelectRunning else { return }
        autoSelectTask = Task { [weak self] in
            var cycle = 0
            while !Task.isCancelled {
                self?.runBackgroundSelection(fullSweep: cycle == 0)
                cycle = (cycle + 1) % 4
                try? await Task.sleep(for: .seconds(45))
            }
        }
    }

    private var canAutoSwitch: Bool {
        isAutoSelectRunning && settings.autoSelectEnabled && activeRoutingMode != .direct
            && lastInterfaceSignature != "" && !switchingNode && !switchingMode
            && !isTestingBandwidth && pendingNodeName == nil
    }

    private var rankedBackups: [ProxyNode] {
        let candidates = autoCandidates(nodes).filter { !nodeChangesPending || isLoaded($0) }
        let cutoff = max(latencyInvalidatedAt, Date().addingTimeInterval(-180))
        return LatencyHistory.rankedBackups(candidates, excluding: runningSettings?.selectedNodeId,
                                            history: latencyHistory, since: cutoff)
    }

    private func runBackgroundSelection(fullSweep: Bool) {
        guard canAutoSwitch, latencyTask == nil || refreshingPanel else { return }
        var candidates = rankedBackups
        guard !candidates.isEmpty else { return }
        if !fullSweep { candidates = Array(candidates.prefix(3)) }
        if let current = selectedNode, !autoCandidates([current]).isEmpty {
            candidates.insert(current, at: 0)
        }
        if refreshingPanel { cancelLatencyTests(silent: true) }
        beginTests(candidates, selectBest: true, background: true)
    }

    private func cancelRouteCheck() {
        routeCheckTask?.cancel()
        routeCheckTask = nil
    }

    /// A slow or blocked test site alone is insufficient to change the active exit.
    private func checkRoute(suspectFailure: Bool) {
        guard let api = clashAPI, let id = runningSettings?.selectedNodeId, let current = runningNodes[id],
              activeRoutingMode != .direct, lastInterfaceSignature != "", routeCheckTask == nil,
              !isTestingBandwidth, !switchingNode, !switchingMode else { return }
        lastRouteCheck = Date()
        let url = effectiveLatencyTestURL
        routeCheckTask = Task {
            defer { if !Task.isCancelled { routeCheckTask = nil } }
            // Periodic checks use one request on a healthy link. On an error signal,
            // start both confirmations and the backup search together.
            if !suspectFailure, await api.quickDelay(tag: current.singBoxTag, url: url) != nil { return }
            guard !Task.isCancelled else { return }
            let backups = canAutoSwitch ? rankedBackups : []
            async let replacement = api.firstReachable(backups, url: url)
            let alternate = URL(string: url)?.host == "www.google.com"
                ? AppSettings.defaultLatencyTestURL : "https://www.google.com/generate_204"
            async let confirmation = api.quickDelay(tag: current.singBoxTag, url: alternate)
            let primary = suspectFailure ? await api.quickDelay(tag: current.singBoxTag, url: url) : nil
            let secondary = await confirmation
            guard !Task.isCancelled, clashAPI === api, runningSettings?.selectedNodeId == id else { return }
            if primary != nil || secondary != nil {
                if hasProxyConnectivityIssue { runConnectivityCheck() }
                return
            }
            routeUnavailable = true
            if !isCheckingConnectivity { runConnectivityCheck(recover: false) }
            guard let result = await replacement, !Task.isCancelled, canAutoSwitch, routeUnavailable,
                  clashAPI === api, runningSettings?.selectedNodeId == id,
                  let index = nodes.firstIndex(where: { $0.id == result.node.id }), isLoaded(nodes[index]),
                  !autoCandidates([nodes[index]]).isEmpty else { return }
            if selectingBest { cancelLatencyTests(silent: true) }
            var best = nodes[index]
            best.latencyMs = result.ms
            best.latencyKind = .realProxy
            best.lastTestedAt = Date()
            nodes[index] = best
            latencyHistory[id, default: LatencyHistory()].record(nil)
            latencyHistory[best.id, default: LatencyHistory()].record(result.ms)
            await switchAutomatically(to: best, api: api)
        }
    }

    public func setAutoSelectEnabled(_ enabled: Bool) {
        guard !connectionStatus.isConnecting, !switchingNode else { return }
        let candidates = autoCandidates(nodes)
        if enabled && candidates.isEmpty {
            showToast(L10n.tr("该地区没有可用节点，请更换地区"), symbol: "globe", isError: true)
            return
        }
        if selectingBest { cancelLatencyTests(silent: true) }
        cancelRouteCheck()
        autoSelectTask?.cancel()
        autoSelectTask = nil
        settings.autoSelectEnabled = enabled
        saveSettings()
        if enabled && connectionStatus.isConnected && !candidates.contains(where: isLoaded) {
            runningSettings?.autoSelectEnabled = false
            showToast(L10n.tr("候选节点尚未加载，请先应用更改"), symbol: "clock")
            return
        }
        runningSettings?.autoSelectEnabled = enabled
        runningSettings?.autoSelectRegion = settings.autoSelectRegion
        restartConnectionPolling()
        if enabled {
            startAutoSelection()
            checkRoute(suspectFailure: hasProxyConnectivityIssue || (selectedNode?.latencyMs ?? 0) < 0)
        }
        schedulePanelRefresh()
    }

    public func selectNode(_ node: ProxyNode, connectIfDisconnected: Bool = false) {
        guard !connectionStatus.isConnecting, !switchingNode, !switchingMode else { return }
        cancelRouteCheck()
        if selectingBest { cancelLatencyTests(silent: true) }
        let wasAuto = settings.autoSelectEnabled
        guard let api = clashAPI else {
            settings.selectedNodeId = node.id
            if wasAuto { settings.autoSelectEnabled = false }
            saveSettings()
            if connectIfDisconnected { Task { await connect() } }
            return
        }

        if !isLoaded(node) {
            if !isTunActive, WireGuardHelper.validationError(for: node) == nil, var next = runningSettings {
                next.selectedNodeId = node.id
                next.autoSelectEnabled = false
                Task {
                    guard await replaceCore(
                        with: next,
                        sourceNodes: nodes,
                        toast: L10n.tr("已加载新节点并切换至 \(nodeTitle(node))", "Loaded new node and switched to \(nodeTitle(node))")
                    ) else { return }
                    settings.selectedNodeId = node.id
                    settings.autoSelectEnabled = false
                    saveSettings()
                }
                return
            }
            if let wgErr = WireGuardHelper.validationError(for: node) {
                showToast(wgErr, symbol: "exclamationmark.triangle.fill", isError: true)
                return
            }
            settings.selectedNodeId = node.id
            if wasAuto {
                autoSelectTask?.cancel()
                runningSettings?.autoSelectEnabled = false
                settings.autoSelectEnabled = false
            }
            saveSettings()
            showToast(
                L10n.tr("已保留当前连接，下次连接使用 \(nodeTitle(node))", "Kept current connection; will use \(nodeTitle(node)) next time"),
                symbol: "clock"
            )
            return
        }
        switchingNode = true
        Task {
            defer { switchingNode = false }
            do {
                try await api.selectNode(tag: node.singBoxTag)
                guard clashAPI === api else { return }
                autoSelectTask?.cancel()
                runningSettings?.autoSelectEnabled = false
                runningSettings?.selectedNodeId = node.id
                rememberNode(node.id)
                if nodes.contains(where: { $0.id == node.id }) {
                    settings.selectedNodeId = node.id
                    settings.autoSelectEnabled = false
                    saveSettings()
                }
                resetChecks()
                refreshExitIP()
                schedulePanelRefresh()
                runConnectivityCheck()
            } catch {
                guard clashAPI === api else { return }
                showToast(L10n.tr("切换失败，已保留当前连接"), symbol: "exclamationmark.triangle.fill", isError: true)
            }
        }
    }

    private func resetChecks() {
        cancelRouteCheck()
        routeUnavailable = false
        lastOutboundError = .distantPast
        lastRouteCheck = .distantPast
        resetBandwidthTest()
        exitIPTask?.cancel()
        connectivityTask?.cancel()
        isCheckingExitIP = false
        isCheckingConnectivity = false
        exitIPInfo = nil
        connectivityResults = []
        gatewayDelay = nil
        dnsDelay = nil
        recentDelays = []
    }

    var isTestingBandwidth: Bool { bandwidthTask != nil }

    var canTestBandwidth: Bool {
        connectionStatus.isConnected && !switchingNode && !switchingMode
            && !isTestingBandwidth && (latencyTask == nil || refreshingPanel)
    }

    func resetBandwidthTest() {
        bandwidthTask?.cancel()
        bandwidthTask = nil
        bandwidth = BandwidthMeasurement()
        bandwidthError = nil
    }

    func startBandwidthTest() {
        guard canTestBandwidth else { return }
        cancelRouteCheck()
        if refreshingPanel { cancelLatencyTests(silent: true) }
        connectivityTask?.cancel()
        isCheckingConnectivity = false
        bandwidth = BandwidthMeasurement()
        bandwidthError = nil
        let port = activeMixedPort
        bandwidthTask = Task {
            do {
                try await ConnectivityChecker.measureBandwidth(mixedPort: port) { sample in
                    guard !Task.isCancelled else { return }
                    self.bandwidth = sample
                }
            } catch {
                guard !Task.isCancelled else { return }
                let phase = bandwidth.isUploading ? L10n.tr("上传") : L10n.tr("下载")
                bandwidthError = (error as? URLError)?.code == .timedOut
                    ? L10n.tr("\(phase)超时，请重试", "\(phase) timed out — please retry")
                    : L10n.tr("\(phase)失败，请检查线路", "\(phase) failed — check your route")
            }
            guard !Task.isCancelled else { return }
            bandwidthTask = nil
        }
    }

    public func refreshExitIP(reportFailure: Bool = false) {
        guard connectionStatus.isConnected, !isCheckingExitIP else { return }
        isCheckingExitIP = true
        let port = activeMixedPort
        exitIPTask = Task {
            let info = await ExitIPChecker.fetchViaProxy(mixedPort: port)
            guard !Task.isCancelled else { return }
            exitIPInfo = info
            isCheckingExitIP = false
            if info == nil && reportFailure {
                showToast(L10n.tr("出口检测失败，请查看「网络诊断」"), symbol: "exclamationmark.triangle.fill", isError: true)
            }
        }
    }

    func runConnectivityCheck(recover: Bool = true) {
        guard connectionStatus.isConnected, lastInterfaceSignature != "", !isCheckingConnectivity, !isTestingBandwidth else { return }
        isCheckingConnectivity = true
        let port = activeMixedPort
        let previousFailure = hasProxyConnectivityIssue
        let report: @MainActor @Sendable (ConnectivityResult) -> Void = { item in
            guard !Task.isCancelled else { return }
            if !item.expectsDirect { self.routeUnavailable = false }
            self.connectivityResults.removeAll { $0.id == item.id }
            self.connectivityResults.append(item)
        }
        let gateway = pathMonitor?.currentPath.gateways.compactMap { endpoint -> String? in
            if case let .hostPort(.ipv4(ip), _) = endpoint { return ip.debugDescription.components(separatedBy: "%").first }
            return nil
        }.first
        let checkDNS = activeRoutingMode == .direct || (settings.smartRoutingEnabled && activeRoutingMode == .rule)
        connectivityTask = Task {
            async let local = Self.localDelays(gateway: gateway, checkDNS: checkDNS)
            var results = await ConnectivityChecker.checkAll(mixedPort: port, onReachable: report)
            guard !Task.isCancelled else { return }
            if recover && activeRoutingMode != .direct && !results.contains(where: { !$0.expectsDirect && $0.isReachable }) {
                checkRoute(suspectFailure: true)
            }
            let failed = Set(results.filter { !$0.isReachable }.map(\.id))
            if !failed.isEmpty {
                let retry = await ConnectivityChecker.checkAll(
                    targets: ConnectivityTarget.defaults.filter { failed.contains($0.id) }, mixedPort: port,
                    onReachable: report)
                guard !Task.isCancelled else { return }
                results = results.map { item in retry.first { $0.id == item.id } ?? item }
            }
            let delays = await local
            guard !Task.isCancelled else { return }
            gatewayDelay = delays.0
            dnsDelay = delays.1
            connectivityResults = results
            if let latency = routeDelay {
                recentDelays = Array((recentDelays + [latency]).suffix(32))
            }
            isCheckingConnectivity = false
            if activeRoutingMode != .direct && !results.contains(where: { !$0.expectsDirect && $0.isReachable }) {
                if !previousFailure {
                    showToast(L10n.tr("外部站点不可达，请查看「网络诊断」"), symbol: "wifi.exclamationmark", isError: true)
                }
            } else {
                routeUnavailable = false
            }
        }
    }

    var routeDelay: Int? {
        if activeRoutingMode == .direct { return connectivityResults.first(where: \.expectsDirect)?.latencyMs }
        return connectivityResults.filter { !$0.expectsDirect }.compactMap(\.latencyMs).min()
    }

    private nonisolated static func localDelays(gateway: String?, checkDNS: Bool) async -> (Int?, Int?) {
        let dns: Int?
        if checkDNS {
            dns = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    var address: UnsafeMutablePointer<addrinfo>?
                    let start = Date()
                    if getaddrinfo("www.baidu.com", nil, nil, &address) == 0 {
                        let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                        freeaddrinfo(address)
                        continuation.resume(returning: ms)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
        } else {
            dns = nil
        }
        guard !Task.isCancelled, let gateway else { return (nil, dns) }
        let output = await commandOutput("/sbin/ping", ["-n", "-c", "1", "-t", "2", "-W", "1000", gateway])
        guard let range = output.range(of: "time="),
              let value = output[range.upperBound...].split(separator: " ").first.flatMap({ Double($0) }) else {
            return (nil, dns)
        }
        return (max(1, Int(value.rounded())), dns)
    }

    public func togglePin(for node: ProxyNode) {
        guard let idx = nodes.firstIndex(where: { $0.id == node.id }) else { return }
        nodes[idx].isPinned.toggle()
        store.saveNodesAsync(nodes)
    }

    public func removalMessage(for ids: Set<UUID>) -> String {
        if !nodes.isEmpty && nodes.allSatisfy({ ids.contains($0.id) }) {
            return connectionStatus.isConnected
                ? L10n.tr("删除后将没有可用节点，当前代理会断开。")
                : L10n.tr("删除后将没有可用节点。")
        }
        if connectionStatus.isConnected, let active = selectedNode, ids.contains(active.id) {
            return L10n.tr(
                "包含正在使用的节点「\(nodeTitle(active))」。本次连接将保留到切换节点或断开时。",
                "Includes active node “\(nodeTitle(active))”. The current connection will remain until you switch nodes or disconnect."
            )
        }
        return L10n.tr(
            "将删除 \(ids.count) 个节点，此操作无法撤销。",
            "This will permanently delete \(ids.count) \(ids.count == 1 ? "node" : "nodes")."
        )
    }

    public func deleteNodes(_ ids: Set<UUID>) {
        latencyHistory = latencyHistory.filter { !ids.contains($0.key) }
        nodes.removeAll { ids.contains($0.id) }
        if !nodes.contains(where: { $0.id == settings.selectedNodeId }) {
            settings.selectedNodeId = nodes.first?.id
            saveSettings()
        }
        recalculateSubscriptionCounts()
        saveNodes()
        saveSubscriptions()
        if nodes.isEmpty && connectionStatus.isConnected {
            disconnect()
        }
    }

    public func exportShareLinks(_ nodes: [ProxyNode]) {
        guard !nodes.isEmpty else {
            showToast(L10n.tr("暂无可导出的节点"), symbol: "info.circle.fill")
            return
        }
        let all = nodes.map { ShareLinkParser.exportURI(for: $0) }.filter { !$0.isEmpty }.joined(separator: "\n")
        copyToClipboard(
            all,
            toastText: L10n.tr(
                "已复制全部 \(nodes.count) 个节点链接",
                "Copied \(nodes.count) node \(nodes.count == 1 ? "link" : "links")"
            )
        )
    }

    func updateDomain(_ domain: String, route: DomainRoute?) {
        settings.setRoute(route, for: domain)
        saveSettings()
    }

    public func addCustomRoutingRule(forHost host: String, direct: Bool) {
        updateDomain(host, route: direct ? .direct : .proxy)
        showToast(connectionStatus.isConnected ? L10n.tr("规则已保存，重连后生效") : L10n.tr("规则已保存"))
    }

    func routeTitle(_ route: DomainRoute?) -> String {
        switch route {
        case .direct: return L10n.tr("直连")
        case .proxy: return L10n.tr("默认代理")
        case .node(let id):
            guard let node = nodes.first(where: { $0.id == id }) else { return L10n.tr("节点已移除 · 拦截") }
            return nodeTitle(node)
        case nil: return L10n.tr("自动分流")
        }
    }

    public func duplicateNode(_ node: ProxyNode) {
        var copy = node
        copy.id = UUID()
        copy.name = L10n.tr("\(node.displayName) 副本", "\(node.displayName) Copy")
        copy.externalId = nil
        copy.latencyMs = nil
        copy.lastTestedAt = nil
        copy.createdAt = Date()
        if let idx = nodes.firstIndex(where: { $0.id == node.id }) {
            nodes.insert(copy, at: idx + 1)
        } else {
            nodes.append(copy)
        }
        saveNodes()
        showToast(L10n.tr("已复制节点 \(nodeTitle(copy))", "Duplicated node \(nodeTitle(copy))"))
    }

    public func exportBackupInteractively() {
        let panel = NSSavePanel()
        panel.title = L10n.tr("导出 Tizi 配置备份")
        panel.nameFieldStringValue = "Tizi-Backup-\(Self.backupDateString()).json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try store.exportBackupData(nodes: nodes, subscriptions: subscriptions, settings: settings)
            try data.write(to: url, options: .atomic)
            showToast(L10n.tr("配置已备份至 \(url.lastPathComponent)", "Backup saved to \(url.lastPathComponent)"))
        } catch {
            showToast(
                L10n.tr("备份失败：\(error.localizedDescription)", "Backup failed: \(error.localizedDescription)"),
                symbol: "xmark.circle.fill",
                isError: true
            )
        }
    }

    public func restoreBackupInteractively() {
        let panel = NSOpenPanel()
        panel.title = L10n.tr("选择 Tizi 配置备份文件")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let bundle = try store.decodeBackupData(data)
            self.nodes = bundle.nodes
            self.subscriptions = bundle.subscriptions
            self.settings = bundle.settings
            L10n.setLanguage(settings.language)
            applyAppearance()
            if self.settings.selectedNodeId == nil || !self.nodes.contains(where: { $0.id == self.settings.selectedNodeId }) {
                self.settings.selectedNodeId = self.nodes.first?.id
            }
            saveNodes()
            saveSubscriptions()
            saveSettings()
            hotkeyManager.setEnabled(settings.globalHotkeysEnabled)
            refreshEnvironment()
            showToast(
                L10n.tr(
                    "已恢复 \(nodes.count) 个节点与 \(subscriptions.count) 个订阅",
                    "Restored \(nodes.count) \(nodes.count == 1 ? "node" : "nodes") and \(subscriptions.count) \(subscriptions.count == 1 ? "subscription" : "subscriptions")"
                )
            )
        } catch {
            showToast(
                L10n.tr("无法解析备份文件：\(error.localizedDescription)", "Could not read backup file: \(error.localizedDescription)"),
                symbol: "xmark.circle.fill",
                isError: true
            )
        }
    }

    private static func backupDateString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        return f.string(from: Date())
    }

    var canDiagnoseWebsite: Bool {
        settings.adaptiveRoutingEnabled && adaptiveRouting != nil && connectionStatus.isConnected && activeRoutingMode == .rule
    }

    func diagnoseWebsite(_ address: String) async -> String {
        guard canDiagnoseWebsite, let api = clashAPI, let adaptiveRouting else {
            return L10n.tr("请使用智能分流，并在「设置 → 高级设置」允许直连探测。")
        }
        return await adaptiveRouting.diagnose(address, api: api)
    }

    public func closeConnection(id: String) {
        guard let api = clashAPI else { return }
        Task {
            await api.closeConnection(id: id)
            if let snapshot = await api.fetchConnectionsSnapshot(), clashAPI === api {
                self.connectionSummary = snapshot.summary
                let remaining = Set(snapshot.connections.map(\.id))
                self.activeConnections.removeAll { !remaining.contains($0.id) }
            }
        }
    }

    public func closeAllConnections() {
        guard let api = clashAPI else { return }
        Task {
            await api.closeAllConnections()
            guard clashAPI === api else { return }
            self.activeConnections = []
            self.connectionSummary = ConnectionSummary(activeCount: 0, totalUp: connectionSummary.totalUp,
                                                       totalDown: connectionSummary.totalDown)
            showToast(L10n.tr("已断开全部活跃连接"), symbol: "xmark.circle.fill")
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            showToast(L10n.tr("开机自启设置失败：请先将 Tizi.app 放入「应用程序」文件夹"), symbol: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func autoSwitchToAvailableMixedPort() {
        let freePort = SingBoxProcessManager.findAvailablePort(preferred: 7890)
        settings.mixedPort = freePort
        saveSettings()
        showToast(L10n.tr("已切换至可用端口 \(freePort)", "Switched to available port \(freePort)"))
    }

    public func setRoutingMode(_ mode: RoutingMode, showHUD: Bool = false) {
        guard activeRoutingMode != mode, !switchingMode, !switchingNode, !connectionStatus.isConnecting else { return }
        cancelRouteCheck()
        if selectingBest { cancelLatencyTests(silent: true) }
        func saveMode() {
            settings.routingMode = mode
            saveSettings()
            if showHUD {
                FloatingHUDController.shared.show(
                    symbol: mode.symbolName,
                    title: L10n.tr("分流模式：\(mode.title)", "Routing: \(mode.title)"),
                    subtitle: mode.subtitle,
                    tint: .accentColor
                )
            }
        }
        guard let api = clashAPI else {
            saveMode()
            return
        }
        switchingMode = true
        Task {
            defer { switchingMode = false }
            do {
                try await api.setMode(mode)
                guard clashAPI === api else { return }
                runningSettings?.routingMode = mode
                saveMode()
                resetChecks()
                refreshExitIP()
                runConnectivityCheck()
            } catch {
                guard clashAPI === api else { return }
                showToast(L10n.tr("模式切换失败，已保留当前连接"), symbol: "exclamationmark.triangle.fill", isError: true)
            }
        }
    }

    // MARK: - System Proxy

    private var currentProxyHelperStatus: SMAppService.Status {
        if ProxyHelper.usesAdHocInstallation { return AdHocProxyHelper.status }
        let status = proxyService.status
        // A bundled daemon can have no background-item record before its first registration.
        if status == .notFound, FileManager.default.fileExists(atPath: Bundle.main.bundleURL
            .appendingPathComponent(ProxyHelper.plistRelativePath).path) {
            return .notRegistered
        }
        return status
    }

    private var isInstalledInApplications: Bool {
        Bundle.main.bundleURL.deletingLastPathComponent().path == "/Applications"
    }

    private var needsProxyHelperRefresh: Bool {
        guard !ProxyHelper.usesAdHocInstallation, proxyHelperStatus == .enabled, isInstalledInApplications else {
            return false
        }
        if UserDefaults.standard.integer(forKey: "registeredProxyHelperRevision") < proxyHelperRevision {
            return true
        }
        if let digest = ProxyHelper.bundleFingerprint(),
           UserDefaults.standard.string(forKey: "registeredProxyHelperDigest") != digest {
            return true
        }
        return false
    }

    private func recordRegisteredProxyHelper() {
        UserDefaults.standard.set(proxyHelperRevision, forKey: "registeredProxyHelperRevision")
        if let digest = ProxyHelper.bundleFingerprint() {
            UserDefaults.standard.set(digest, forKey: "registeredProxyHelperDigest")
        }
    }

    @discardableResult
    private func refreshRegisteredProxyHelper() async -> Bool {
        if let existing = helperRefreshTask {
            return await existing.value
        }
        guard !isSystemProxyEnabled, !isTunActive else { return false }
        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            defer { self.helperRefreshTask = nil }
            if ProxyHelper.usesAdHocInstallation {
                do {
                    if self.currentProxyHelperStatus == .notRegistered {
                        try await AdHocProxyHelper.install()
                    }
                    self.refreshProxyHelper()
                    if self.proxyHelperStatus == .requiresApproval {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                    return self.proxyHelperStatus == .enabled
                } catch SingBoxProcessError.authorizationCancelled {
                    self.showToast(L10n.tr("已取消授权"), symbol: "info.circle.fill")
                } catch {
                    self.showToast(error.localizedDescription, isError: true)
                }
                return false
            }
            do {
                try await self.proxyService.unregister()
                for _ in 0..<10 {
                    if self.currentProxyHelperStatus == .notRegistered { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                var lastError: Error?
                // backgroundtaskmanagementd debounces unregister state updates (~0.5s-3s);
                // polling faster than ~0.5s resets its debounce timer and keeps returning EPERM.
                let registerDelays: [Duration] = [.milliseconds(1200), .milliseconds(2200), .milliseconds(2500)]
                for delay in registerDelays {
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled else { return false }
                    if self.currentProxyHelperStatus != .notRegistered {
                        lastError = nil
                        break
                    }
                    do {
                        try self.proxyService.register()
                        lastError = nil
                        break
                    } catch {
                        if self.proxyService.status == .requiresApproval {
                            lastError = nil
                            break
                        }
                        lastError = error
                        if (error as NSError).code != Int(EPERM) {
                            break
                        }
                    }
                }
                if let lastError {
                    self.showToast(
                        L10n.tr(
                            "辅助服务注册失败（\((lastError as NSError).code)），请检查应用位置和签名",
                            "Helper registration failed (\((lastError as NSError).code)). Check app location and signature."
                        ),
                        isError: true
                    )
                }
                self.refreshProxyHelper()
                if self.proxyHelperStatus == .enabled || self.proxyHelperStatus == .requiresApproval {
                    self.recordRegisteredProxyHelper()
                }
                if self.proxyHelperStatus == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
                return self.proxyHelperStatus == .enabled
            } catch {
                self.showToast(L10n.tr("辅助服务更新失败，请检查系统后台运行权限"), isError: true)
                return false
            }
        }
        helperRefreshTask = task
        return await task.value
    }

    private func cancelHelperRecovery() {
        helperRecoveryTask?.cancel()
        helperRecoveryTask = nil
        helperRecoveryID = nil
    }

    private func scheduleHelperRecovery(silent: Bool) {
        guard helperRecoveryTask == nil else { return }
        let recoveryID = UUID()
        helperRecoveryID = recoveryID
        helperRecoveryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.helperRecoveryID == recoveryID {
                    self.helperRecoveryID = nil
                    self.helperRecoveryTask = nil
                }
            }
            let refreshed = await self.refreshRegisteredProxyHelper()
            guard !Task.isCancelled,
                  self.helperRecoveryID == recoveryID,
                  self.connectionStatus.isConnected,
                  !self.isTunActive,
                  !self.isSystemProxyEnabled else { return }
            if refreshed {
                self.setSystemProxy(enabled: true, silent: silent, allowHelperRecovery: false)
            } else if self.proxyHelperStatus == .requiresApproval {
                self.waitForProxyApproval()
            }
        }
    }

    func refreshProxyHelper() {
        proxyHelperStatus = currentProxyHelperStatus
        if proxyHelperStatus == .enabled, awaitingProxyApproval {
            approvalTask?.cancel()
            awaitingProxyApproval = false
            setSystemProxy(enabled: true)
        }
    }

    func setUpProxyHelper() {
        if ProxyHelper.usesAdHocInstallation {
            if currentProxyHelperStatus == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else {
                Task { await refreshRegisteredProxyHelper() }
            }
            return
        }
        if currentProxyHelperStatus == .notRegistered {
            do {
                try proxyService.register()
            } catch {
                // macOS also reports a registration error while waiting for the first approval.
                if proxyService.status != .requiresApproval {
                    showToast(
                        L10n.tr(
                            "辅助服务注册失败（\((error as NSError).code)），请检查应用位置和签名",
                            "Helper registration failed (\((error as NSError).code)). Check app location and signature."
                        ),
                        isError: true
                    )
                }
            }
        }
        refreshProxyHelper()
        if proxyHelperStatus == .enabled || proxyHelperStatus == .requiresApproval {
            recordRegisteredProxyHelper()
        }
        if proxyHelperStatus == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func prepareTunHelper() async -> Bool {
        if let helperRefreshTask { return await helperRefreshTask.value }
        refreshProxyHelper()
        if proxyHelperStatus == .enabled { return true }
        if ProxyHelper.usesAdHocInstallation, proxyHelperStatus == .notRegistered {
            return await refreshRegisteredProxyHelper()
        }
        setUpProxyHelper()
        if proxyHelperStatus == .requiresApproval {
            showToast(L10n.tr("请允许 Tizi 在后台运行，然后重新连接 TUN"), symbol: "lock")
        }
        return proxyHelperStatus == .enabled
    }

    private func waitForProxyApproval() {
        awaitingProxyApproval = true
        showToast(L10n.tr("请在系统设置中允许 Tizi 在后台运行，授权后将自动开启系统代理"), symbol: "lock")
        approvalTask?.cancel()
        approvalTask = Task { [weak self] in
            // Approval can happen in a notification without activating Tizi again.
            for _ in 0..<120 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.awaitingProxyApproval else { return }
                self.refreshProxyHelper()
            }
        }
    }

    func setAutoSystemProxy(_ enabled: Bool) {
        settings.autoSystemProxy = enabled
        saveSettings()
        if !enabled {
            approvalTask?.cancel()
            awaitingProxyApproval = false
            cancelHelperRecovery()
        }
        if connectionStatus.isConnected && !isTunActive && isSystemProxyEnabled != enabled {
            setSystemProxy(enabled: enabled, silent: true)
        }
    }

    public func setSystemProxy(enabled: Bool, silent: Bool = false) {
        setSystemProxy(enabled: enabled, silent: silent, allowHelperRecovery: true)
    }

    private func setSystemProxy(enabled: Bool, silent: Bool, allowHelperRecovery: Bool) {
        if enabled {
            guard connectionStatus.isConnected, !isTunActive else { return }
            if recoveryFailed {
                recoveryFailed = !systemProxy.recoverIfNeeded()
                if recoveryFailed {
                    showToast(L10n.tr("系统代理还原失败，已保留原配置"), isError: true)
                    return
                }
            }
            // Keep the owner of the original snapshot for the full connection.
            if !isSystemProxyEnabled {
                if helperRefreshTask != nil, allowHelperRecovery {
                    scheduleHelperRecovery(silent: silent)
                    return
                }
                proxyHelperStatus = currentProxyHelperStatus
                if proxyHelperStatus == .notRegistered, ProxyHelper.usesAdHocInstallation {
                    scheduleHelperRecovery(silent: silent)
                    return
                } else if proxyHelperStatus == .notRegistered, isInstalledInApplications {
                    setUpProxyHelper()
                } else if proxyHelperStatus == .requiresApproval && !silent {
                    SMAppService.openSystemSettingsLoginItems()
                }
                if proxyHelperStatus == .requiresApproval {
                    waitForProxyApproval()
                    return
                }
                approvalTask?.cancel()
                awaitingProxyApproval = false
                if proxyHelperStatus == .enabled {
                    proxyHelper = ProxyHelperClient()
                    guard proxyHelper != nil else {
                        showToast(L10n.tr("无法验证辅助服务的签名"), isError: true)
                        return
                    }
                }
            }
            let targets = systemProxy.discoverTargetServices()
            let services: [String]
            var helperTransportFailed = false
            if let proxyHelper {
                if let applied = proxyHelper.enable(port: activeMixedPort, services: targets, bypassDomains: settings.bypassDomains) {
                    services = applied
                } else {
                    services = []
                    helperTransportFailed = true
                }
            } else {
                services = systemProxy.enable(port: activeMixedPort, services: targets, bypassDomains: settings.bypassDomains)
            }
            guard !services.isEmpty else {
                if proxyHelper != nil {
                    if !isSystemProxyEnabled { proxyHelper = nil }
                    if helperTransportFailed, allowHelperRecovery, !isSystemProxyEnabled,
                       !ProxyHelper.usesAdHocInstallation, isInstalledInApplications {
                        scheduleHelperRecovery(silent: silent)
                        return
                    }
                    showToast(L10n.tr("辅助服务未能设置系统代理，请检查后台运行权限"), isError: true)
                } else {
                    if !isSystemProxyEnabled { recoveryFailed = !systemProxy.disable() }
                    showToast(L10n.tr("系统代理设置失败，请检查网络服务和权限"), isError: true)
                }
                return
            }
            cancelHelperRecovery()
            activeProxyServices = services
            isSystemProxyEnabled = true
            if !silent {
                let svcText = services.joined(separator: L10n.isEnglish ? ", " : "、")
                showToast(L10n.tr("已开启系统代理（\(svcText)）", "System Proxy enabled (\(svcText))"))
            }
        } else {
            cancelHelperRecovery()
            guard proxyHelper?.disable() ?? systemProxy.disable() else {
                showToast(L10n.tr("还原系统代理失败，请检查网络设置"), symbol: "exclamationmark.triangle.fill", isError: true)
                return
            }
            proxyHelper = nil
            isSystemProxyEnabled = false
            activeProxyServices = []
            if !silent {
                showToast(L10n.tr("已关闭系统代理"), symbol: "network.slash")
            }
        }
    }

    // MARK: - Latency Testing

    private var refreshingPanel: Bool { backgroundTesting && !selectingBest }

    private var showingNodeList: Bool {
        mainWindowVisible && selectedTabRaw == SidebarTab.nodes.rawValue
    }

    private var showingOverview: Bool {
        mainWindowVisible && selectedTabRaw == SidebarTab.overview.rawValue
    }

    private var shouldRefreshPanel: Bool {
        settings.autoRefreshLatency && (showingOverview || showingNodeList || menuVisible) && lastInterfaceSignature != ""
    }

    private func stopPanelRefresh() {
        panelRefreshTask?.cancel()
        panelRefreshTask = nil
        if refreshingPanel { cancelLatencyTests(silent: true) }
    }

    private func invalidatePanelLatencies() {
        latencyInvalidatedAt = Date()
        stopPanelRefresh()
        schedulePanelRefresh(after: 1.8)
    }

    private func schedulePanelRefresh(after delay: TimeInterval = 0) {
        guard shouldRefreshPanel else {
            stopPanelRefresh()
            return
        }
        panelRefreshTask?.cancel()
        panelRefreshTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            while !Task.isCancelled {
                if self?.bandwidthTask != nil || self?.latencyTask != nil {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                guard let interval = self?.refreshDueLatencies() else { return }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func refreshDueLatencies() -> TimeInterval? {
        guard shouldRefreshPanel else { return nil }
        guard !connectionStatus.isConnecting, !switchingNode else { return 2 }
        let current = connectionStatus.isConnected ? selectedNode?.id : nil
        let now = Date()
        var next: TimeInterval = 30
        // The automatic selector already samples its candidates. The menu and
        // overview only need a handful of nodes when the full list is hidden.
        var candidates: [ProxyNode] = []
        if let selectedNode, nodes.contains(where: { $0.id == selectedNode.id }) {
            candidates.append(selectedNode)
        }
        if showingNodeList {
            candidates += nodes
        } else {
            if showingOverview { candidates += quickNodes }
            if menuVisible { candidates += menuNodes }
        }
        var seen = Set<UUID>()
        let due = candidates.filter { node in
            guard seen.insert(node.id).inserted else { return false }
            if isAutoSelectRunning, node.id != current,
               settings.autoSelectRegion == nil || node.regionIdentifier == settings.autoSelectRegion { return false }
            if let tested = node.lastTestedAt, tested >= latencyInvalidatedAt {
                let ageLimit: TimeInterval = node.id == current ? 30 : 180
                let remaining = ageLimit - now.timeIntervalSince(tested)
                if remaining > 0 {
                    next = min(next, remaining)
                    return false
                }
            }
            return WireGuardHelper.validationError(for: node) == nil
        }
        if !due.isEmpty { beginTests(due, background: true) }
        return max(1, next)
    }

    private var effectiveLatencyTestURL: String {
        settings.latencyTestURL.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ?? AppSettings.defaultLatencyTestURL
    }

    public func testLatency(for node: ProxyNode) {
        if let error = WireGuardHelper.validationError(for: node) {
            showToast(error, symbol: "exclamationmark.triangle", isError: true)
            return
        }
        beginTests([node], single: true)
    }

    public func testAllLatencies(filteredNodes: [ProxyNode]? = nil) {
        let targets = (filteredNodes ?? nodes).filter { WireGuardHelper.validationError(for: $0) == nil }
        guard !targets.isEmpty else {
            showToast(L10n.tr("当前范围没有可测速的节点"), symbol: "info.circle")
            return
        }
        beginTests(targets)
    }

    public func cancelLatencyTests(silent: Bool = false) {
        guard let task = latencyTask else { return }
        task.cancel()
        testGeneration += 1
        let probes = Array(activeProbes.values)
        activeProbes.removeAll()
        if !probes.isEmpty {
            Task {
                for probe in probes {
                    await probe.stopAsync()
                }
            }
        }
        finishTests(wasBackground: backgroundTesting)
        if !silent { showToast(L10n.tr("已停止测速，保留已完成的结果"), symbol: "stop.circle") }
    }

    private func finishTests(wasBackground: Bool) {
        if testProgress > 0 {
            if !wasBackground {
                store.saveNodesAsync(nodes)
                backgroundNodesDirty = false
                lastBackgroundNodesSave = Date()
            } else if testProgress == testTotal {
                backgroundNodesDirty = true
                if Date().timeIntervalSince(lastBackgroundNodesSave) >= 300 {
                    store.saveNodesAsync(nodes)
                    backgroundNodesDirty = false
                    lastBackgroundNodesSave = Date()
                }
            }
        }
        testingNodeIds.removeAll()
        isTestingAll = false
        latencyTask = nil
        selectingBest = false
        backgroundTesting = false
    }

    private func beginTests(_ targets: [ProxyNode],
                            selectBest: Bool = false, background: Bool = false, single: Bool = false) {
        if backgroundTesting && !background { cancelLatencyTests(silent: true) }
        guard latencyTask == nil, !isTestingBandwidth, !connectionStatus.isConnecting else {
            if !background { showToast(L10n.tr("请等待当前操作完成"), symbol: "clock") }
            return
        }
        let panel = background && !selectBest
        let active = clashAPI
        let extra = targets.filter {
            active == nil || !isLoaded($0)
        }
        let extraIDs = Set(extra.map(\.id))
        let generation = testGeneration
        let url = effectiveLatencyTestURL
        let binary = settings.effectiveSingBoxPath
        let dnsProxyPort = (connectionStatus.isConnected && activeRoutingMode != .direct) ? activeMixedPort : nil
        isTestingAll = !single && !background
        selectingBest = selectBest
        backgroundTesting = background
        testProgress = 0
        testTotal = targets.count
        if !background { testingNodeIds = Set(targets.map(\.id)) }

        latencyTask = Task {
            guard !Task.isCancelled else { return }
            let probe = extra.isEmpty ? nil : SingBoxProcessManager()
            let probeKey = probe.map(ObjectIdentifier.init)
            if let probe, let probeKey {
                activeProbes[probeKey] = probe
            }
            defer {
                if let probe, let probeKey {
                    let removed = activeProbes.removeValue(forKey: probeKey)
                    if removed != nil {
                        Task { await probe.stopAsync() }
                    }
                }
                if generation == testGeneration { finishTests(wasBackground: background) }
            }
            let temporary: ClashAPIClient?
            do {
                temporary = try await probe?.startProbe(
                    binaryPath: binary,
                    nodes: extra,
                    latencyTestURL: url,
                    dnsProxyPort: dnsProxyPort
                )
            } catch {
                if let probe, let probeKey {
                    activeProbes.removeValue(forKey: probeKey)
                    await probe.stopAsync()
                }
                guard !Task.isCancelled else { return }
                if !background {
                    showToast(L10n.tr("独立测速启动失败，请检查节点配置"), symbol: "exclamationmark.triangle", isError: true)
                }
                return
            }

            let currentID = selectedNode?.id
            let retryID = isAutoSelectRunning && selectBest ? currentID : nil
            let measureNode: @Sendable (ProxyNode) async -> Int? = { node in
                let api = extraIDs.contains(node.id) ? temporary : active
                let timeout = node.protocolType == .wireguard ? 8000 : 5000
                return await api?.testDelay(tag: node.singBoxTag, url: url, timeoutMs: timeout)
            }
            typealias Result = (node: ProxyNode, ms: Int?, retried: Bool)
            var batch: [UUID: Result] = [:]
            var pendingForeground: [UUID: Result] = [:]
            var pendingProgress = 0
            var lastForegroundFlush = Date.distantPast
            var reachableByID: [UUID: ProxyNode] = [:]
            @MainActor func apply(_ current: ProxyNode, ms: Int?, at date: Date) -> ProxyNode {
                var node = current
                node.latencyMs = ms ?? -1
                node.latencyKind = .realProxy
                node.lastTestedAt = date
                return node
            }
            @MainActor func flushForeground(force: Bool = false) {
                guard !background else { return }
                let now = Date()
                guard force || now.timeIntervalSince(lastForegroundFlush) >= 0.12 else { return }
                lastForegroundFlush = now
                if pendingProgress > 0 {
                    testProgress += pendingProgress
                    pendingProgress = 0
                }
                guard !pendingForeground.isEmpty else { return }
                let updates = pendingForeground
                pendingForeground.removeAll(keepingCapacity: true)
                testingNodeIds.subtract(updates.keys)
                var updatedNodes = nodes
                var modified = false
                for idx in updatedNodes.indices {
                    let id = updatedNodes[idx].id
                    if let result = updates[id], sameOutbound(updatedNodes[idx], result.node) {
                        updatedNodes[idx] = apply(updatedNodes[idx], ms: result.ms, at: now)
                        modified = true
                    }
                }
                if modified { nodes = updatedNodes }
            }
            @MainActor func record(_ result: Result) {
                guard let current = nodes.first(where: { $0.id == result.node.id }),
                      sameOutbound(current, result.node) else { return }
                if !panel {
                    if result.retried { latencyHistory[current.id, default: LatencyHistory()].record(nil) }
                    latencyHistory[current.id, default: LatencyHistory()].record(result.ms)
                }
                if result.ms != nil {
                    reachableByID[current.id] = current
                } else {
                    reachableByID.removeValue(forKey: current.id)
                }
            }
            await withTaskGroup(of: Result.self) { group in
                var index = 0
                func enqueueNext() {
                    guard !Task.isCancelled, index < targets.count else { return }
                    let node = targets[index]
                    index += 1
                    group.addTask {
                        var ms = await measureNode(node)
                        let retry = ms == nil && (panel || node.id == retryID) && !Task.isCancelled
                        if retry { ms = await measureNode(node) }
                        return (node, ms, retry)
                    }
                }

                for _ in 0..<min(6, targets.count) { enqueueNext() }
                for await result in group {
                    guard !Task.isCancelled else { break }
                    enqueueNext()
                    record(result)
                    if result.node.id == retryID, result.ms == nil {
                        checkRoute(suspectFailure: true)
                    }
                    if background {
                        testProgress += 1
                        batch[result.node.id] = result
                    } else {
                        pendingProgress += 1
                        pendingForeground[result.node.id] = result
                        flushForeground()
                    }
                }
            }
            flushForeground(force: true)
            if selectBest, !Task.isCancelled {
                let confirmTargets = LatencyHistory.confirmationTargets(
                    from: Array(reachableByID.values),
                    history: latencyHistory,
                    currentID: currentID
                )
                if !confirmTargets.isEmpty {
                    await withTaskGroup(of: Result.self) { group in
                        for node in confirmTargets {
                            group.addTask {
                                var ms = await measureNode(node)
                                let retry = ms == nil && node.id == retryID && !Task.isCancelled
                                if retry { ms = await measureNode(node) }
                                return (node, ms, retry)
                            }
                        }
                        for await result in group {
                            guard !Task.isCancelled else { break }
                            record(result)
                            if background {
                                batch[result.node.id] = result
                            } else {
                                pendingForeground[result.node.id] = result
                                flushForeground()
                            }
                        }
                    }
                    flushForeground(force: true)
                }
            }
            if let probe, let probeKey {
                activeProbes.removeValue(forKey: probeKey)
                await probe.stopAsync()
            }
            guard !Task.isCancelled else { return }
            if background && !batch.isEmpty {
                let date = Date()
                nodes = nodes.map { node in
                    guard let result = batch[node.id], sameOutbound(node, result.node) else { return node }
                    return apply(node, ms: result.ms, at: date)
                }
            }
            if selectBest {
                selectingBest = false
                backgroundTesting = false
                await chooseBest(Array(reachableByID.values))
            } else if !single && !background {
                showToast(
                    L10n.tr(
                        "测速完成 · \(reachableByID.count)/\(targets.count) 可用",
                        "Test complete · \(reachableByID.count)/\(targets.count) reachable"
                    )
                )
            }
        }
    }

    private func chooseBest(_ measured: [ProxyNode]) async {
        guard canAutoSwitch, let api = clashAPI else { return }
        let saved = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let reachable = measured.filter { item in
            guard let current = saved[item.id] else { return false }
            return sameOutbound(current, item) && (!nodeChangesPending || isLoaded(current))
        }
        func score(_ node: ProxyNode) -> Double {
            latencyHistory[node.id]?.score ?? .infinity
        }
        guard let best = reachable.min(by: { score($0) < score($1) }), !isUsing(best) else { return }
        if let current = reachable.first(where: { isUsing($0) }) {
            guard LatencyHistory.shouldSwitch(currentScore: score(current), bestScore: score(best)) else { return }
        } else if !routeUnavailable, let current = selectedNode, !autoCandidates([current]).isEmpty {
            checkRoute(suspectFailure: true)
            return
        }
        await switchAutomatically(to: best, api: api)
    }

    private func switchAutomatically(to best: ProxyNode, api: ClashAPIClient) async {
        switchingNode = true
        defer { switchingNode = false }
        do {
            try await api.selectNode(tag: best.singBoxTag)
            guard clashAPI === api else { return }
            runningSettings?.selectedNodeId = best.id
            settings.selectedNodeId = best.id
            rememberNode(best.id)
            saveSettings()
            resetChecks()
            refreshExitIP()
            runConnectivityCheck(recover: false)
        } catch {
            if clashAPI === api { showToast(L10n.tr("切换失败，已保留当前连接"), isError: true) }
        }
    }

    // MARK: - Node CRUD & Import

    @discardableResult
    public func importFromText(_ text: String, sourceLabel: String? = nil, defaultName: String? = nil) -> Int {
        let parsed = ShareLinkParser.parse(text: text, defaultName: defaultName)
        let subURLs = ShareLinkParser.extractSubscriptionURLs(from: text)

        if parsed.isEmpty && !subURLs.isEmpty {
            importSubscriptionURLs(subURLs)
            return subURLs.count
        }

        guard !parsed.isEmpty else {
            showToast(L10n.tr("未识别到有效的节点链接、WireGuard 配置或订阅地址"), symbol: "exclamationmark.triangle.fill", isError: true)
            return 0
        }
        let added = mergeNodes(parsed)
        if !subURLs.isEmpty {
            importSubscriptionURLs(subURLs)
        } else if added > 0 {
            let zhLabel = sourceLabel ?? "导入"
            let enMessage = sourceLabel.map { "\($0): \(added) \(added == 1 ? "node" : "nodes")" }
                ?? "Imported \(added) \(added == 1 ? "node" : "nodes")"
            showToast(L10n.tr("成功\(zhLabel) \(added) 个节点", enMessage))
        } else {
            showToast(L10n.tr("节点已存在，未重复添加"), symbol: "info.circle.fill")
        }
        return added
    }

    public func importSubscriptionURLs(_ urls: [String]) {
        guard !urls.isEmpty else { return }
        var toFetch: [SubscriptionItem] = []
        for raw in urls {
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            if let existing = subscriptions.first(where: { $0.url == cleaned }) {
                toFetch.append(existing)
            } else {
                let sub = SubscriptionItem(
                    name: SubscriptionFetcher.defaultName(forURL: cleaned),
                    url: cleaned
                )
                subscriptions.append(sub)
                toFetch.append(sub)
            }
        }
        guard !toFetch.isEmpty else { return }
        saveSubscriptions()
        showToast(
            L10n.tr(
                "正在拉取 \(toFetch.count) 个订阅…",
                "Fetching \(toFetch.count) \(toFetch.count == 1 ? "subscription" : "subscriptions")…"
            ),
            symbol: "arrow.triangle.2.circlepath"
        )
        Task { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: Void.self) { group in
                for sub in toFetch {
                    group.addTask {
                        await self.updateSubscription(sub)
                    }
                }
            }
        }
    }

    public func importWireGuardConfFiles() {
        let panel = NSOpenPanel()
        panel.title = L10n.tr("选择 WireGuard 配置文件 (.conf)")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "conf"), .plainText, .text].compactMap { $0 }
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        var allParsed: [ProxyNode] = []
        for url in panel.urls {
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let baseName = url.deletingPathExtension().lastPathComponent.nonEmpty
            allParsed.append(contentsOf: ShareLinkParser.parse(text: content, defaultName: baseName))
        }

        guard !allParsed.isEmpty else {
            showToast(L10n.tr("所选文件中未识别到有效的 WireGuard 配置"), symbol: "exclamationmark.triangle.fill", isError: true)
            return
        }
        let added = mergeNodes(allParsed)
        if added > 0 {
            showToast(
                L10n.tr(
                    "已导入 \(added) 个 WireGuard 节点",
                    "Imported \(added) WireGuard \(added == 1 ? "node" : "nodes")"
                )
            )
        } else {
            showToast(L10n.tr("节点已存在，未重复添加"), symbol: "info.circle.fill")
        }
    }

    public func copyWireGuardConf(for node: ProxyNode) {
        let conf = ShareLinkParser.exportWireGuardConf(for: node)
        guard !conf.isEmpty else { return }
        copyToClipboard(conf, toastText: L10n.tr("已复制 WireGuard 配置 (.conf)"))
    }

    public func exportWireGuardConfFile(for node: ProxyNode) {
        let conf = ShareLinkParser.exportWireGuardConf(for: node)
        guard !conf.isEmpty else { return }

        let invalidChars = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let sanitized = node.displayName
            .components(separatedBy: invalidChars)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = sanitized.isEmpty ? "wireguard" : sanitized

        let panel = NSSavePanel()
        panel.title = L10n.tr("导出 WireGuard 配置文件")
        panel.nameFieldStringValue = "\(baseName).conf"
        if let confType = UTType(filenameExtension: "conf") {
            panel.allowedContentTypes = [confType, .plainText]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(conf.utf8).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            showToast(L10n.tr("已导出 \(url.lastPathComponent)", "Exported \(url.lastPathComponent)"))
        } catch {
            showToast(
                L10n.tr("导出失败：\(error.localizedDescription)", "Export failed: \(error.localizedDescription)"),
                symbol: "xmark.circle.fill",
                isError: true
            )
        }
    }

    public func importFromClipboard() {
        guard let str = NSPasteboard.general.string(forType: .string)?.nonEmpty else {
            showToast(L10n.tr("剪贴板为空"), symbol: "doc.on.clipboard", isError: true)
            return
        }
        importFromText(str, sourceLabel: L10n.tr("从剪贴板导入", "Imported from clipboard"))
    }

    public func importFromLocalV2RayN() {
        do {
            let result = try V2RayNImporter.importFromLocalV2RayN()
            var addedSubs = 0
            var subIdRemap: [UUID: UUID] = [:]

            for sub in result.subscriptions {
                if let existing = subscriptions.first(where: {
                    ($0.externalId != nil && $0.externalId == sub.externalId) || $0.url == sub.url
                }) {
                    subIdRemap[sub.id] = existing.id
                } else {
                    subscriptions.append(sub)
                    subIdRemap[sub.id] = sub.id
                    addedSubs += 1
                }
            }

            let remappedNodes = result.nodes.map { node -> ProxyNode in
                var copy = node
                if let oldSubId = node.subscriptionId, let mapped = subIdRemap[oldSubId] {
                    copy.subscriptionId = mapped
                }
                return copy
            }

            let addedNodes = mergeNodes(remappedNodes)
            recalculateSubscriptionCounts()
            saveSubscriptions()
            settings.hasCompletedInitialImport = true
            saveSettings()
            refreshEnvironment()

            if addedNodes > 0 || addedSubs > 0 {
                var parts: [String] = []
                if addedNodes > 0 {
                    parts.append(L10n.tr("\(addedNodes) 个节点", "\(addedNodes) \(addedNodes == 1 ? "node" : "nodes")"))
                }
                if addedSubs > 0 {
                    parts.append(L10n.tr("\(addedSubs) 个订阅", "\(addedSubs) \(addedSubs == 1 ? "subscription" : "subscriptions")"))
                }
                let joined = parts.joined(separator: L10n.isEnglish ? " and " : "、")
                showToast(L10n.tr("已从本机 v2rayN 导入 \(joined)", "Imported \(joined) from local v2rayN"))
            } else if !result.nodes.isEmpty {
                showToast(L10n.tr("本机 v2rayN 节点已是最新"), symbol: "checkmark.circle.fill")
            } else {
                showToast(L10n.tr("本机 v2rayN 暂无可导入的节点"), symbol: "info.circle.fill")
            }
        } catch {
            showToast(error.localizedDescription, symbol: "xmark.circle.fill", isError: true)
        }
    }

    public func upsertNode(_ node: ProxyNode) {
        if let idx = nodes.firstIndex(where: { $0.id == node.id }) {
            let changed = !sameOutbound(nodes[idx], node)
            nodes[idx] = node
            if changed {
                latencyHistory[node.id] = nil
                nodes[idx].latencyMs = nil
                nodes[idx].lastTestedAt = nil
                nodes[idx].latencyKind = nil
            }
            showToast(L10n.tr("已更新节点 \(nodeTitle(node))", "Updated node \(nodeTitle(node))"))
        } else {
            nodes.append(node)
            if settings.selectedNodeId == nil {
                settings.selectedNodeId = node.id
                saveSettings()
            }
            showToast(L10n.tr("已添加节点 \(nodeTitle(node))", "Added node \(nodeTitle(node))"))
        }
        saveNodes()
    }

    public func copyShareLink(for node: ProxyNode) {
        let uri = ShareLinkParser.exportURI(for: node)
        copyToClipboard(uri, toastText: L10n.tr("已复制分享链接"))
    }

    public func copyShellProxyCommand() {
        copyToClipboard(shellExportCommand, toastText: L10n.tr("已复制终端代理命令"))
    }

    public func copyToClipboard(_ text: String, toastText: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showToast(toastText, symbol: "doc.on.doc.fill")
    }

    // MARK: - Subscriptions

    public func editSubscription(_ id: UUID, name: String, url: String, userAgent: String) {
        let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = subscriptions.firstIndex(where: { $0.id == id }) else { return }
        guard !subscriptions.contains(where: { $0.id != id && $0.url == address }) else {
            showToast(L10n.tr("该地址已有订阅"), isError: true)
            return
        }
        subscriptions[index].name = name.nonEmpty ?? SubscriptionFetcher.defaultName(forURL: address)
        if subscriptions[index].url != address {
            subscriptions[index].usageInfo = nil
            subscriptions[index].lastUpdated = nil
            subscriptions[index].addedCount = nil
            subscriptions[index].removedCount = nil
        }
        subscriptions[index].url = address
        subscriptions[index].userAgent = userAgent.nonEmpty
        subscriptions[index].lastUpdateError = nil
        let sub = subscriptions[index]
        saveSubscriptions()
        Task { await updateSubscription(sub) }
    }

    public func addSubscription(name: String, url: String, userAgent: String? = nil) {
        let cleanedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedURL.isEmpty else { return }
        if let existing = subscriptions.first(where: { $0.url == cleanedURL }) {
            showToast(L10n.tr("该订阅已存在，正在刷新节点…"), symbol: "arrow.clockwise")
            Task { await updateSubscription(existing) }
            return
        }
        let sub = SubscriptionItem(
            name: name.nonEmpty ?? SubscriptionFetcher.defaultName(forURL: cleanedURL),
            url: cleanedURL,
            userAgent: userAgent?.nonEmpty
        )
        subscriptions.append(sub)
        saveSubscriptions()
        Task { await updateSubscription(sub) }
    }

    public func updateSubscription(_ sub: SubscriptionItem, silent: Bool = false) async {
        guard !updatingSubIds.contains(sub.id) else { return }
        updatingSubIds.insert(sub.id)
        defer { updatingSubIds.remove(sub.id) }

        do {
            let proxyPort: Int? = connectionStatus.isConnected ? activeMixedPort : nil
            let fetchResult = try await SubscriptionFetcher.fetch(subscription: sub, useLocalProxyPort: proxyPort)
            guard subscriptions.contains(where: { $0.id == sub.id && $0.url == sub.url && $0.userAgent == sub.userAgent }) else { return }
            let fetchedNodes = fetchResult.nodes
            // Keep outbound tags stable for unchanged subscription entries.
            var previous = Dictionary(grouping: nodes.filter { $0.subscriptionId == sub.id }, by: \.dedupFingerprint)
            let mergedFetched = fetchedNodes.map { item -> ProxyNode in
                guard let old = previous[item.dedupFingerprint]?.popLast() else { return item }
                var copy = item
                copy.id = old.id
                copy.createdAt = old.createdAt
                copy.isPinned = old.isPinned
                if sameOutbound(old, copy) {
                    copy.latencyMs = old.latencyMs
                    copy.latencyKind = old.latencyKind
                    copy.lastTestedAt = old.lastTestedAt
                }
                return copy
            }

            // Replace existing nodes belonging to this subscription
            let previousIDs = Set(nodes.filter { $0.subscriptionId == sub.id }.map(\.id))
            let updatedIDs = Set(mergedFetched.map(\.id))
            for removedID in previousIDs.subtracting(updatedIDs) {
                latencyHistory[removedID] = nil
            }
            nodes.removeAll { $0.subscriptionId == sub.id }
            nodes.append(contentsOf: mergedFetched)

            if let idx = subscriptions.firstIndex(where: { $0.id == sub.id }) {
                subscriptions[idx].lastUpdated = Date()
                subscriptions[idx].lastUpdateError = nil
                subscriptions[idx].addedCount = updatedIDs.subtracting(previousIDs).count
                subscriptions[idx].removedCount = previousIDs.subtracting(updatedIDs).count
                subscriptions[idx].nodeCount = mergedFetched.count
                if let usage = fetchResult.usageInfo {
                    subscriptions[idx].usageInfo = usage
                }
                if let suggested = fetchResult.suggestedName?.nonEmpty,
                   subscriptions[idx].name == "新订阅"
                    || subscriptions[idx].name == "New Subscription"
                    || subscriptions[idx].name == SubscriptionFetcher.defaultName(forURL: subscriptions[idx].url) {
                    subscriptions[idx].name = suggested
                }
            }

            if !nodes.contains(where: { $0.id == settings.selectedNodeId }) {
                settings.selectedNodeId = nodes.first?.id
            }

            saveNodes()
            saveSubscriptions()
            saveSettings()
        } catch {
            if let index = subscriptions.firstIndex(where: { $0.id == sub.id && $0.url == sub.url }) {
                subscriptions[index].lastUpdateError = error.localizedDescription
                saveSubscriptions()
            }
            if !silent {
                showToast(
                    L10n.tr(
                        "更新「\(sub.name)」失败：\(error.localizedDescription)",
                        "Failed to update “\(sub.name)”: \(error.localizedDescription)"
                    ),
                    symbol: "xmark.circle.fill",
                    isError: true
                )
            }
        }
    }

    public func updateAllSubscriptions() {
        let enabledSubs = subscriptions.filter(\.isEnabled)
        guard !enabledSubs.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: Void.self) { group in
                for sub in enabledSubs {
                    group.addTask {
                        await self.updateSubscription(sub)
                    }
                }
            }
        }
    }

    public func deleteSubscription(_ sub: SubscriptionItem, deleteNodes: Bool = true) {
        subscriptions.removeAll { $0.id == sub.id }
        if deleteNodes {
            self.deleteNodes(Set(nodes.filter { $0.subscriptionId == sub.id }.map(\.id)))
        } else {
            for idx in nodes.indices where nodes[idx].subscriptionId == sub.id {
                nodes[idx].subscriptionId = nil
            }
            saveNodes()
            saveSubscriptions()
        }
    }

    // MARK: - Settings & Environment

    public func saveSettings() {
        store.saveSettingsAsync(settings)
    }

    public func saveNodes() {
        nodeChangesPending = runningSettings != nil
            && (nodes.count != runningNodes.count || nodes.contains { !isLoaded($0) })
        backgroundNodesDirty = false
        lastBackgroundNodesSave = Date()
        store.saveNodesAsync(nodes)
    }

    public func saveSubscriptions() {
        store.saveSubscriptionsAsync(subscriptions)
    }

    public func refreshEnvironment() {
        let singBoxPath = settings.singBoxPath
        let rulesDir = settings.rulesDirectory
        let ruleInfo = AppResources.activeRulesSourceDescription(customDirectory: rulesDir)
        rulesStatusLabel = ruleInfo.label
        rulesUpdatedAt = ruleInfo.updatedAt
        environmentTask?.cancel()
        environmentTask = Task { [weak self] in
            let info = await V2RayNImporter.detectEnvironmentAsync(
                singBoxPath: singBoxPath,
                rulesDirectory: rulesDir
            )
            guard !Task.isCancelled, let self else { return }
            self.environmentInfo = info
        }
    }

    private func updateRulesIfDue() {
        guard connectionStatus.isConnected, settings.rulesDirectory.isEmpty,
              rulesUpdatedAt.map({ Date().timeIntervalSince($0) >= 7 * 86400 }) ?? true,
              lastRuleUpdateAttempt.map({ Date().timeIntervalSince($0) >= 6 * 3600 }) ?? true else { return }
        updateRuleSets(silent: true)
    }

    func updateRuleSets(silent: Bool = false) {
        guard !isUpdatingRules else { return }
        isUpdatingRules = true
        lastRuleUpdateAttempt = Date()
        let proxyPort: Int? = connectionStatus.isConnected ? activeMixedPort : nil

        Task {
            do {
                _ = try await RuleSetUpdater.updateAll(useLocalProxyPort: proxyPort)
                self.refreshEnvironment()
                if !silent { self.ruleUpdatePending = self.runningSettings != nil }
            } catch {
                if !silent { self.showToast(error.localizedDescription, symbol: "xmark.circle.fill", isError: true) }
            }
            self.isUpdatingRules = false
        }
    }

    public func openDataDirectoryInFinder() {
        NSWorkspace.shared.open(AppResources.userDataDirectory)
    }

    public func clearLogs() {
        logs.removeAll()
        processManager.clearLogs()
    }

    // MARK: - Toast

    public func showToast(_ text: String, symbol: String = "checkmark.circle.fill", isError: Bool = false) {
        toastTask?.cancel()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            toast = ToastMessage(text, symbol: symbol, isError: isError)
        } else {
            withAnimation(.spring(duration: 0.28)) {
                toast = ToastMessage(text, symbol: symbol, isError: isError)
            }
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                self.toast = nil
            } else {
                withAnimation(.easeOut(duration: 0.22)) {
                    self.toast = nil
                }
            }
        }
    }

    // MARK: - Private Helpers

    private func mergeNodes(_ incoming: [ProxyNode]) -> Int {
        var existingExtIds = Set(nodes.compactMap(\.externalId))
        var existingFingerprints = Set(nodes.map(\.dedupFingerprint))
        var added = 0

        for node in incoming {
            if let ext = node.externalId, existingExtIds.contains(ext) {
                continue
            }
            if existingFingerprints.contains(node.dedupFingerprint) {
                continue
            }
            nodes.append(node)
            if let ext = node.externalId { existingExtIds.insert(ext) }
            existingFingerprints.insert(node.dedupFingerprint)
            added += 1
        }

        if settings.selectedNodeId == nil, let first = nodes.first {
            settings.selectedNodeId = first.id
            saveSettings()
        }
        if added > 0 {
            saveNodes()
        }
        return added
    }

    private func recalculateSubscriptionCounts() {
        for idx in subscriptions.indices {
            let sid = subscriptions[idx].id
            subscriptions[idx].nodeCount = nodes.filter { $0.subscriptionId == sid }.count
        }
    }

    private func startTelemetryStreams(api: ClashAPIClient) {
        stopTelemetryStreams()

        trafficTask = Task { [weak self] in
            var retryDelay = 1
            while !Task.isCancelled {
                for await sample in api.streamTraffic() {
                    guard let self, !Task.isCancelled, self.clashAPI === api else { return }
                    retryDelay = 1
                    if self.currentUpSpeed != sample.upBytesPerSec {
                        self.currentUpSpeed = sample.upBytesPerSec
                    }
                    if self.currentDownSpeed != sample.downBytesPerSec {
                        self.currentDownSpeed = sample.downBytesPerSec
                    }
                    self.trafficHistory.append(sample)
                    if self.trafficHistory.count > self.maxHistoryPoints + 256 {
                        self.trafficHistory.removeFirst(self.trafficHistory.count - self.maxHistoryPoints)
                    }
                    if sample.upBytesPerSec > 0 || sample.downBytesPerSec > 0 {
                        self.trafficLedger.add(upBytes: sample.upBytesPerSec, downBytes: sample.downBytesPerSec)
                        self.trafficLedgerDirty = true
                    }
                    self.ledgerSampleTicks += 1
                    if self.ledgerSampleTicks >= 15 {
                        self.ledgerSampleTicks = 0
                        if self.trafficLedgerDirty {
                            self.trafficLedgerDirty = false
                            self.store.saveTrafficLedgerAsync(self.trafficLedger)
                        }
                    }
                }
                guard !Task.isCancelled, self?.clashAPI === api else { return }
                if let self {
                    if self.currentUpSpeed != 0 { self.currentUpSpeed = 0 }
                    if self.currentDownSpeed != 0 { self.currentDownSpeed = 0 }
                }
                try? await Task.sleep(for: .seconds(retryDelay))
                retryDelay = min(30, retryDelay * 2)
            }
        }
        restartConnectionPolling()
    }

    private func restartConnectionPolling() {
        connectionsTask?.cancel()
        let display = mainWindowVisible && !connectionsPaused
        let adaptive = canDiagnoseWebsite ? adaptiveRouting : nil
        let measure = isAutoSelectRunning && activeRoutingMode != .direct
        guard let api = clashAPI else { return }
        let showingConnections = selectedTabRaw == SidebarTab.connections.rawValue
        let detail = display && (showingOverview || showingConnections)
        let port = activeMixedPort
        connectionsTask = Task { [weak self] in
            while !Task.isCancelled {
                let downloading = measure && (self?.currentDownSpeed ?? 0) >= 64_000
                if let snapshot = await api.fetchConnectionsSnapshot() {
                    guard !Task.isCancelled, let self, self.clashAPI === api else { return }
                    if self.lastInterfaceSignature != "" { adaptive?.observe(snapshot.connections, api: api) }
                    if downloading, self.lastInterfaceSignature != "",
                       let id = self.runningSettings?.selectedNodeId, let current = self.runningNodes[id] {
                        // Only credit downloads with a confirmed node tag, never direct traffic.
                        let now = Date()
                        let peak = snapshot.connections.compactMap { item -> Double? in
                            guard item.download >= 64_000, item.chains.contains(current.singBoxTag),
                                  let start = item.start, now.timeIntervalSince(start) >= 1 else { return nil }
                            return Double(item.download) * 8 / now.timeIntervalSince(start) / 1_000_000
                        }.max()
                        if let peak { self.latencyHistory[id, default: LatencyHistory()].recordDownload(mbps: peak) }
                    }
                    if display {
                        if self.connectionSummary != snapshot.summary {
                            self.connectionSummary = snapshot.summary
                        }
                        if self.activeConnectionCount != snapshot.summary.activeCount {
                            self.activeConnectionCount = snapshot.summary.activeCount
                        }
                    }
                    var items = snapshot.connections
                    let now = Date()
                    let needsLookup = detail
                        && now.timeIntervalSince(self.lastProcessLookup) >= 2.5
                        && items.contains {
                            $0.processPath.isEmpty && $0.sourcePort != nil && self.knownProcessPaths[$0.id] == nil
                        }
                    let processes: [Int: String]
                    if needsLookup {
                        self.lastProcessLookup = now
                        processes = await Self.localProcesses(port: port)
                    } else {
                        processes = [:]
                    }
                    guard !Task.isCancelled, self.clashAPI === api else { return }
                    var nextKnown: [String: String] = [:]
                    nextKnown.reserveCapacity(items.count)
                    for i in items.indices {
                        if items[i].processPath.isEmpty {
                            if let path = self.knownProcessPaths[items[i].id], !path.isEmpty {
                                items[i].processPath = path
                            } else if let source = items[i].sourcePort, let path = processes[source] {
                                items[i].processPath = path
                            }
                        }
                        if !items[i].processPath.isEmpty {
                            nextKnown[items[i].id] = items[i].processPath
                        }
                    }
                    self.knownProcessPaths = nextKnown
                    if display && showingConnections { self.activeConnections = items }
                    let sample = ActivitySnapshot(items: items, previous: self.lastCounters,
                                                  since: self.applicationHistory.last?.timestamp, now: Date())
                    self.lastCounters = Dictionary(items.map { ($0.id, $0.upload + $0.download) }, uniquingKeysWith: { _, latest in latest })
                    if sample.proxyBytes > 0 || sample.directBytes > 0 {
                        self.trafficLedger.recordRoutes(proxy: sample.proxyBytes, direct: sample.directBytes, on: sample.timestamp)
                        self.trafficLedgerDirty = true
                    }
                    self.applicationHistory.append(sample)
                    if self.applicationHistory.count > self.maxHistoryPoints + 256 {
                        let cutoff = sample.timestamp.addingTimeInterval(-3600)
                        if let keepFrom = self.applicationHistory.firstIndex(where: { $0.timestamp >= cutoff }) {
                            if keepFrom > 0 { self.applicationHistory.removeFirst(keepFrom) }
                        } else {
                            self.applicationHistory.removeAll(keepingCapacity: true)
                        }
                    }
                }
                try? await Task.sleep(for: .milliseconds(detail ? 1000 : 5000))
            }
        }
    }

    // Some macOS versions leave processPath empty on loopback HTTP/SOCKS connections.
    private nonisolated static func localProcesses(port: Int) async -> [Int: String] {
        let data = await commandOutput("/usr/sbin/lsof", ["-nP", "-iTCP@127.0.0.1:\(port)", "-sTCP:ESTABLISHED", "-Fpcn"])
        var owners: [Int: String] = [:]
        var path = [UInt8](repeating: 0, count: 4096)
        var pid: Int32?
        var name = ""
        for line in data.split(separator: "\n") {
            let value = line.dropFirst()
            switch line.first {
            case "p": pid = Int32(value)
            case "c": name = String(value)
            case "n":
                let suffix = "->127.0.0.1:\(port)"
                if let pid, value.hasPrefix("127.0.0.1:"), value.hasSuffix(suffix),
                   let source = Int(value.dropFirst(10).dropLast(suffix.count)) {
                    // The full path identifies the containing app for browser and Electron helpers.
                    let length = proc_pidpath(pid, &path, UInt32(path.count))
                    owners[source] = length > 0 ? String(decoding: path.prefix(Int(length)), as: UTF8.self) : name
                }
            default: break
            }
        }
        return owners
    }

    private final class SubprocessCancellationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        func register(_ proc: Process) -> Bool {
            lock.withLock {
                if cancelled { return false }
                process = proc
                return true
            }
        }

        func clear() {
            lock.withLock { process = nil }
        }

        func cancel() {
            let target = lock.withLock { () -> Process? in
                cancelled = true
                return process
            }
            if let target, target.isRunning {
                target.terminate()
            }
        }
    }

    private nonisolated static func commandOutput(_ path: String, _ arguments: [String]) async -> String {
        let box = SubprocessCancellationBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    if Task.isCancelled {
                        continuation.resume(returning: "")
                        return
                    }
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: path)
                    process.arguments = arguments
                    let output = Pipe()
                    process.standardOutput = output
                    process.standardError = FileHandle.nullDevice
                    guard box.register(process) else {
                        continuation.resume(returning: "")
                        return
                    }
                    defer {
                        box.clear()
                        if process.isRunning { process.terminate() }
                    }
                    do {
                        try process.run()
                    } catch {
                        continuation.resume(returning: "")
                        return
                    }
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(returning: String(decoding: data, as: UTF8.self))
                }
            }
        } onCancel: {
            box.cancel()
        }
    }

    private func stopTelemetryStreams() {
        applicationHistory = []
        lastCounters = [:]
        knownProcessPaths = [:]
        lastProcessLookup = .distantPast
        trafficTask?.cancel()
        trafficTask = nil
        connectionsTask?.cancel()
        connectionsTask = nil
    }
}
