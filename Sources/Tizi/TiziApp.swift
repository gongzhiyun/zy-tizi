import AppKit
import SwiftUI
import TiziCore

@MainActor
final class TiziAppDelegate: NSObject, NSApplicationDelegate {
    let appState = AppState()
    private var started = false

    var reopenMainWindow: (() -> Void)?
    private var sigtermSource: DispatchSourceSignal?
    private var sigintSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: avoid two copies fighting over ports or system proxy
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0 != NSRunningApplication.current }
            if let existing = others.first {
                existing.activate()
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.regular)
        started = true
        appState.applyAppearance()
        Task { await appState.finishLaunch() }

        // Ensure SIGTERM / SIGINT also trigger graceful core & system proxy cleanup
        signal(SIGTERM, SIG_IGN)
        let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSrc.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.appState.cleanupBeforeQuit()
                exit(0)
            }
        }
        termSrc.resume()
        self.sigtermSource = termSrc

        signal(SIGINT, SIG_IGN)
        let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSrc.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.appState.cleanupBeforeQuit()
                exit(0)
            }
        }
        intSrc.resume()
        self.sigintSource = intSrc

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
    }

    @objc private func handleWindowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow,
              !(closed is NSPanel),
              closed.level == .normal
        else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard let self else { return }
            let hasVisibleMainWindow = NSApp.windows.contains { w in
                w.isVisible && !(w is NSPanel) && w.level == .normal
            }
            if !hasVisibleMainWindow,
               self.appState.settings.hideDockIconWhenClosed,
               NSApp.activationPolicy() != .accessory {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if started {
            appState.refreshProxyHelper()
            appState.refreshMixedPortAvailability()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NSApp.setActivationPolicy(.regular)
        if !flag {
            reopenMainWindow?()
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        if started {
            appState.cleanupBeforeQuit()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep living silently in the menu bar when the main window is closed
        false
    }
}

@main
struct TiziApp: App {
    @NSApplicationDelegateAdaptor(TiziAppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Tizi", id: "main") {
            MainWindowHost(appDelegate: appDelegate)
                .environment(appDelegate.appState)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1000, height: 728)
        .windowResizability(.contentMinSize)
        .commands {
            ProxyCommands(appState: appDelegate.appState)
        }

        MenuBarExtra {
            MenuBarHost(appDelegate: appDelegate)
                .environment(appDelegate.appState)
        } label: {
            MenuBarLabelView(appState: appDelegate.appState)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MainWindowHost: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    let appDelegate: TiziAppDelegate

    var body: some View {
        MainWindowView()
            .environment(\.locale, appState.settings.language.locale)
            .environment(\.tiziFrostedGlass, appState.settings.frostedGlassEnabled)
            .background {
                PanelVisibility { appState.mainWindowVisible = $0 }
            }
            .onAppear {
                appDelegate.reopenMainWindow = { openWindow(id: "main") }
                appState.applyAppearance()
            }
    }
}

private struct MenuBarHost: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    let appDelegate: TiziAppDelegate

    var body: some View {
        MenuBarPopoverView(isVisible: appState.menuVisible)
            .environment(\.locale, appState.settings.language.locale)
            .environment(\.tiziFrostedGlass, appState.settings.frostedGlassEnabled)
            .background {
                PanelVisibility { appState.menuVisible = $0 }
            }
            .onAppear {
                appDelegate.reopenMainWindow = { openWindow(id: "main") }
            }
    }
}

// SwiftUI can reuse the same content when a closed window is shown again.
private struct PanelVisibility: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Observer { Observer() }

    func updateNSView(_ view: Observer, context: Context) {
        view.onChange = onChange
        view.updateVisibility()
    }

    static func dismantleNSView(_ view: Observer, coordinator: ()) {
        view.onChange?(false)
        view.onChange = nil
    }

    final class Observer: NSView {
        var onChange: ((Bool) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(updateVisibility),
                    name: NSWindow.didChangeOcclusionStateNotification,
                    object: window
                )
            }
            updateVisibility()
        }

        @objc func updateVisibility() {
            onChange?(window?.occlusionState.contains(.visible) == true)
        }
    }
}

private struct MenuBarLabelView: View {
    let appState: AppState

    // Template artwork keeps the folded T legible in both menu bar appearances.
    private static let mark: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let p = NSBezierPath()
            p.move(to: .init(x: 1, y: 6))
            p.curve(to: .init(x: 5, y: 2.4), controlPoint1: .init(x: 1, y: 4), controlPoint2: .init(x: 2.5, y: 2.4))
            p.line(to: .init(x: 12, y: 2.4))
            p.curve(to: .init(x: 17.2, y: 1.5), controlPoint1: .init(x: 14, y: 2.4), controlPoint2: .init(x: 15.5, y: 2.2))
            p.curve(to: .init(x: 12, y: 6.5), controlPoint1: .init(x: 16, y: 5), controlPoint2: .init(x: 14, y: 6.5))
            for (x,y) in [(11.1,6.5),(8.7,14.8)] { p.line(to: .init(x: x, y: y)) }
            p.curve(to: .init(x: 4, y: 15.8), controlPoint1: .init(x: 8.3, y: 16.5), controlPoint2: .init(x: 3.7, y: 17))
            for (x,y) in [(5.6,9.6),(9.4,7.6),(5.9,8.0),(6.3,6.5),(1,6.5)] { p.line(to: .init(x: x, y: y)) }
            p.close()
            NSColor.black.setFill()
            p.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()

