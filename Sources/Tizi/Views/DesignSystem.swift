import AppKit
import SwiftUI
import TiziCore

// MARK: - Apple Semantic Tokens & Motion

extension Color {
    static let tiziWindowBackground = Color(nsColor: .windowBackgroundColor)
    static let tiziCanvas = Color(nsColor: .underPageBackgroundColor)
    static let tiziCardBackground = Color(nsColor: .controlBackgroundColor)
    static let tiziTextBackground = Color(nsColor: .textBackgroundColor)
    static let tiziSeparator = Color(nsColor: .separatorColor)

    static let tiziAccent = adaptive(light: 0x075EB8, dark: 0x86BFFF)
    static let tiziError = adaptive(light: 0xB52821, dark: 0xFF948B)
    static let tiziConnected = adaptive(light: 0x116F4D, dark: 0x57DA9B)
    static let tiziTun = adaptive(light: 0x6B54BA, dark: 0xB8A3F5)
    static let tiziDownload = adaptive(light: 0x0964C7, dark: 0x69B2FF)
    static let tiziUpload = adaptive(light: 0x7749C1, dark: 0xBF9BFF)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

struct TiziLogo: View {
    private static let mark: NSImage? = AppResources
        .bundledResourceURL(
            named: "Tizi",
            withExtension: "svg",
            workspaceRelativePath: "Sources/Tizi/AppIcon.icon/Assets/Tizi.svg"
        )
        .flatMap(NSImage.init(contentsOf:))
    @Environment(\.colorScheme) private var scheme
    var size: CGFloat = 30

    var body: some View {
        Group {
            if let mark = Self.mark {
                Image(nsImage: mark)
                    .renderingMode(.original)
                    .resizable()
            } else if let appIcon = NSImage(named: NSImage.applicationIconName) {
                Image(nsImage: appIcon)
                    .renderingMode(.original)
                    .resizable()
            } else {
                Image(systemName: "network")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.tiziAccent)
            }
        }
        .frame(width: size, height: size)
        .brightness(scheme == .dark ? 0.12 : 0)
        .accessibilityHidden(true)
    }
}

enum TiziLayout {
    static let pageInset: CGFloat = 20
    static let sectionGap: CGFloat = 16
    static let compactGap: CGFloat = 12
    static let cardRadius: CGFloat = 20
    static let compactRadius: CGFloat = 16
    static let insetRadius: CGFloat = 12
    static let rowRadius: CGFloat = 8
    static let controlSize: CGFloat = 28
}

enum TiziMotion {
    static let micro: Animation = .easeOut(duration: 0.12)
    static let smooth: Animation = .easeInOut(duration: 0.20)
}

// MARK: - Dynamic Frosted Glass Environment & Backdrop

private struct TiziFrostedGlassKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var tiziFrostedGlass: Bool {
        get { self[TiziFrostedGlassKey.self] }
        set { self[TiziFrostedGlassKey.self] = newValue }
    }

    var tiziUsesGlass: Bool {
        tiziFrostedGlass && !accessibilityReduceTransparency && colorSchemeContrast == .standard
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = false
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        if view.material != material { view.material = material }
        if view.blendingMode != blendingMode { view.blendingMode = blendingMode }
        if view.state != state { view.state = state }
    }
}

