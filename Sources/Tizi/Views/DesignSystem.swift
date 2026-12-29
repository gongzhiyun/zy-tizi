import AppKit
import SwiftUI
import TiziCore

// MARK: - Apple Semantic Tokens & Motion

extension Color {
    static let tiziWindowBackground = Color(nsColor: .windowBackgroundColor)
    static let tiziCardBackground = Color(nsColor: .controlBackgroundColor)
    static let tiziTextBackground = Color(nsColor: .textBackgroundColor)
    static let tiziSeparator = Color(nsColor: .separatorColor)

    static let tiziControl = Color(red: 0.26, green: 0.35, blue: 0.75)
    static let tiziAccent = adaptive(light: 0x096ACE, dark: 0x77B6FF)
    static let tiziConnected = adaptive(light: 0x17845A, dark: 0x57DA9B)
    static let tiziTun = adaptive(light: 0x6B54BA, dark: 0xB8A3F5)
    static let tiziDownload = adaptive(light: 0x0973E6, dark: 0x51A6FF)
    static let tiziUpload = adaptive(light: 0x8051CC, dark: 0xB58AFF)
    static let tiziCanvas = adaptive(light: 0xF5F6F8, dark: 0x1C1D20)
    static let tiziSurface = adaptive(light: 0xFFFFFF, dark: 0x292A2E)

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

enum TiziMotion {
    static let micro: Animation = .easeOut(duration: 0.12)
    static let smooth: Animation = .snappy(duration: 0.24)
    /// Critically damped Apple fluid spring — responsive, interruptible, zero jitter.
    static let fluid: Animation = .spring(duration: 0.28, bounce: 0.0)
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
    let frostedGlass: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var useGlass: Bool { frostedGlass && !reduceTransparency }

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

                // Subtle adaptive glass veil keeps contrast legible over bright or busy wallpapers.
                Color.tiziCanvas.opacity(scheme == .dark ? 0.22 : 0.28)

                // Soft connection-reactive ambient refraction glow.
                GeometryReader { geo in
                    let w = max(geo.size.width, 400)
                    let h = max(geo.size.height, 400)
                    ZStack {
                        RadialGradient(
                            colors: [
                                primaryAura.opacity(scheme == .dark ? 0.14 : 0.085),
                                primaryAura.opacity(0)
                            ],
                            center: .topTrailing,
                            startRadius: 20,
                            endRadius: max(w, h) * 0.72
                        )
                        RadialGradient(
                            colors: [
                                secondaryAura.opacity(scheme == .dark ? 0.08 : 0.055),
                                secondaryAura.opacity(0)
                            ],
                            center: .bottomLeading,
                            startRadius: 10,
                            endRadius: max(w, h) * 0.62
                        )
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.65), value: status)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.65), value: isTunActive)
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

private struct InsetGroupSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat
    var tint: Color?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tiziFrostedGlass) private var frostedGlass

    private var useGlass: Bool { frostedGlass && !reduceTransparency }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content.background {
            if useGlass {
                ZStack {
                    shape.fill(scheme == .dark ? .ultraThinMaterial : .thinMaterial)
                    shape.fill(
                        scheme == .dark
                            ? Color.white.opacity(0.045)
                            : Color.white.opacity(0.56)
                    )
                    if let tint {
                        shape.fill(tint.opacity(scheme == .dark ? 0.14 : 0.08))
                    }
                }
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder((tint ?? Color.primary).opacity(0.36), lineWidth: 1)
                    } else {
                        shape.strokeBorder(
                            LinearGradient(
                                stops: scheme == .dark
                                    ? [
                                        .init(color: (tint ?? Color.white).opacity(tint == nil ? 0.20 : 0.34), location: 0.0),
                                        .init(color: Color.white.opacity(0.07), location: 0.45),
                                        .init(color: Color.white.opacity(0.03), location: 1.0)
                                    ]
                                    : [
                                        .init(color: Color.white.opacity(0.92), location: 0.0),
                                        .init(color: (tint ?? Color.black).opacity(tint == nil ? 0.07 : 0.16), location: 1.0)
                                    ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                    }
                }
                .shadow(
                    color: Color.black.opacity(scheme == .dark ? 0.12 : 0.04),
                    radius: 8,
                    y: 2
                )
            } else {
                shape.fill(Color.tiziSurface)
                    .overlay {
                        if let tint { shape.fill(tint.opacity(scheme == .dark ? 0.13 : 0.07)) }
                    }
                    .overlay {
                        shape.strokeBorder(
                            (tint ?? Color.primary).opacity(contrast == .increased ? 0.32 : 0.085),
                            lineWidth: contrast == .increased ? 1 : 0.5
                        )
                    }
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.10 : 0.035), radius: 5, y: 2)
            }
        }
    }
}