    /// Fixed-width tabular speed string so menu bar icons to the left never jitter.
    private var fixedSpeedText: String {
        let down = appState.currentDownSpeed
        let up = appState.currentUpSpeed
        let showUp = down < 1024 && up >= 1024
        let bytes = Double(max(0, showUp ? up : down))
        let arrow = showUp ? "↑" : "↓"
        let figureSpace = "\u{2007}"
        let value: String
        if bytes < 1024 * 1024 {
            let kb = bytes / 1024.0
            value = kb >= 100 ? String(format: "%3.0fK", kb) : String(format: "%4.1fK", kb)
        } else if bytes < 1024 * 1024 * 1024 {
            let mb = bytes / (1024.0 * 1024.0)
            value = mb >= 100 ? String(format: "%3.0fM", mb) : String(format: "%4.1fM", mb)
        } else {
            let gb = bytes / (1024.0 * 1024.0 * 1024.0)
            value = String(format: "%4.1fG", gb)
        }
        let padded = value.replacingOccurrences(of: " ", with: figureSpace)
        return "\(arrow)\(padded)"
    }

    var body: some View {
        HStack(spacing: 4) {
            switch appState.connectionIndicator {
            case .error: Image(systemName: "exclamationmark.triangle.fill")
            case .connecting, .disconnecting: Image(systemName: "ellipsis.circle")
            case .connected, .disconnected:
                Image(nsImage: Self.mark)
                    .opacity(appState.connectionStatus.isConnected ? 1 : 0.5)
                    .accessibilityLabel(L10n.tr("Tizi，\(appState.connectionLabel)", "Tizi, \(appState.connectionLabel)"))
            }
            if appState.connectionStatus.isConnected && appState.settings.showSpeedInMenuBar {
                Text(fixedSpeedText)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
            }
        }
    }
}

private struct NodeScopeKey: FocusedValueKey {
    typealias Value = [ProxyNode]
}

extension FocusedValues {
    var nodeScope: [ProxyNode]? {
        get { self[NodeScopeKey.self] }
        set { self[NodeScopeKey.self] = newValue }
    }
}

private struct ProxyCommands: Commands {
    let appState: AppState
    @FocusedValue(\.nodeScope) private var scope
    @Environment(\.openWindow) private var openWindow

    private func showTab(_ tab: SidebarTab) {
        appState.selectedTabRaw = tab.rawValue
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(L10n.tr("设置…")) {
                showTab(.settings)
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .newItem) {}
        CommandMenu(L10n.tr("代理")) {
            Button(appState.connectionStatus.isConnected ? L10n.tr("断开连接") : L10n.tr("连接代理")) {
                appState.toggleConnection()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])

            Picker(L10n.tr("分流方式"), selection: Binding(
                get: { appState.activeRoutingMode },
                set: { appState.setRoutingMode($0) }
            )) {
                ForEach(RoutingMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .disabled(appState.connectionStatus.isConnecting)

            Toggle(L10n.tr("TUN 虚拟网卡"), isOn: Binding(
                get: { appState.settings.tunEnabled },
                set: { appState.setTunEnabled($0) }
            ))
            .disabled(appState.connectionStatus.isConnecting)

            Divider()

            Button(appState.isTestingAll ? L10n.tr("停止测速") : L10n.tr("批量测速")) {
                if appState.isTestingAll { appState.cancelLatencyTests() }
                else { appState.testAllLatencies(filteredNodes: scope) }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!appState.isTestingAll && (scope ?? appState.nodes).isEmpty)

            Button(L10n.tr("聚焦搜索")) {
                appState.requestSearchFocus()
            }
            .keyboardShortcut("f", modifiers: .command)

            Divider()

            Button(L10n.tr("从剪贴板导入节点")) {
                appState.importFromClipboard()
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])

            Button(L10n.tr("复制终端代理命令")) {
                appState.copyShellProxyCommand()
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])

            Divider()

            Button(L10n.tr("网络活动")) { showTab(.overview) }
                .keyboardShortcut("1", modifiers: .command)
            Button(L10n.tr("策略组")) { showTab(.nodes) }
                .keyboardShortcut("2", modifiers: .command)
            Button(L10n.tr("连接")) { showTab(.connections) }
                .keyboardShortcut("3", modifiers: .command)
            Button(L10n.tr("网络诊断")) { showTab(.diagnosis) }
            Button(L10n.tr("分流规则")) { showTab(.rules) }
            Button(L10n.tr("订阅")) { showTab(.subscriptions) }
                .keyboardShortcut("4", modifiers: .command)
            Button(L10n.tr("设置")) { showTab(.settings) }
                .keyboardShortcut("5", modifiers: .command)
        }
    }
}