/// Connection-reactive translucent glass wash + ambient light layer.
struct TiziAmbientGlassWash: View {
    let status: ConnectionStatus
    let isTunActive: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tiziUsesGlass) private var useGlass

    private var primaryAura: Color {
        switch status {
        case .connected:
            return isTunActive ? .tiziTun : .tiziConnected
        case .connecting, .disconnecting:
            return .orange
        case .error:
            return .red
        case .disconnected:
            return .tiziAccent
        }
    }

    private var secondaryAura: Color {
        switch status {
        case .connected:
            return isTunActive ? .tiziUpload : .tiziDownload
        case .connecting, .disconnecting:
            return .tiziAccent
        case .error:
            return .orange
        case .disconnected:
            return .tiziUpload
        }
    }

    var body: some View {
        ZStack {
            if useGlass {
                if #unavailable(macOS 15.0) {
                    VisualEffectBackdrop(
                        material: scheme == .dark ? .hudWindow : .underWindowBackground,
                        blendingMode: .behindWindow,
                        state: .active
                    )
                }

                Color.tiziCanvas.opacity(scheme == .dark ? 0.22 : 0.28)
                GeometryReader { geo in
                    let extent = max(geo.size.width, geo.size.height, 400)
                    RadialGradient(
                        colors: [primaryAura.opacity(scheme == .dark ? 0.14 : 0.085), primaryAura.opacity(0)],
                        center: .topTrailing,
                        startRadius: 20,
                        endRadius: extent * 0.72
                    )
                    RadialGradient(
                        colors: [secondaryAura.opacity(scheme == .dark ? 0.08 : 0.055), secondaryAura.opacity(0)],
                        center: .bottomLeading,
                        startRadius: 10,
                        endRadius: extent * 0.62
                    )
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.65), value: primaryAura)
            } else {
                Color.tiziCanvas
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Grouped content and floating controls

struct TiziCardSurface: ViewModifier {
    static let secondaryLabel = Color.primary.opacity(0.72)
    var compact = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.tiziUsesGlass) private var useGlass

    func body(content: Content) -> some View {
        let radius = compact ? TiziLayout.compactRadius : TiziLayout.cardRadius
        if #available(macOS 26.0, *), useGlass {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let highlight = Color.white.opacity(scheme == .dark ? 0.25 : 0.85)
            content
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [highlight, .clear, highlight],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
                }
                .glassEffect(.regular, in: shape)
        } else {
            content.tiziInsetGroup(cornerRadius: radius)
        }
    }
}

private struct InsetGroupSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    @Environment(\.tiziUsesGlass) private var useGlass
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let borderOpacity = tint == nil ? 0.12 : 0.24
        content.background {
            ZStack {
                if useGlass {
                    shape.fill(scheme == .dark ? .ultraThinMaterial : .thinMaterial)
                    shape.fill(Color.white.opacity(scheme == .dark ? 0.045 : 0.56))
                } else {
                    shape.fill(Color.tiziCardBackground)
                }
                if let tint {
                    shape.fill(tint.opacity(0.09))
                }
                shape.strokeBorder(
                    (tint ?? Color.primary).opacity(contrast == .increased ? 0.4 : borderOpacity),
                    lineWidth: contrast == .increased ? 1 : 0.5
                )
            }
        }
    }
}

private struct FloatingMaterialModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.tiziUsesGlass) private var useGlass
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), useGlass {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content.background {
                shape
                    .fill(useGlass ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color.tiziWindowBackground))
                    .overlay {
                        shape.strokeBorder(contrast == .increased ? Color.primary : .tiziSeparator, lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
            }
        }
    }
}

private struct SoftScrollEdgeModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