private struct FloatingMaterialModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive: Bool = false
    var tint: Color? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tiziFrostedGlass) private var frostedGlass

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency || !frostedGlass {
            content
                .background {
                    shape
                        .fill(Color.tiziWindowBackground)
                        .overlay {
                            if let tint { shape.fill(tint.opacity(0.10)) }
                        }
                        .overlay {
                            shape.strokeBorder(Color.tiziSeparator, lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.12), radius: 10, y: 4)
                }
        } else if #available(macOS 26.0, *) {
            let base = tint.map { Glass.regular.tint($0) } ?? Glass.regular
            let styled = interactive ? base.interactive() : base
            content
                .glassEffect(styled, in: shape)
        } else {
            content
                .background {
                    shape
                        .fill(.regularMaterial)
                        .overlay {
                            if let tint { shape.fill(tint.opacity(0.10)) }
                        }
                        .overlay {
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: colorScheme == .dark
                                        ? [Color.white.opacity(0.22), Color.white.opacity(0.06)]
                                        : [Color.white.opacity(0.85), Color.black.opacity(0.08)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                        }
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.12), radius: 12, y: 5)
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
    func tiziInsetGroup(cornerRadius: CGFloat = 16, tint: Color? = nil) -> some View {
        modifier(InsetGroupSurfaceModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func tiziFloatingMaterial<S: InsettableShape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(FloatingMaterialModifier(shape: shape, interactive: interactive, tint: tint))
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
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(symbolColor.opacity(scheme == .dark ? 0.16 : 0.10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(symbolColor.opacity(scheme == .dark ? 0.24 : 0.15), lineWidth: 0.75)
                    }
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .medium))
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
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }

            HStack(spacing: 10) {
                actions()
            }
            .padding(.top, 2)
        }
        .padding(24)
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

/// Unified pill label for compact filter / sort menus so chevrons sit tightly next to titles.
struct TiziMenuPillLabel: View {
    let title: String
    var symbol: String? = nil
    var active: Bool = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
            }
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(active ? Color.tiziAccent.opacity(0.85) : Color.secondary)
        }
        .foregroundStyle(active ? Color.tiziAccent : Color.primary)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background {
            Capsule()
                .fill(active ? Color.tiziAccent.opacity(scheme == .dark ? 0.18 : 0.11) : Color.primary.opacity(scheme == .dark ? 0.08 : 0.055))
                .overlay {
                    Capsule()
                        .strokeBorder(
                            active ? Color.tiziAccent.opacity(0.32) : Color.primary.opacity(scheme == .dark ? 0.11 : 0.08),
                            lineWidth: 0.5
                        )
                }
        }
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
        HStack(spacing: 3) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(tint.opacity(colorScheme == .dark ? 0.20 : 0.11), in: Capsule())
    }
}

struct TunBadge: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text("TUN")
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.3)
            .foregroundStyle(Color.tiziTun)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.tiziTun.opacity(colorScheme == .dark ? 0.28 : 0.12), in: Capsule())
            .accessibilityLabel(L10n.tr("TUN 虚拟网卡已启用"))
    }
}

struct ProtocolBadge: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: Capsule())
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
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var compact = false

    var body: some View {
        let status = appState.connectionStatus
        let action = status.isConnected ? L10n.tr("断开连接") : L10n.tr("连接代理")
        Button { appState.toggleConnection() } label: {
            HStack(spacing: 6) {
                if status.isConnecting {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "power")
                        .fontWeight(.semibold)
                }
                Text(status.isConnecting ? status.label : action)
                    .fontWeight(.semibold)
            }
            .frame(minWidth: compact ? 72 : 98)
        }
        .controlSize(compact ? .regular : .large)
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(status.isConnected ? Color(red: 0.25, green: 0.31, blue: 0.43) : .tiziControl)
        .foregroundStyle(.white)
        .disabled(status.isConnecting)
        .animation(reduceMotion ? nil : TiziMotion.micro, value: status.isConnecting)
        .accessibilityLabel(status.isConnected ? L10n.tr("断开代理连接") : L10n.tr("连接代理"))
        .accessibilityValue(appState.connectionLabel)
        .help("\(action)  ⇧⌘P")
    }
}

