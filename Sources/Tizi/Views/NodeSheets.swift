import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import TiziCore

struct ImportLinksSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var inputText = ""
    @State private var previewCount = 0
    @State private var previewSubscriptionCount = 0
    let onImport: (String) -> Void

    private var hasValidInput: Bool {
        previewCount > 0 || previewSubscriptionCount > 0
    }

    private var previewStatusText: String {
        if previewCount > 0 && previewSubscriptionCount > 0 {
            return L10n.tr(
                "识别到 \(previewCount) 个节点与 \(previewSubscriptionCount) 个订阅链接",
                "Detected \(previewCount) \(previewCount == 1 ? "node" : "nodes") and \(previewSubscriptionCount) \(previewSubscriptionCount == 1 ? "subscription" : "subscriptions")"
            )
        }
        if previewSubscriptionCount > 0 {
            return L10n.tr(
                "识别到 \(previewSubscriptionCount) 个订阅链接，将自动添加并拉取节点",
                "Detected \(previewSubscriptionCount) \(previewSubscriptionCount == 1 ? "subscription URL" : "subscription URLs") — will add and fetch automatically"
            )
        }
        if previewCount > 0 {
            return L10n.tr(
                "识别到 \(previewCount) 个有效节点",
                "Detected \(previewCount) valid \(previewCount == 1 ? "node" : "nodes")"
            )
        }
        return L10n.tr("未识别到有效链接、订阅地址或配置")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("粘贴分享链接、订阅或配置导入"))
                    .font(.title3.weight(.semibold))
                Text(L10n.tr("支持 HTTP/HTTPS 订阅链接、WireGuard（.conf / wireguard://）、vless://、vmess://、trojan://、ss://、hysteria2://、tuic://、Clash YAML 及 Base64"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TextEditor(text: $inputText)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 180)
                .background(Color.tiziTextBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.tiziSeparator.opacity(0.8), lineWidth: 0.5)
                }

            HStack {
                if !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: hasValidInput ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(hasValidInput ? Color.green : Color.orange)
                        Text(previewStatusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(L10n.tr("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(previewCount == 0 && previewSubscriptionCount > 0 ? L10n.tr("添加并拉取") : L10n.tr("导入")) {
                    onImport(inputText)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!hasValidInput)
            }
        }
        .padding(20)
        .frame(width: 480)
        .task(id: inputText) {
            let snapshot = inputText
            guard !snapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                previewCount = 0
                previewSubscriptionCount = 0
                return
            }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let counts = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let nodes = ShareLinkParser.parse(text: snapshot).count
                    let subs = ShareLinkParser.extractSubscriptionURLs(from: snapshot).count
                    continuation.resume(returning: (nodes, subs))
                }
            }
            guard !Task.isCancelled else { return }
            previewCount = counts.0
            previewSubscriptionCount = counts.1
        }
    }
}