extension View {
    @ViewBuilder
    func tiziGlassContainer() -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) { self }
        } else {
            self
        }
    }

    func tiziInsetGroup(cornerRadius: CGFloat = TiziLayout.insetRadius, tint: Color? = nil) -> some View {
        modifier(InsetGroupSurfaceModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func tiziFloatingMaterial<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(FloatingMaterialModifier(shape: shape, interactive: interactive))
    }

    func tiziRowSelection(_ selected: Bool, tint: Color = .tiziAccent) -> some View {
        background {
            if selected {
                let shape = RoundedRectangle(cornerRadius: TiziLayout.rowRadius, style: .continuous)
                shape.fill(tint.opacity(0.13))
                shape.strokeBorder(tint.opacity(0.22), lineWidth: 0.5)
            }
        }
    }

    func tiziEditorSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: TiziLayout.rowRadius, style: .continuous)
        return background(Color.tiziTextBackground, in: shape)
            .overlay {
                shape.strokeBorder(Color.tiziSeparator, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    func tiziSoftScrollEdge() -> some View {
        modifier(SoftScrollEdgeModifier())
    }

    @ViewBuilder
    func numericRoll(reduceMotion: Bool) -> some View {
        if reduceMotion {
            self
        } else {
            self.contentTransition(.numericText())
        }
    }
}

/// Consistent high-contrast empty state across detail screens.
struct TiziEmptyStateView<Actions: View>: View {
    let title: String
    let symbol: String
    let description: String
    var symbolColor: Color = .tiziAccent
    @ViewBuilder let actions: () -> Actions
    @Environment(\.colorScheme) private var scheme

    init(
        _ title: String,
        systemImage symbol: String,
        description: String,
        symbolColor: Color = .tiziAccent,
        @ViewBuilder actions: @escaping () -> Actions
    ) {
        self.title = title
        self.symbol = symbol
        self.description = description
        self.symbolColor = symbolColor
        self.actions = actions
    }

    var body: some View {
        VStack(spacing: TiziLayout.sectionGap) {
            ZStack {
                RoundedRectangle(cornerRadius: TiziLayout.compactRadius, style: .continuous)
                    .fill(symbolColor.opacity(scheme == .dark ? 0.16 : 0.10))
                Image(systemName: symbol)
                    .font(.title.weight(.medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(symbolColor)
            }
            .frame(width: 54, height: 54)
            .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(description)
                    .font(.callout)
                    .foregroundStyle(TiziCardSurface.secondaryLabel)
                    .lineSpacing(3)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }

            HStack(spacing: TiziLayout.compactGap) {
                actions()
            }
        }
        .padding(24)
        .modifier(TiziCardSurface())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension TiziEmptyStateView where Actions == EmptyView {
    init(_ title: String, systemImage symbol: String, description: String, symbolColor: Color = .secondary) {
        self.init(title, systemImage: symbol, description: description, symbolColor: symbolColor) {
            EmptyView()
        }
    }
}

private struct FilterPillStyle: ViewModifier {
    let active: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let tint: Color = active ? .tiziAccent : .primary
        let borderOpacity = active ? 0.35 : 0.10
        content
            .font(.callout.weight(active ? .semibold : .regular))
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .frame(minHeight: TiziLayout.controlSize)
            .background {
                Capsule()
                    .fill(tint.opacity(active ? 0.12 : 0.05))
                    .overlay {
                        Capsule().strokeBorder(
                            tint.opacity(contrast == .increased ? 0.56 : borderOpacity),
                            lineWidth: active || contrast == .increased ? 1 : 0.5
                        )
                    }
            }
            .contentShape(Capsule())
    }
}

struct TiziMenuPillLabel: View {
    let title: String
    var symbol: String? = nil
    var active: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.medium))
            }
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.up.chevron.down")
                .font(.subheadline.weight(.medium))
                .accessibilityHidden(true)
        }
        .modifier(FilterPillStyle(active: active))
        .help(title)
    }
}

// MARK: - Region Formatting

enum RegionFormatter {
    static func nodeLabel(_ node: ProxyNode, hidden: Bool) -> (flag: String?, title: String) {
        let title = node.title(hidden: hidden)
        guard let flag = node.regionFlag else { return (nil, title) }
        if title.hasPrefix(flag), let name = String(title.dropFirst()).nonEmpty {
            return (flag, name)
        }
        return (title.contains(flag) ? nil : flag, title)
    }

    static func label(for flag: String) -> String {
        let letters = flag.unicodeScalars.filter { (0x1F1E6...0x1F1FF).contains($0.value) }
        let code = String(letters.compactMap { UnicodeScalar($0.value - 0x1F1E6 + 65) }.map(Character.init))
        let name = L10n.currentLocale.localizedString(forRegionCode: code) ?? code
        return "\(flag.withDisplayFlags) \(name)"
    }
}

struct SettingsIconBadge: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Native Status Indicators & Badges

struct StatusDot: View {
    let status: ConnectionStatus
    var isTunActive: Bool = false
    var size: CGFloat = 7.5