// MARK: - Shared Native Interactive Styles

struct HoverHighlightButtonStyle: ButtonStyle {
    var radius: CGFloat = 7
    var tint: Color = .primary
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .contentShape(shape)
            .background {
                shape.fill(
                    tint.opacity(
                        configuration.isPressed ? 0.12 : (hovering && isEnabled ? 0.065 : 0)
                    )
                )
            }
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : TiziMotion.micro, value: hovering)
    }
}

struct ScopeToggleButton: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? Color.tiziAccent : Color.primary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background {
                Capsule()
                    .fill(selected ? Color.tiziAccent.opacity(scheme == .dark ? 0.18 : 0.11) : Color.primary.opacity(scheme == .dark ? 0.08 : 0.055))
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                selected ? Color.tiziAccent.opacity(0.32) : Color.primary.opacity(scheme == .dark ? 0.11 : 0.08),
                                lineWidth: 0.5
                            )
                    }
            }
            .fixedSize()
        }
        .buttonStyle(.plain)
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
                withAnimation(reduceMotion ? nil : TiziMotion.fluid) {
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
                .frame(height: height)
            }
            .buttonStyle(HoverHighlightButtonStyle(radius: 7))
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
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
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
                    .font(.system(size: 13, weight: .medium))
                Text(enabled ? L10n.tr("按延迟和稳定性选取节点") : L10n.tr("固定使用所选节点"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                .opacity(enabled ? 1 : 0.45)
                .disabled(!enabled || appState.connectionStatus.isConnecting)
                .accessibilityLabel(L10n.tr("自动选择地区"))
                .help(enabled ? L10n.tr("指定自动选路的优先地区") : L10n.tr("开启自动选择后可指定优先地区"))
            } else if let region = appState.settings.autoSelectRegion {
                Text(region.withDisplayFlags)
                    .font(.caption)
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
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                }

                Text(label.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(appState.nodeTitle(node))

                Spacer(minLength: 4)

                LatencyPill(node: node, isTesting: appState.testingNodeIds.contains(node.id))

                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.tiziAccent)
                    .opacity(selected ? 1 : 0)
                    .frame(width: 22)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.tiziAccent.opacity(0.11))
                }
            }
        }
        .buttonStyle(HoverHighlightButtonStyle(radius: 8))
        .disabled(appState.connectionStatus.isConnecting)
    }
}

// MARK: - Calibrated Latency Indicator (Two Laser-Aligned Columns)

struct LatencyPill: View {
    let node: ProxyNode
    let isTesting: Bool
    var onTap: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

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
                    Text(L10n.tr("超时"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.red.opacity(colorScheme == .dark ? 0.20 : 0.10), in: Capsule())
                        .frame(width: 58, alignment: .trailing)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "cellularbars", variableValue: signalBars)
                            .font(.system(size: 10))
                            .foregroundStyle(calibratedColor)
                            .frame(width: 14, alignment: .center)
                        Text("\(ms) ms")
                            .foregroundStyle(.secondary)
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
        .font(.system(size: 12).monospacedDigit())
        .fixedSize()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: node.latencyMs)
    }

    var body: some View {
        if let onTap {
            Button(action: onTap) {
                content
                    .padding(.horizontal, 6)
                    .frame(minWidth: 74, minHeight: 24)
            }
            .buttonStyle(HoverHighlightButtonStyle(radius: 6))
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
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.orange)
            Text(summary)
                .font(.system(size: 12.5))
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
        .tiziInsetGroup(cornerRadius: 10, tint: .orange)
    }
}

// MARK: - Native Floating Toast Banner

struct ToastBannerView: View {
    let toast: ToastMessage

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(toast.isError ? Color.red : Color.green)
            Text(toast.text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .tiziFloatingMaterial(in: Capsule())
        .allowsHitTesting(false)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