struct NodeEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let existingNode: ProxyNode?
    let onSave: (ProxyNode) -> Void

    @State private var name: String
    @State private var protocolType: ProxyProtocol
    @State private var server: String
    @State private var port: String
    @State private var credential: String // uuid or password
    @State private var tuicPassword: String
    @State private var method: String
    @State private var flow: String
    @State private var transport: TransportType
    @State private var path: String
    @State private var hostHeader: String
    @State private var tlsMode: TLSMode
    @State private var sni: String
    @State private var fingerprint: String
    @State private var realityPublicKey: String
    @State private var realityShortId: String
    @State private var allowInsecure: Bool

    // WireGuard fields
    @State private var wgPrivateKey: String
    @State private var wgPublicKey: String
    @State private var wgPresharedKey: String
    @State private var wgLocalAddresses: String
    @State private var wgAllowedIPs: String
    @State private var wgMTU: String
    @State private var wgKeepalive: String
    @State private var wgReserved: String
    @State private var wgDNS: String
    @State private var copiedClientPubKey = false
    @State private var revealSecrets = true

    init(node: ProxyNode?, onSave: @escaping (ProxyNode) -> Void) {
        self.existingNode = node
        self.onSave = onSave
        _name = State(initialValue: node?.name ?? "")
        _protocolType = State(initialValue: node?.protocolType ?? .vless)
        _server = State(initialValue: node?.server ?? "")
        _port = State(initialValue: node.map { String($0.port) } ?? "443")
        _credential = State(initialValue: node?.uuid ?? node?.password ?? "")
        _tuicPassword = State(initialValue: node?.protocolType == .tuic ? (node?.password ?? "") : "")
        _method = State(initialValue: node?.method ?? "aes-256-gcm")
        _flow = State(initialValue: node?.flow ?? "")
        _transport = State(initialValue: node?.transport ?? .raw)
        _path = State(initialValue: node?.wsPath ?? node?.httpPath ?? node?.grpcServiceName ?? "")
        _hostHeader = State(initialValue: node?.wsHost ?? node?.httpHost ?? "")
        _tlsMode = State(initialValue: node?.tlsMode ?? .reality)
        _sni = State(initialValue: node?.sni ?? "")
        _fingerprint = State(initialValue: node?.fingerprint ?? (node == nil ? "chrome" : ""))
        _realityPublicKey = State(initialValue: node?.realityPublicKey ?? "")
        _realityShortId = State(initialValue: node?.realityShortId ?? "")
        _allowInsecure = State(initialValue: node?.allowInsecure ?? false)

        _wgPrivateKey = State(initialValue: node?.wireguardPrivateKey ?? "")
        _wgPublicKey = State(initialValue: node?.wireguardPublicKey ?? "")
        _wgPresharedKey = State(initialValue: node?.wireguardPresharedKey ?? "")
        _wgLocalAddresses = State(initialValue: node?.wireguardLocalAddresses.joined(separator: ", ") ?? "")
        let initialAllowed = node?.wireguardAllowedIPs ?? []
        _wgAllowedIPs = State(
            initialValue: initialAllowed.isEmpty
                ? WireGuardHelper.defaultAllowedIPs.joined(separator: ", ")
                : initialAllowed.joined(separator: ", ")
        )
        _wgMTU = State(initialValue: node?.wireguardMTU.map(String.init) ?? "")
        _wgKeepalive = State(initialValue: node?.wireguardKeepalive.map(String.init) ?? "")
        _wgReserved = State(initialValue: node.map { WireGuardHelper.formatReserved($0.wireguardReserved) } ?? "")
        _wgDNS = State(initialValue: node?.wireguardDNS.joined(separator: ", ") ?? "")
    }

    private var usesUUID: Bool {
        protocolType == .vless || protocolType == .vmess || protocolType == .tuic
    }

    private var supportsTLSOptions: Bool {
        protocolType == .vless || protocolType == .vmess || protocolType == .trojan
    }

    private var isQUICProtocol: Bool {
        protocolType == .hysteria2 || protocolType == .tuic
    }

    private var derivedClientPublicKey: String? {
        WireGuardHelper.derivePublicKey(fromPrivateKey: wgPrivateKey)
    }

    private var wireGuardValidationHint: String? {
        guard protocolType == .wireguard else { return nil }
        if WireGuardHelper.stripBrackets(server).isEmpty {
            return L10n.tr("请填写服务器地址 (Endpoint)")
        }
        guard let p = Int(port.trimmingCharacters(in: .whitespaces)), (1...65535).contains(p) else {
            return L10n.tr("请填写有效端口（1–65535）")
        }
        if !WireGuardHelper.isValidKey(wgPrivateKey) {
            return L10n.tr("请填写有效的客户端私钥（32 字节 Base64）")
        }
        if !WireGuardHelper.isValidKey(wgPublicKey) {
            return L10n.tr("请填写有效的服务端公钥（32 字节 Base64）")
        }
        if let psk = wgPresharedKey.nonEmpty, !WireGuardHelper.isValidKey(psk) {
            return L10n.tr("预共享密钥格式无效（需 32 字节 Base64）")
        }
        if WireGuardHelper.parseCIDRList(wgLocalAddresses).isEmpty {
            return L10n.tr("请填写有效的本地隧道地址（如 10.0.0.2/32）")
        }
        if let mtuText = wgMTU.nonEmpty {
            guard let m = Int(mtuText), (576...65535).contains(m) else {
                return L10n.tr("MTU 需为 576–65535 之间的整数")
            }
        }
        if let kaText = wgKeepalive.nonEmpty {
            guard let ka = Int(kaText), (0...65535).contains(ka) else {
                return L10n.tr("Keepalive 需为 0–65535 之间的整数")
            }
        }
        if let resText = wgReserved.nonEmpty, WireGuardHelper.parseReserved(resText).count != 3 {
            return L10n.tr("Reserved 需为 3 个 0–255 整数或 3 字节 Base64")
        }
        return nil
    }

    private var validationHint: String? {
        if protocolType == .wireguard {
            return wireGuardValidationHint
        }
        if server.trimmingCharacters(in: .whitespaces).isEmpty {
            return L10n.tr("请填写服务器地址")
        }
        guard let p = Int(port.trimmingCharacters(in: .whitespaces)), (1...65535).contains(p) else {
            return L10n.tr("请填写有效端口（1–65535）")
        }
        return nil
    }

    private var isValid: Bool {
        validationHint == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(existingNode == nil ? L10n.tr("新建节点") : L10n.tr("编辑节点"))
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            Form {
                TextField(L10n.tr("备注名称"), text: $name)
                Picker(L10n.tr("协议"), selection: $protocolType) {
                    ForEach(ProxyProtocol.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                TextField(protocolType == .wireguard ? L10n.tr("服务器地址 (Endpoint)") : L10n.tr("服务器地址"), text: $server)
                TextField(L10n.tr("端口"), text: $port)

                if protocolType == .wireguard {
                    Section(L10n.tr("客户端接口 [Interface]")) {
                        LabeledContent(L10n.tr("客户端私钥")) {
                            HStack(spacing: 8) {
                                SecretInputField(
                                    placeholder: "Base64 PrivateKey",
                                    text: $wgPrivateKey,
                                    isRevealed: $revealSecrets,
                                    monospaced: true
                                )
                                Button(L10n.tr("生成密钥对")) {
                                    let pair = WireGuardHelper.generateKeyPair()
                                    wgPrivateKey = pair.privateKey
                                    copiedClientPubKey = false
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        if let clientPub = derivedClientPublicKey {
                            LabeledContent(L10n.tr("本机公钥")) {
                                HStack(spacing: 8) {
                                    Text(clientPub)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .textSelection(.enabled)
                                    Button {
                                        let pb = NSPasteboard.general
                                        pb.clearContents()
                                        pb.setString(clientPub, forType: .string)
                                        copiedClientPubKey = true
                                    } label: {
                                        Image(systemName: copiedClientPubKey ? "checkmark" : "doc.on.doc")
                                            .font(.system(size: 11))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .accessibilityLabel(L10n.tr("复制本机公钥"))
                                    .help(L10n.tr("复制本机公钥（用于填写到 WireGuard 服务端 Peer）"))
                                }
                            }
                        }

                        TextField(L10n.tr("本地地址 (Address，如 10.0.0.2/32)"), text: $wgLocalAddresses)
                            .font(.system(size: 12, design: .monospaced))
                        TextField(L10n.tr("MTU（可选，默认 1408）"), text: $wgMTU)
                        TextField(L10n.tr("DNS（可选，仅用于导出 .conf）"), text: $wgDNS)
                    }

                    Section(L10n.tr("对端节点 [Peer]")) {
                        TextField(L10n.tr("服务端公钥 (Peer PublicKey)"), text: $wgPublicKey)
                            .font(.system(size: 12, design: .monospaced))
                        LabeledContent(L10n.tr("预共享密钥（可选）")) {
                            SecretInputField(
                                placeholder: "PresharedKey",
                                text: $wgPresharedKey,
                                isRevealed: $revealSecrets,
                                monospaced: true
                            )
                        }
                        TextField(L10n.tr("允许网段 (AllowedIPs)"), text: $wgAllowedIPs)
                            .font(.system(size: 12, design: .monospaced))
                        TextField(L10n.tr("心跳保活 Keepalive 秒（可选，如 25）"), text: $wgKeepalive)
                        TextField(L10n.tr("Reserved 保留字节（可选，如 1,2,3）"), text: $wgReserved)
                            .font(.system(size: 12, design: .monospaced))
                    }
                } else {
                    LabeledContent(usesUUID ? "UUID" : L10n.tr("密码")) {
                        SecretInputField(
                            placeholder: usesUUID ? L10n.tr("输入 UUID") : L10n.tr("输入密码"),
                            text: $credential,
                            isRevealed: $revealSecrets,
                            monospaced: usesUUID
                        )
                    }

                    if protocolType == .tuic {
                        LabeledContent(L10n.tr("密码")) {
                            SecretInputField(
                                placeholder: L10n.tr("输入密码（可选）"),
                                text: $tuicPassword,
                                isRevealed: $revealSecrets,
                                monospaced: false
                            )
                        }
                    }

                    if protocolType == .shadowsocks {
                        TextField(L10n.tr("加密方式"), text: $method)
                    }

                    if protocolType == .vless {
                        TextField(L10n.tr("Flow（如 xtls-rprx-vision）"), text: $flow)
                    }

                    if supportsTLSOptions {
                        Picker(L10n.tr("传输方式"), selection: $transport) {
                            ForEach(TransportType.allCases) { t in
                                Text(t.displayName).tag(t)
                            }
                        }

                        if transport != .raw {
                            TextField(transport == .grpc ? "ServiceName" : L10n.tr("路径 (Path)"), text: $path)
                            if transport != .grpc {
                                TextField(L10n.tr("伪装域名 (Host)"), text: $hostHeader)
                            }
                        }

                        Picker(L10n.tr("传输安全"), selection: $tlsMode) {
                            ForEach(TLSMode.allCases) { m in
                                Text(m.displayName).tag(m)
                            }
                        }
                    }

                    if (supportsTLSOptions && tlsMode != .none) || isQUICProtocol || (protocolType == .http && tlsMode == .tls) {
                        TextField("SNI / Server Name", text: $sni)
                        if supportsTLSOptions {
                            TextField(L10n.tr("uTLS 指纹 (chrome / safari)"), text: $fingerprint)
                        }
                        if supportsTLSOptions && tlsMode == .reality {
                            TextField("Reality Public Key", text: $realityPublicKey)
                            TextField("Reality Short ID", text: $realityShortId)
                        }
                        Toggle(L10n.tr("跳过证书验证 (Insecure)"), isOn: $allowInsecure)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: protocolType == .wireguard ? 440 : 360)
            .onChange(of: protocolType) { oldValue, newValue in
                guard existingNode == nil else { return }
                if newValue == .wireguard && port == "443" {
                    port = String(WireGuardHelper.defaultPort)
                } else if oldValue == .wireguard && port == String(WireGuardHelper.defaultPort) {
                    port = "443"
                }
                switch newValue {
                case .vless:
                    if tlsMode == .none { tlsMode = .reality }
                case .vmess, .trojan, .hysteria2, .tuic:
                    tlsMode = .tls
                case .shadowsocks, .socks, .http, .wireguard:
                    tlsMode = .none
                }
            }
            .onChange(of: wgPrivateKey) { _, _ in
                copiedClientPubKey = false
            }

            Divider()

            HStack {
                if let hint = validationHint {
                    HStack(spacing: 5) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.orange)
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Button(L10n.tr("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("保存")) {
                    saveNode()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: protocolType == .wireguard ? 500 : 460)
        .onAppear {
            revealSecrets = !appState.settings.hideServerAddress
        }
    }

    private func saveNode() {
        let defaultPort = protocolType == .wireguard ? WireGuardHelper.defaultPort : 443
        let portInt = Int(port.trimmingCharacters(in: .whitespaces)) ?? defaultPort
        let cleanServer = WireGuardHelper.stripBrackets(server)
        var node = existingNode ?? ProxyNode(
            name: name.nonEmpty ?? "\(cleanServer):\(portInt)",
            protocolType: protocolType,
            server: cleanServer,
            port: portInt
        )

        node.name = name.nonEmpty ?? "\(cleanServer):\(portInt)"
        node.protocolType = protocolType
        node.server = cleanServer
        node.port = portInt

        if protocolType == .wireguard {
            node.uuid = nil
            node.password = nil
            node.username = nil
            node.method = nil
            node.alterId = nil
            node.security = nil
            node.flow = nil
            node.transport = .raw
            node.wsPath = nil
            node.wsHost = nil
            node.grpcServiceName = nil
            node.httpPath = nil
            node.httpHost = nil
            node.tlsMode = .none
            node.sni = nil
            node.alpn = []
            node.fingerprint = nil
            node.allowInsecure = false
            node.realityPublicKey = nil
            node.realityShortId = nil
            node.obfsType = nil
            node.obfsPassword = nil
            node.upMbps = nil
            node.downMbps = nil
            node.congestionControl = nil

            node.wireguardPrivateKey = WireGuardHelper.canonicalKey(wgPrivateKey)
            node.wireguardPublicKey = WireGuardHelper.canonicalKey(wgPublicKey)
            node.wireguardPresharedKey = WireGuardHelper.canonicalKey(wgPresharedKey)
            node.wireguardLocalAddresses = WireGuardHelper.parseCIDRList(wgLocalAddresses)
            let parsedAllowed = WireGuardHelper.parseCIDRList(wgAllowedIPs)
            node.wireguardAllowedIPs = parsedAllowed
            node.wireguardMTU = wgMTU.nonEmpty.flatMap(Int.init)
            node.wireguardKeepalive = wgKeepalive.nonEmpty.flatMap(Int.init)
            node.wireguardReserved = WireGuardHelper.parseReserved(wgReserved)
            node.wireguardDNS = WireGuardHelper.parseStringList(wgDNS)
        } else {
            let effectiveTLSMode: TLSMode
            if isQUICProtocol {
                effectiveTLSMode = .tls
            } else if supportsTLSOptions {
                effectiveTLSMode = tlsMode
            } else if protocolType == .http {
                effectiveTLSMode = tlsMode == .tls ? .tls : .none
            } else {
                effectiveTLSMode = .none
            }
            let effectiveTransport = supportsTLSOptions ? transport : .raw

            node.uuid = usesUUID ? credential.nonEmpty : nil
            node.password = protocolType == .tuic ? tuicPassword.nonEmpty : (usesUUID ? nil : credential.nonEmpty)
            node.method = protocolType == .shadowsocks ? method.nonEmpty : nil
            node.flow = protocolType == .vless ? flow.nonEmpty : nil
            node.transport = effectiveTransport
            node.wsPath = (effectiveTransport == .ws || effectiveTransport == .httpupgrade) ? path.nonEmpty : nil
            node.wsHost = (effectiveTransport == .ws || effectiveTransport == .httpupgrade) ? hostHeader.nonEmpty : nil
            node.grpcServiceName = effectiveTransport == .grpc ? path.nonEmpty : nil
            node.httpPath = effectiveTransport == .http ? path.nonEmpty : nil
            node.httpHost = effectiveTransport == .http ? hostHeader.nonEmpty : nil
            node.tlsMode = effectiveTLSMode
            node.sni = effectiveTLSMode != .none ? sni.nonEmpty : nil
            node.fingerprint = (supportsTLSOptions && effectiveTLSMode != .none) ? fingerprint.nonEmpty : nil
            node.realityPublicKey = (supportsTLSOptions && effectiveTLSMode == .reality) ? realityPublicKey.nonEmpty : nil
            node.realityShortId = (supportsTLSOptions && effectiveTLSMode == .reality) ? realityShortId.nonEmpty : nil
            node.allowInsecure = effectiveTLSMode != .none ? allowInsecure : false

            node.wireguardPrivateKey = nil
            node.wireguardPublicKey = nil
            node.wireguardPresharedKey = nil
            node.wireguardLocalAddresses = []
            node.wireguardAllowedIPs = []
            node.wireguardMTU = nil
            node.wireguardKeepalive = nil
            node.wireguardReserved = []
            node.wireguardDNS = []
        }

        onSave(node)
    }
}

// MARK: - Native QR Code Share Sheet

private enum WireGuardQRFormat: String, CaseIterable, Identifiable {
    case conf = "WireGuard 配置"
    case uri = "分享链接"

    var id: String { rawValue }
    var title: String { L10n.tr(rawValue) }
}

struct NodeQRCodeSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let node: ProxyNode
    let onCopyLink: () -> Void
    var onCopyConf: (() -> Void)? = nil

    @State private var wgFormat: WireGuardQRFormat = .conf
    @State private var qrImage: NSImage?

    private var isWireGuardConfMode: Bool {
        node.protocolType == .wireguard && wgFormat == .conf
    }

    private var qrPayload: String {
        if isWireGuardConfMode {
            return ShareLinkParser.exportWireGuardConf(for: node)
        }
        return ShareLinkParser.exportURI(for: node)
    }

    private static let ciContext = CIContext()

    private static func renderQRImage(payload: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 220, height: 220))
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    if let flag = appState.settings.hideServerAddress ? node.regionFlag : node.regionEmoji {
                        Text(flag)
                            .font(.system(size: 18))
                    }
                    Text(appState.nodeTitle(node))
                        .font(.headline)
                        .lineLimit(1)
                }
                ProtocolBadge(text: node.displayBadge)
            }

            if node.protocolType == .wireguard {
                Picker("", selection: $wgFormat) {
                    ForEach(WireGuardQRFormat.allCases) { fmt in
                        Text(fmt.title).tag(fmt)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            if let qrImage {
                Image(nsImage: qrImage)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 204, height: 204)
                    .padding(14)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.tiziSeparator.opacity(0.6), lineWidth: 0.5)
                    }
            }

            Text(
                isWireGuardConfMode
                    ? L10n.tr("使用官方 WireGuard App 扫码即可直接导入配置")
                    : L10n.tr("使用手机端 Shadowrocket / sing-box / v2rayNG 扫码即可导入")
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)

            HStack(spacing: 10) {
                Button {
                    if isWireGuardConfMode, let onCopyConf {
                        onCopyConf()
                    } else {
                        onCopyLink()
                    }
                } label: {
                    Label(isWireGuardConfMode ? L10n.tr("复制配置") : L10n.tr("复制链接"), systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)

                Button(L10n.tr("完成")) {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 332)
        .task(id: qrPayload) {
            qrImage = Self.renderQRImage(payload: qrPayload)
        }
    }
}

private struct SecretInputField: View {
    let placeholder: String
    @Binding var text: String
    @Binding var isRevealed: Bool
    var monospaced = false

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if isRevealed {
                    TextField("", text: $text, prompt: Text(placeholder))
                } else {
                    SecureField("", text: $text, prompt: Text(placeholder))
                }
            }
            .labelsHidden()
            .font(monospaced ? .system(size: 12, design: .monospaced) : .body)

            Button {
                isRevealed.toggle()
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isRevealed ? L10n.tr("隐藏凭据") : L10n.tr("显示凭据"))
            .help(isRevealed ? L10n.tr("隐藏内容") : L10n.tr("显示内容"))
        }
    }
}