    private var color: Color {
        switch status {
        case .connected: return isTunActive ? .tiziTun : .tiziConnected
        case .connecting, .disconnecting: return .orange
        case .error: return .red
        case .disconnected: return Color.secondary.opacity(0.45)
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct StatusBadgePill: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .secondary
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
            }
            Text(text)
                .font(.subheadline.weight(.medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(tint.opacity(colorScheme == .dark ? 0.20 : 0.11), in: Capsule())
    }
}

struct TunBadge: View {
    var body: some View {
        StatusBadgePill(text: "TUN", tint: .tiziTun)
            .accessibilityLabel(L10n.tr("TUN 虚拟网卡已启用"))
    }
}

struct ProtocolBadge: View {
    let text: String

    var body: some View {
        StatusBadgePill(text: text)
    }
}

struct RoutingModePicker: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Picker(L10n.tr("分流方式"), selection: Binding(
            get: { appState.activeRoutingMode },
            set: { appState.setRoutingMode($0) }
        )) {
            ForEach(RoutingMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .disabled(appState.connectionStatus.isConnecting)
        .help(appState.activeRoutingMode.subtitle)
    }
}

struct ConnectionButton: View {
    enum Placement { case toolbar, overview, menu }

    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tiziUsesGlass) private var useGlass
    let placement: Placement

    var body: some View {
        let inMenu = placement == .menu
        let status = appState.connectionStatus
        let action = status.isConnected ? L10n.tr("断开连接") : L10n.tr("连接代理")
        let button = Button { appState.toggleConnection() } label: {
            HStack(spacing: 6) {
                if status.isConnecting {
                    ProgressView().controlSize(.mini)
                } else if status.isConnected && placement == .toolbar {
                    StatusDot(status: appState.connectionIndicator, isTunActive: appState.isTunActive)
                } else {
                    Image(systemName: "power").fontWeight(.semibold)
                }
                Text(status.isConnecting ? status.label : action)
            }
            .font(.body.weight(.medium))
            .frame(minWidth: inMenu ? 72 : nil)
        }
        Group {
            if !status.isConnected && !status.isConnecting {
                if #available(macOS 26.0, *), useGlass {
                    button.buttonStyle(.glassProminent)
                } else {
                    button.buttonStyle(.borderedProminent)
                }
            } else if inMenu {
                button.buttonStyle(.bordered)
            } else {
                button
            }
        }
        .disabled(status.isConnecting || (!inMenu && appState.selectedNode == nil && !status.isConnected))
        .animation(reduceMotion ? nil : TiziMotion.micro, value: status.isConnecting)
        .accessibilityLabel(status.isConnected ? L10n.tr("断开代理连接") : L10n.tr("连接代理"))
        .accessibilityValue(appState.connectionLabel)
        .help("\(action)  ⇧⌘P")
    }
}

// MARK: - Shared Native Interactive Styles

struct HoverHighlightButtonStyle: ButtonStyle {
    var radius: CGFloat = TiziLayout.rowRadius
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .contentShape(shape)
            .background {
                let opacity = configuration.isPressed ? 0.14 : (hovering ? 0.07 : 0)
                shape.fill(Color.primary.opacity(isEnabled ? opacity : 0))
                if contrast == .increased && hovering && isEnabled {
                    shape.strokeBorder(Color.primary, lineWidth: 1)
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : TiziMotion.micro, value: hovering)
    }
}

struct ScopeToggleButton: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
            }
            .modifier(FilterPillStyle(active: selected))
            .fixedSize()
        }
        .buttonStyle(HoverHighlightButtonStyle(radius: TiziLayout.controlSize / 2))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct RowDisclosureStyle: DisclosureGroupStyle {
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : TiziMotion.smooth) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    configuration.label
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: height)
            }
            .buttonStyle(HoverHighlightButtonStyle())
            .accessibilityValue(configuration.isExpanded ? L10n.tr("已展开") : L10n.tr("已折叠"))
            if configuration.isExpanded {
                configuration.content
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Shared Proxy Controls

struct ProxyMoreMenu: View {
    @Environment(AppState.self) private var appState
    var showQuit = false

    var body: some View {
        Menu {
            Picker(L10n.tr("分流方式"), selection: Binding(
                get: { appState.activeRoutingMode },
                set: { appState.setRoutingMode($0) }
            )) {
                ForEach(RoutingMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.inline)
            .disabled(appState.connectionStatus.isConnecting)

            Divider()

            Toggle(L10n.tr("TUN 虚拟网卡"), isOn: Binding(
                get: { appState.settings.tunEnabled },
                set: { appState.setTunEnabled($0) }
            ))
            .disabled(appState.connectionStatus.isConnecting)

            Toggle(L10n.tr("隐私模式"), isOn: Binding(
                get: { appState.settings.hideServerAddress },
                set: {
                    appState.settings.hideServerAddress = $0
                    appState.saveSettings()
                }
            ))

            Divider()

            Button(L10n.tr("复制终端代理命令")) { appState.copyShellProxyCommand() }
            Button(L10n.tr("复制本地端口 \(String(appState.activeMixedPort))", "Copy Local Port \(String(appState.activeMixedPort))")) {
                appState.copyToClipboard(String(appState.activeMixedPort), toastText: L10n.tr("已复制本地端口"))
            }

            if showQuit {
                Divider()
                Button(L10n.tr("退出 Tizi")) { NSApp.terminate(nil) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: TiziLayout.controlSize, height: TiziLayout.controlSize)
                .background(Color.primary.opacity(0.055), in: Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.tr("更多操作"))
        .help(L10n.tr("分流方式、TUN 开关、终端命令与隐私模式"))
    }
}

struct AutomaticNodeRow: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let enabled = appState.settings.autoSelectEnabled
        HStack(spacing: 10) {
            SettingsIconBadge(
                symbol: "sparkles",
                color: enabled ? .tiziAccent : .gray,
                size: 28
            )
            .opacity(enabled ? 1 : 0.65)

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("自动选择"))
                    .font(.body.weight(.medium))
                Text(enabled ? L10n.tr("按延迟和稳定性选取节点") : L10n.tr("固定使用所选节点"))
                    .font(.subheadline)
                    .foregroundStyle(TiziCardSurface.secondaryLabel)
            }

            Spacer(minLength: 0)

            if appState.availableRegions.count >= 2 {
                Menu {
                    Picker(L10n.tr("自动选择地区"), selection: Binding(
                        get: { appState.settings.autoSelectRegion },
                        set: { appState.setAutoRegion($0) }
                    )) {
                        Text(L10n.tr("全部地区")).tag(String?.none)
                        ForEach(appState.availableRegions, id: \.self) { flag in
                            Text(RegionFormatter.label(for: flag)).tag(Optional(flag))
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    TiziMenuPillLabel(
                        title: appState.settings.autoSelectRegion.map(RegionFormatter.label(for:)) ?? L10n.tr("全部地区"),
                        active: enabled && appState.settings.autoSelectRegion != nil
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(!enabled || appState.connectionStatus.isConnecting)
                .accessibilityLabel(L10n.tr("自动选择地区"))
                .help(enabled ? L10n.tr("指定自动选路的优先地区") : L10n.tr("开启自动选择后可指定优先地区"))
            } else if let region = appState.settings.autoSelectRegion {
                Text(region.withDisplayFlags)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .opacity(enabled ? 1 : 0.5)
            }

            Toggle("", isOn: Binding(get: { appState.settings.autoSelectEnabled }, set: { appState.setAutoSelectEnabled($0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(appState.connectionStatus.isConnecting)
                .accessibilityLabel(L10n.tr("自动选择节点"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .help(enabled ? L10n.tr("关闭后固定当前节点") : L10n.tr("按延迟和稳定性自动选择节点，手动选节点后停止自动切换"))
    }
}

struct NodeShortcut: View {
    @Environment(AppState.self) private var appState
    let node: ProxyNode
    var onPick: (() -> Void)?

    var body: some View {
        let selected = appState.selectedNode?.id == node.id
        let label = RegionFormatter.nodeLabel(node, hidden: appState.settings.hideServerAddress)
        Button {
            appState.selectNode(node)
            onPick?()
        } label: {
            HStack(spacing: 8) {
                if let flag = label.flag {
                    Text(flag)
                        .font(.system(size: 15))
                        .frame(width: 22)
                } else if node.regionFlag == nil {
                    Image(systemName: "globe")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                }

                Text(label.title)
                    .font(.body.weight(selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(appState.nodeTitle(node))

                Spacer(minLength: 4)

                LatencyPill(node: node, isTesting: appState.testingNodeIds.contains(node.id))

                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.tiziAccent)
                    .opacity(selected ? 1 : 0)
                    .frame(width: 22)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .tiziRowSelection(selected)
        }
        .buttonStyle(HoverHighlightButtonStyle())
        .disabled(appState.connectionStatus.isConnecting)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Calibrated Latency Indicator (Two Laser-Aligned Columns)

struct LatencyPill: View {
    let node: ProxyNode
    let isTesting: Bool
    var onTap: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var calibratedColor: Color {
        guard let ms = node.latencyMs else { return .secondary }
        if ms < 0 { return .red }
        if ms < 180 { return .green }
        if ms < 320 { return .orange }
        return .red
    }

    private var signalBars: Double {
        guard let ms = node.latencyMs, ms >= 0 else { return 0 }
        if ms < 100 { return 1.0 }
        if ms < 180 { return 0.72 }
        if ms < 320 { return 0.48 }
        return 0.25
    }

    private var content: some View {
        Group {
            if isTesting {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 58, alignment: .trailing)
            } else if let ms = node.latencyMs {
                if ms < 0 {
                    StatusBadgePill(text: L10n.tr("超时"), tint: .tiziError)
                        .fixedSize()
                        .frame(minWidth: 58, alignment: .trailing)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "cellularbars", variableValue: signalBars)
                            .font(.subheadline)
                            .foregroundStyle(calibratedColor)
                            .frame(width: 14, alignment: .center)
                        Text("\(ms) ms")
                            .foregroundStyle(TiziCardSurface.secondaryLabel)
                            .numericRoll(reduceMotion: reduceMotion)
                            .frame(minWidth: 40, alignment: .trailing)
                    }
                }
            } else {
                Text(onTap == nil ? "—" : L10n.tr("测速"))
                    .foregroundStyle(onTap == nil ? Color.secondary : Color.tiziAccent)
                    .frame(width: 58, alignment: .trailing)
            }
        }
        .font(.callout.monospacedDigit())
        .fixedSize()
        .animation(reduceMotion ? nil : TiziMotion.micro, value: node.latencyMs)
    }

    var body: some View {
        if let onTap {
            Button(action: onTap) {
                content
                    .padding(.horizontal, 6)
                    .frame(minWidth: 74, minHeight: TiziLayout.controlSize)
            }
            .buttonStyle(HoverHighlightButtonStyle())
            .disabled(isTesting)
            .accessibilityHint(L10n.tr("重新测试延迟"))
            .help(node.lastTestedAt.map {
                let time = Formatters.dateTime($0, date: .abbreviated, time: .standard)
                return L10n.tr("HTTPS 延迟 · \(time) · 点击重测", "HTTPS latency · \(time) · Click to retest")
            } ?? L10n.tr("点击测速"))
        } else {
            content
        }
    }
}

// MARK: - Instrument-Grade Activity Monitor Traffic Sparkline

struct TrafficSparklineView: View, Equatable {
    let samples: [TrafficSample]
    var height: CGFloat?
    var inspectedIndex: Int? = nil
    var compact = false
    var duration: TimeInterval?
    var downloadOnly = false
    var showsCursor = true

    private static func computePeak(_ samples: [TrafficSample], compact: Bool) -> Int64 {
        let floor: Int64 = compact ? 1 : 16 * 1024
        var peak = floor
        for sample in samples {
            let v = max(sample.downBytesPerSec, sample.upBytesPerSec)
            if v > peak { peak = v }
        }
        return peak
    }

    static func downsamplePreservingPeaks(_ samples: [TrafficSample], maxPoints: Int) -> [TrafficSample] {
        guard samples.count > maxPoints, maxPoints >= 4 else { return samples }
        var result: [TrafficSample] = []
        result.reserveCapacity(maxPoints)
        result.append(samples[0])
        let innerSlots = maxPoints - 2
        let innerCount = samples.count - 2
        let bucketSize = Double(innerCount) / Double(innerSlots)
        for slot in 0..<innerSlots {
            let start = 1 + Int(Double(slot) * bucketSize)
            let end = min(samples.count - 1, max(start + 1, 1 + Int(Double(slot + 1) * bucketSize)))
            var maxUp: Int64 = 0
            var maxDown: Int64 = 0
            var mid = start
            var bestScore: Int64 = -1
            for i in start..<end {
                let s = samples[i]
                if s.upBytesPerSec > maxUp { maxUp = s.upBytesPerSec }
                if s.downBytesPerSec > maxDown { maxDown = s.downBytesPerSec }
                let score = max(s.downBytesPerSec, s.upBytesPerSec)
                if score >= bestScore {
                    bestScore = score
                    mid = i
                }
            }
            result.append(TrafficSample(
                id: samples[mid].id,
                timestamp: samples[mid].timestamp,
                upBytesPerSec: maxUp,
                downBytesPerSec: maxDown
            ))
        }
        result.append(samples[samples.count - 1])
        return result
    }

    var body: some View {
        let peak = Self.computePeak(samples, compact: compact)
        let inspectedSample = (showsCursor ? inspectedIndex : nil).flatMap { idx in
            idx < samples.count ? samples[idx] : nil
        }

        Canvas { context, size in
            let insetX: CGFloat = compact ? 3 : 4
            let top: CGFloat = compact ? 4 : 6
            let bottom = size.height - (compact ? 4 : 6)
            let right = size.width - insetX
            let maxBuckets = max(120, Int(size.width / 2))
            let plotted = Self.downsamplePreservingPeaks(samples, maxPoints: maxBuckets)
            let endTimestamp = samples.last?.timestamp
            let step = (right - insetX) / CGFloat(max(1, plotted.count - 1))

            func xForSample(_ sample: TrafficSample, index: Int, count: Int) -> CGFloat {
                if let duration, let end = endTimestamp {
                    return right - (right - insetX) * end.timeIntervalSince(sample.timestamp) / duration
                }
                return count == 1 ? right : insetX + CGFloat(index) * (right - insetX) / CGFloat(max(1, count - 1))
            }
            func x(_ index: Int) -> CGFloat {
                if let duration, let end = endTimestamp {
                    return right - (right - insetX) * end.timeIntervalSince(plotted[index].timestamp) / duration
                }
                return plotted.count == 1 ? right : insetX + CGFloat(index) * step
            }
            func y(_ value: Int64) -> CGFloat {
                bottom - CGFloat(value) / CGFloat(peak) * (bottom - top)
            }

            if !compact {
                var grid = Path()
                for row in 0...2 {
                    if samples.isEmpty && row == 1 { continue }
                    let offset = bottom - (bottom - top) * CGFloat(row) / 2
                    grid.move(to: CGPoint(x: insetX, y: offset))
                    grid.addLine(to: CGPoint(x: right, y: offset))
                }
                context.stroke(
                    grid,
                    with: .color(Color.primary.opacity(samples.isEmpty ? 0.08 : 0.13)),
                    style: StrokeStyle(lineWidth: 0.5, dash: [2.5, 3.5])
                )
            }

            guard !plotted.isEmpty else { return }

            if let inspected = inspectedSample, let idx = inspectedIndex {
                let cursorX = xForSample(inspected, index: idx, count: samples.count)
                var cursor = Path()
                cursor.move(to: CGPoint(x: cursorX, y: top))
                cursor.addLine(to: CGPoint(x: cursorX, y: bottom))
                context.stroke(cursor, with: .color(Color.primary.opacity(0.26)), lineWidth: 1)
            }

            func draw(_ field: KeyPath<TrafficSample, Int64>, color: Color, width: CGFloat, showCompactTip: Bool) {
                let points = plotted.enumerated().map { index, sample in
                    CGPoint(x: x(index), y: y(sample[keyPath: field]))
                }
                func tangent(_ i: Int) -> CGFloat {
                    let left = points[i].y - points[max(0, i - 1)].y
                    let right = points[min(points.count - 1, i + 1)].y - points[i].y
                    return left * right > 0 ? 2 * left * right / (left + right) : 0
                }
                var line = Path()
                line.move(to: points[0])
                for i in 1..<points.count {
                    let a = points[i - 1]
                    let b = points[i]
                    let dx = b.x - a.x
                    line.addCurve(
                        to: b,
                        control1: CGPoint(x: a.x + dx / 3, y: a.y + tangent(i - 1) / 3),
                        control2: CGPoint(x: b.x - dx / 3, y: b.y - tangent(i) / 3)
                    )
                }

                var area = line
                area.addLine(to: CGPoint(x: right, y: bottom))
                area.addLine(to: CGPoint(x: x(0), y: bottom))
                area.closeSubpath()
                context.fill(
                    area,
                    with: .linearGradient(
                        Gradient(stops: [
                            .init(color: color.opacity(0.20), location: 0.0),
                            .init(color: color.opacity(compact ? 0.05 : 0.06), location: 0.65),
                            .init(color: color.opacity(0.0), location: 1.0)
                        ]),
                        startPoint: CGPoint(x: 0, y: top),
                        endPoint: CGPoint(x: 0, y: bottom)
                    )
                )

                context.stroke(
                    line,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                )

                if compact {
                    if showCompactTip, let last = points.last {
                        let dot = CGRect(origin: last, size: .zero)
                        context.fill(Path(ellipseIn: dot.insetBy(dx: -3.5, dy: -3.5)), with: .color(color.opacity(0.24)))
                        context.fill(Path(ellipseIn: dot.insetBy(dx: -1.8, dy: -1.8)), with: .color(color))
                    }
                    return
                }

                guard showsCursor else { return }
                let pt: CGPoint?
                if let inspected = inspectedSample, let idx = inspectedIndex {
                    pt = CGPoint(x: xForSample(inspected, index: idx, count: samples.count), y: y(inspected[keyPath: field]))
                } else {
                    pt = points.last
                }
                if let pt {
                    let dot = CGRect(origin: pt, size: .zero)
                    context.fill(Path(ellipseIn: dot.insetBy(dx: -5.5, dy: -5.5)), with: .color(color.opacity(0.18)))
                    context.fill(Path(ellipseIn: dot.insetBy(dx: -3.8, dy: -3.8)), with: .color(Color.tiziCardBackground))
                    context.fill(Path(ellipseIn: dot.insetBy(dx: -2.4, dy: -2.4)), with: .color(color))
                }
            }

            draw(\.downBytesPerSec, color: .tiziDownload, width: compact ? 1.35 : 1.75, showCompactTip: true)
            if !downloadOnly {
                draw(\.upBytesPerSec, color: .tiziUpload, width: compact ? 1.1 : 1.6, showCompactTip: false)
            }
        }
        .frame(height: height)
        .mask {
            if compact {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.14),
                        .init(color: .black, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            } else {
                Rectangle()
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Pending Changes Banner

struct PendingChangesBanner: View {
    @Environment(AppState.self) private var appState

    private var summary: String {
        if let pending = appState.pendingNodeName {
            return L10n.tr("待切换到 \(pending)，重连后生效", "Switching to \(pending) — reconnect to apply")
        }
        return L10n.tr("配置已更改，重连后生效")
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.badge.exclamationmark")
                .font(.body.weight(.medium))
                .foregroundStyle(.orange)
            Text(summary)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button(L10n.tr("立即重连")) {
                appState.applyPendingChanges()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help(L10n.tr("重连并应用更改，当前网络连接会短暂中断"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .tiziInsetGroup(tint: .orange)
    }
}

// MARK: - Native Floating Toast Banner

struct ToastBannerView: View {
    let toast: ToastMessage

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(toast.isError ? Color.red : Color.green)
            Text(toast.text)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .tiziFloatingMaterial(in: Capsule())
        .allowsHitTesting(false)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
