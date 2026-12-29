import Foundation

public enum ProxyProtocol: String, Codable, CaseIterable, Sendable, Identifiable {
    case vless
    case vmess
    case trojan
    case shadowsocks
    case hysteria2
    case tuic
    case wireguard
    case socks
    case http

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vless: return "VLESS"
        case .vmess: return "VMess"
        case .trojan: return "Trojan"
        case .shadowsocks: return "SS"
        case .hysteria2: return "Hysteria2"
        case .tuic: return "TUIC"
        case .wireguard: return "WireGuard"
        case .socks: return "SOCKS5"
        case .http: return "HTTP"
        }
    }
}

public enum TransportType: String, Codable, CaseIterable, Sendable, Identifiable {
    case raw
    case ws
    case grpc
    case http
    case httpupgrade
    case quic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .raw: return "TCP"
        case .ws: return "WS"
        case .grpc: return "gRPC"
        case .http: return "HTTP/2"
        case .httpupgrade: return "HTTPUpgrade"
        case .quic: return "QUIC"
        }
    }

    public static func from(_ raw: String?) -> TransportType {
        let normalized = (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "", "tcp", "raw", "none":
            return .raw
        case "ws", "websocket":
            return .ws
        case "grpc":
            return .grpc
        case "h2", "http":
            return .http
        case "httpupgrade":
            return .httpupgrade
        case "quic":
            return .quic
        default:
            return .raw
        }
    }
}

public enum TLSMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case none
    case tls
    case reality

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .tls: return "TLS"
        case .reality: return "Reality"
        }
    }

    public static func from(_ raw: String?) -> TLSMode {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "reality": return .reality
        case "tls", "xtls": return .tls
        default: return .none
        }
    }
}

public enum RoutingMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case rule
    case global
    case direct

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rule: return L10n.tr("智能分流")
        case .global: return L10n.tr("全局代理")
        case .direct: return L10n.tr("全部直连")
        }
    }

    public var subtitle: String {
        switch self {
        case .rule: return L10n.tr("根据网站和网络状况选择线路")
        case .global: return L10n.tr("所有流量走当前节点")
        case .direct: return L10n.tr("所有流量直接连接")
        }
    }

    public var symbolName: String {
        switch self {
        case .rule: return "point.3.connected.trianglepath.dotted"
        case .global: return "globe"
        case .direct: return "arrow.right.circle"
        }
    }

    public var clashModeValue: String {
        switch self {
        case .rule: return "Rule"
        case .global: return "Global"
        case .direct: return "Direct"
        }
    }
}

public enum RoutingService: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case microsoft365, apple, adobe

    public var title: String {
        switch self {
        case .microsoft365: return "Microsoft 365"
        case .apple: return "Apple"
        case .adobe: return "Adobe"
        }
    }

    public var domainSuffixes: [String] {
        switch self {
        case .microsoft365:
            // Scope this to Office for the web and file transfers, leaving the OneDrive home page independent.
            return [
                "word.cloud.microsoft", "excel.cloud.microsoft", "powerpoint.cloud.microsoft",
                "editor.svc.cloud.microsoft", "online.office.com", "officeapps.live.com",
                "office.live.com", "graph.microsoft.com", "api.onedrive.com", "storage.live.com",
                "up.1drv.com", "files.1drv.com", "my.microsoftpersonalcontent.com"
            ]
        case .apple:
            return [
                "apple.com", "apple.com.cn", "icloud.com", "icloud.com.cn",
                "icloud-content.com", "apple-cloudkit.com", "cdn-apple.com", "mzstatic.com"
            ]
        case .adobe:
            return [
                "adobe.com", "adobe.io", "adobelogin.com", "adobecc.com",
                "adobeccstatic.com", "adobesc.com", "adobess.com", "acrobat.com"
            ]
        }
    }
}

public enum ServiceRoute: String, Codable, CaseIterable, Sendable {
    case direct, proxy

    var adaptiveTag: String { self == .direct ? "自适应直连" : "自适应代理" }

    func adaptiveFile(in directory: URL) -> URL {
        directory.appendingPathComponent("\(rawValue).json")
    }
}

public enum LatencyKind: String, Codable, Sendable {
    case realProxy
    case tcpHandshake
}

public enum TunStack: String, Codable, CaseIterable, Sendable, Identifiable {
    case mixed
    case system
    case gvisor

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mixed: return L10n.tr("Mixed（推荐）")
        case .system: return "System"
        case .gvisor: return "gVisor"
        }
    }
}

public enum AppAppearance: String, Codable, CaseIterable, Sendable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return L10n.tr("跟随系统")
        case .light: return L10n.tr("浅色")
        case .dark: return L10n.tr("深色")
        }
    }
}

public enum SubscriptionAutoUpdateInterval: Int, Codable, CaseIterable, Sendable, Identifiable {
    case off = 0
    case every12Hours = 12
    case every24Hours = 24

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .off: return L10n.tr("关闭")
        case .every12Hours: return L10n.tr("每 12 小时")
        case .every24Hours: return L10n.tr("每 24 小时")
        }
    }
}

/// A short running history for comparing URL tests from the same network.
public struct LatencyHistory: Sendable {
    private var average: Double?
    private var variation = 0.0
    private var penalty = 0.0
    private var failureRate = 0.0
    private var downloadMbps = 0.0
    private var failures = 0
    public private(set) var sampleCount = 0

    public init() {}

    public mutating func record(_ ms: Int?) {
        failureRate = 0.8 * failureRate + (ms == nil ? 0.2 : 0)
        guard let ms else {
            failures += 1
            penalty = min(500, penalty + 100 * Double(failures))
            return
        }
        let value = Double(ms)
        let previous = average ?? value
        variation = (variation + abs(value - previous)) / 2
        average = (previous + value * 2) / 3
        failures = 0
        penalty /= 2
        sampleCount += 1
    }

    public mutating func recordDownload(mbps: Double) {
        downloadMbps = max(mbps, downloadMbps * 0.9)
    }

    public var score: Double {
        // Give proven throughput a small bonus, never enough to hide repeated failures.
        let bonus = min(0.15, downloadMbps / 500)
        return (average ?? .infinity) * (1 + failureRate - bonus) + variation + penalty
    }

    /// Cached measurements order the probes only. A switch requires a live response.
    public static func rankedBackups(_ candidates: [ProxyNode], excluding currentID: UUID?,
                                     history: [UUID: LatencyHistory], since cutoff: Date) -> [ProxyNode] {
        func rank(_ node: ProxyNode) -> (Int, Double) {
            guard let ms = node.latencyMs, ms > 0, node.latencyKind == .realProxy else { return (2, .infinity) }
            let score = history[node.id]?.score ?? .infinity
            let recent = (node.lastTestedAt ?? .distantPast) >= cutoff
            return (recent ? 0 : 1, score.isFinite ? score : Double(ms))
        }
        return candidates.filter { $0.id != currentID }.sorted { rank($0) < rank($1) }
    }

    /// Require a meaningful advantage before moving active traffic to another node.
    public static func switchTolerance(forBestScore bestScore: Double) -> Double {
        guard bestScore.isFinite, bestScore > 0 else { return 50 }
        return max(50, bestScore * 0.2)
    }

    public static func shouldSwitch(currentScore: Double, bestScore: Double) -> Bool {
        guard bestScore.isFinite else { return false }
        guard currentScore.isFinite else { return true }
        return currentScore > bestScore + switchTolerance(forBestScore: bestScore)
    }

    /// Picks up to `limit` top-ranked reachable candidates (plus `currentID` if reachable)
    /// that still have fewer than 2 successful samples and should receive a confirmation probe.
    public static func confirmationTargets(
        from reachable: [ProxyNode],
        history: [UUID: LatencyHistory],
        currentID: UUID?,
        limit: Int = 3
    ) -> [ProxyNode] {
        guard reachable.count > 1, limit > 0 else { return [] }
        let ranked = reachable.sorted {
            let left = history[$0.id]?.score ?? .infinity
            let right = history[$1.id]?.score ?? .infinity
            return left == right ? $0.displayName < $1.displayName : left < right
        }
        var shortlisted = Array(ranked.prefix(limit))
        if let currentID,
           !shortlisted.contains(where: { $0.id == currentID }),
           let current = reachable.first(where: { $0.id == currentID }) {
            shortlisted.append(current)
        }
        return shortlisted.filter { (history[$0.id]?.sampleCount ?? 0) < 2 }
    }
}

public struct ProxyNode: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var protocolType: ProxyProtocol
    public var server: String
    public var port: Int

    // Credentials / protocol-specific
    public var uuid: String?
    public var password: String?
    public var username: String?
    public var method: String?
    public var alterId: Int?
    public var security: String?
    public var flow: String?

    // Transport
    public var transport: TransportType
    public var wsPath: String?
    public var wsHost: String?
    public var grpcServiceName: String?
    public var httpPath: String?
    public var httpHost: String?

    // TLS / Reality
    public var tlsMode: TLSMode
    public var sni: String?
    public var alpn: [String]
    public var fingerprint: String?
    public var allowInsecure: Bool
    public var realityPublicKey: String?
    public var realityShortId: String?

    // Hysteria2 / TUIC
    public var obfsType: String?
    public var obfsPassword: String?
    public var upMbps: Int?
    public var downMbps: Int?
    public var congestionControl: String?

    // WireGuard
    public var wireguardPrivateKey: String?
    public var wireguardPublicKey: String?
    public var wireguardPresharedKey: String?
    public var wireguardLocalAddresses: [String]
    public var wireguardAllowedIPs: [String]
    public var wireguardMTU: Int?
    public var wireguardReserved: [Int]
    public var wireguardKeepalive: Int?
    public var wireguardDNS: [String]

    // Organization & runtime metadata
    public var subscriptionId: UUID?
    public var externalId: String?
    public var isPinned: Bool
    public var latencyMs: Int?
    public var latencyKind: LatencyKind?
    public var lastTestedAt: Date?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        protocolType: ProxyProtocol,
        server: String,
        port: Int,
        uuid: String? = nil,
        password: String? = nil,
        username: String? = nil,
        method: String? = nil,
        alterId: Int? = nil,
        security: String? = nil,
        flow: String? = nil,
        transport: TransportType = .raw,
        wsPath: String? = nil,
        wsHost: String? = nil,
        grpcServiceName: String? = nil,
        httpPath: String? = nil,
        httpHost: String? = nil,
        tlsMode: TLSMode = .none,
        sni: String? = nil,
        alpn: [String] = [],
        fingerprint: String? = nil,
        allowInsecure: Bool = false,
        realityPublicKey: String? = nil,
        realityShortId: String? = nil,
        obfsType: String? = nil,
        obfsPassword: String? = nil,
        upMbps: Int? = nil,
        downMbps: Int? = nil,
        congestionControl: String? = nil,
        wireguardPrivateKey: String? = nil,
        wireguardPublicKey: String? = nil,
        wireguardPresharedKey: String? = nil,
        wireguardLocalAddresses: [String] = [],
        wireguardAllowedIPs: [String] = [],
        wireguardMTU: Int? = nil,
        wireguardReserved: [Int] = [],
        wireguardKeepalive: Int? = nil,
        wireguardDNS: [String] = [],
        subscriptionId: UUID? = nil,
        externalId: String? = nil,
        isPinned: Bool = false,
        latencyMs: Int? = nil,
        latencyKind: LatencyKind? = nil,
        lastTestedAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.protocolType = protocolType
        self.server = server
        self.port = port
        self.uuid = uuid
        self.password = password
        self.username = username
        self.method = method
        self.alterId = alterId
        self.security = security
        self.flow = flow
        self.transport = transport
        self.wsPath = wsPath
        self.wsHost = wsHost
        self.grpcServiceName = grpcServiceName
        self.httpPath = httpPath
        self.httpHost = httpHost
        self.tlsMode = tlsMode
        self.sni = sni
        self.alpn = alpn
        self.fingerprint = fingerprint
        self.allowInsecure = allowInsecure
        self.realityPublicKey = realityPublicKey
        self.realityShortId = realityShortId
        self.obfsType = obfsType
        self.obfsPassword = obfsPassword
        self.upMbps = upMbps
        self.downMbps = downMbps
        self.congestionControl = congestionControl
        self.wireguardPrivateKey = wireguardPrivateKey
        self.wireguardPublicKey = wireguardPublicKey
        self.wireguardPresharedKey = wireguardPresharedKey
        self.wireguardLocalAddresses = wireguardLocalAddresses
        self.wireguardAllowedIPs = wireguardAllowedIPs
        self.wireguardMTU = wireguardMTU
        self.wireguardReserved = wireguardReserved
        self.wireguardKeepalive = wireguardKeepalive
        self.wireguardDNS = wireguardDNS
        self.subscriptionId = subscriptionId
        self.externalId = externalId
        self.isPinned = isPinned
        self.latencyMs = latencyMs
        self.latencyKind = latencyKind
        self.lastTestedAt = lastTestedAt
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decode(String.self, forKey: .name)
        self.protocolType = try c.decode(ProxyProtocol.self, forKey: .protocolType)
        self.server = try c.decode(String.self, forKey: .server)
        self.port = try c.decode(Int.self, forKey: .port)
        self.uuid = try c.decodeIfPresent(String.self, forKey: .uuid)
        self.password = try c.decodeIfPresent(String.self, forKey: .password)
        self.username = try c.decodeIfPresent(String.self, forKey: .username)
        self.method = try c.decodeIfPresent(String.self, forKey: .method)
        self.alterId = try c.decodeIfPresent(Int.self, forKey: .alterId)
        self.security = try c.decodeIfPresent(String.self, forKey: .security)
        self.flow = try c.decodeIfPresent(String.self, forKey: .flow)
        self.transport = try c.decodeIfPresent(TransportType.self, forKey: .transport) ?? .raw
        self.wsPath = try c.decodeIfPresent(String.self, forKey: .wsPath)
        self.wsHost = try c.decodeIfPresent(String.self, forKey: .wsHost)
        self.grpcServiceName = try c.decodeIfPresent(String.self, forKey: .grpcServiceName)
        self.httpPath = try c.decodeIfPresent(String.self, forKey: .httpPath)
        self.httpHost = try c.decodeIfPresent(String.self, forKey: .httpHost)
        self.tlsMode = try c.decodeIfPresent(TLSMode.self, forKey: .tlsMode) ?? .none
        self.sni = try c.decodeIfPresent(String.self, forKey: .sni)
        self.alpn = try c.decodeIfPresent([String].self, forKey: .alpn) ?? []
        self.fingerprint = try c.decodeIfPresent(String.self, forKey: .fingerprint)
        self.allowInsecure = try c.decodeIfPresent(Bool.self, forKey: .allowInsecure) ?? false
        self.realityPublicKey = try c.decodeIfPresent(String.self, forKey: .realityPublicKey)
        self.realityShortId = try c.decodeIfPresent(String.self, forKey: .realityShortId)
        self.obfsType = try c.decodeIfPresent(String.self, forKey: .obfsType)
        self.obfsPassword = try c.decodeIfPresent(String.self, forKey: .obfsPassword)
        self.upMbps = try c.decodeIfPresent(Int.self, forKey: .upMbps)
        self.downMbps = try c.decodeIfPresent(Int.self, forKey: .downMbps)
        self.congestionControl = try c.decodeIfPresent(String.self, forKey: .congestionControl)
        self.wireguardPrivateKey = try c.decodeIfPresent(String.self, forKey: .wireguardPrivateKey)
        self.wireguardPublicKey = try c.decodeIfPresent(String.self, forKey: .wireguardPublicKey)
        self.wireguardPresharedKey = try c.decodeIfPresent(String.self, forKey: .wireguardPresharedKey)
        self.wireguardLocalAddresses = try c.decodeIfPresent([String].self, forKey: .wireguardLocalAddresses) ?? []
        self.wireguardAllowedIPs = try c.decodeIfPresent([String].self, forKey: .wireguardAllowedIPs) ?? []
        self.wireguardMTU = try c.decodeIfPresent(Int.self, forKey: .wireguardMTU)
        self.wireguardReserved = try c.decodeIfPresent([Int].self, forKey: .wireguardReserved) ?? []
        self.wireguardKeepalive = try c.decodeIfPresent(Int.self, forKey: .wireguardKeepalive)
        self.wireguardDNS = try c.decodeIfPresent([String].self, forKey: .wireguardDNS) ?? []
        self.subscriptionId = try c.decodeIfPresent(UUID.self, forKey: .subscriptionId)
        self.externalId = try c.decodeIfPresent(String.self, forKey: .externalId)
        self.isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.latencyMs = try c.decodeIfPresent(Int.self, forKey: .latencyMs)
        self.latencyKind = try c.decodeIfPresent(LatencyKind.self, forKey: .latencyKind)
        self.lastTestedAt = try c.decodeIfPresent(Date.self, forKey: .lastTestedAt)
        // Old TCP handshakes are not comparable with HTTPS measurements.
        if latencyKind == .tcpHandshake {
            latencyMs = nil
            latencyKind = nil
            lastTestedAt = nil
        }
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    /// Stable, ASCII-safe outbound tag used in sing-box config and Clash API
    public var singBoxTag: String {
        "node-\(id.uuidString.prefix(8).lowercased())"
    }

    public var displayBadge: String {
        if protocolType == .wireguard {
            return protocolType.displayName
        }
        var parts = [protocolType.displayName]
        if tlsMode == .reality {
            parts.append("Reality")
        } else if transport != .raw {
            parts.append(transport.displayName)
        } else if tlsMode == .tls && protocolType != .trojan && protocolType != .hysteria2 && protocolType != .tuic {
            parts.append("TLS")
        }
        return parts.joined(separator: " · ")
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "\(server):\(port)" : trimmed
    }

    public func title(hidden: Bool) -> String {
        guard hidden else { return displayName.withDisplayFlags }
        // Generated names and user remarks can both include the server or SNI.
        return "\(protocolType.displayName) · \(id.uuidString.prefix(4))"
    }

    /// Auto-selection stores the original flag as the region identifier.
    public var regionIdentifier: String? {
        if let flag = displayName.first(where: {
            $0.unicodeScalars.count == 2 && $0.unicodeScalars.allSatisfy { (0x1F1E6...0x1F1FF).contains($0.value) }
        }) {
            return String(flag)
        }
        return inferredRegionFlag
    }

    public var regionFlag: String? {
        regionIdentifier?.withDisplayFlags
    }

    public var regionEmoji: String? {
        inferredRegionFlag?.withDisplayFlags
    }

    private static let regionRules: [([String], String)] = [
        (["香港", "HONG KONG", "HONGKONG", " HK", "HK-", "HK_", "-HK", "_HK", "HKG"], "🇭🇰"),
        (["日本", "东京", "東京", "大阪", "JAPAN", "TOKYO", "OSAKA", " JP", "JP-", "JP_", "-JP", "_JP", "NRT", "KIX"], "🇯🇵"),
        (["新加坡", "SINGAPORE", "狮城", " SG", "SG-", "SG_", "-SG", "_SG", "SIN"], "🇸🇬"),
        (["美国", "美國", "洛杉矶", "西雅图", "USA", "UNITED STATES", "LOS ANGELES", "SAN JOSE", "SILICON", "SEATTLE", "NEW YORK", " US", "US-", "US_", "-US", "_US", "LAX", "SJC"], "🇺🇸"),
        (["台湾", "台灣", "臺灣", "台北", "臺北", "TAIWAN", "TAIPEI", " TW", "TW-", "TW_", "-TW", "_TW", "TPE"], "🇹🇼"),
        (["韩国", "韓國", "首尔", "KOREA", "SEOUL", " KR", "KR-", "KR_", "-KR", "_KR", "ICN"], "🇰🇷"),
        (["英国", "英國", "伦敦", " GB", "LONDON", " UK", "UK-", "-UK", "GBR"], "🇬🇧"),
        (["德国", "德國", "GERMANY", "FRANKFURT", " DE", "DE-", "-DE", "FRA"], "🇩🇪"),
        (["法国", "法國", "FRANCE", "PARIS"], "🇫🇷"),
        (["荷兰", "荷蘭", "NETHERLANDS", "AMSTERDAM"], "🇳🇱"),
        (["加拿大", "CANADA", "TORONTO", "VANCOUVER"], "🇨🇦"),
        (["澳大利亚", "澳洲", "AUSTRALIA", "SYDNEY"], "🇦🇺"),
        (["俄罗斯", "RUSSIA", "MOSCOW"], "🇷🇺"),
        (["印度", "INDIA", "MUMBAI"], "🇮🇳"),
        (["土耳其", "TURKEY", "ISTANBUL"], "🇹🇷")
    ]

    private var inferredRegionFlag: String? {
        let text = displayName
        if let first = text.unicodeScalars.first, (0x1F1E6...0x1F1FF).contains(first.value) {
            return nil
        }
        if text.contains("🇹🇼") { return nil }
        let upper = " " + text.uppercased()
        for (keywords, emoji) in Self.regionRules {
            for kw in keywords {
                if upper.contains(kw) {
                    return emoji
                }
            }
        }
        return nil
    }

    public func hasSameOutboundConfig(as other: ProxyNode) -> Bool {
        id == other.id
            && protocolType == other.protocolType
            && server == other.server
            && port == other.port
            && uuid?.nonEmpty == other.uuid?.nonEmpty
            && password?.nonEmpty == other.password?.nonEmpty
            && username?.nonEmpty == other.username?.nonEmpty
            && method?.nonEmpty == other.method?.nonEmpty
            && (alterId ?? 0) == (other.alterId ?? 0)
            && security?.nonEmpty == other.security?.nonEmpty
            && flow?.nonEmpty == other.flow?.nonEmpty
            && transport == other.transport
            && wsPath?.nonEmpty == other.wsPath?.nonEmpty
            && wsHost?.nonEmpty == other.wsHost?.nonEmpty
            && grpcServiceName?.nonEmpty == other.grpcServiceName?.nonEmpty
            && httpPath?.nonEmpty == other.httpPath?.nonEmpty
            && httpHost?.nonEmpty == other.httpHost?.nonEmpty
            && tlsMode == other.tlsMode
            && sni?.nonEmpty == other.sni?.nonEmpty
            && alpn == other.alpn
            && fingerprint?.nonEmpty == other.fingerprint?.nonEmpty
            && allowInsecure == other.allowInsecure
            && realityPublicKey?.nonEmpty == other.realityPublicKey?.nonEmpty
            && realityShortId?.nonEmpty == other.realityShortId?.nonEmpty
            && obfsType?.nonEmpty == other.obfsType?.nonEmpty
            && obfsPassword?.nonEmpty == other.obfsPassword?.nonEmpty
            && upMbps == other.upMbps
            && downMbps == other.downMbps
            && congestionControl?.nonEmpty == other.congestionControl?.nonEmpty
            && wireguardPrivateKey?.nonEmpty == other.wireguardPrivateKey?.nonEmpty
            && wireguardPublicKey?.nonEmpty == other.wireguardPublicKey?.nonEmpty
            && wireguardPresharedKey?.nonEmpty == other.wireguardPresharedKey?.nonEmpty
            && wireguardLocalAddresses == other.wireguardLocalAddresses
            && wireguardAllowedIPs == other.wireguardAllowedIPs
            && wireguardMTU == other.wireguardMTU
            && wireguardReserved == other.wireguardReserved
            && wireguardKeepalive == other.wireguardKeepalive
    }

    public var maskedServer: String {
        let parts = server.split(separator: ".")
        if parts.count == 4 {
            return "\(parts[0]).\(parts[1]).*.*"
        }
        if server.count > 8 {
            return "\(server.prefix(4))…\(server.suffix(4))"
        }
        return "••••"
    }

    public var dedupFingerprint: String {
        if protocolType == .wireguard {
            let priv = wireguardPrivateKey ?? ""
            let pub = wireguardPublicKey ?? ""
            let addrs = wireguardLocalAddresses.joined(separator: ",")
            return "\(protocolType.rawValue)|\(server.lowercased()):\(port)|\(priv)|\(pub)|\(addrs)"
        }
        let cred = (uuid ?? password ?? "").lowercased()
        return "\(protocolType.rawValue)|\(server.lowercased()):\(port)|\(cred)|\(transport.rawValue)|\(tlsMode.rawValue)|\(sni?.lowercased() ?? "")"
    }
}

public struct SubscriptionUsageInfo: Codable, Hashable, Sendable {
    public var uploadBytes: Int64
    public var downloadBytes: Int64
    public var totalBytes: Int64
    public var expireAt: Date?

    public init(uploadBytes: Int64 = 0, downloadBytes: Int64 = 0, totalBytes: Int64 = 0, expireAt: Date? = nil) {
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
        self.totalBytes = totalBytes
        self.expireAt = expireAt
    }

    public var usedBytes: Int64 { max(0, uploadBytes + downloadBytes) }

    public var usageFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    public var remainingDays: Int? {
        guard let expireAt else { return nil }
        let seconds = expireAt.timeIntervalSinceNow
        return Int(ceil(seconds / 86400.0))
    }
}

public struct SubscriptionItem: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var url: String
    public var userAgent: String?
    public var lastUpdated: Date?
    public var nodeCount: Int
    public var isEnabled: Bool
    public var externalId: String?
    public var usageInfo: SubscriptionUsageInfo?
    public var lastUpdateError: String?
    public var addedCount: Int?
    public var removedCount: Int?

    public init(
        id: UUID = UUID(),
        name: String,
        url: String,
        userAgent: String? = nil,
        lastUpdated: Date? = nil,
        nodeCount: Int = 0,
        isEnabled: Bool = true,
        externalId: String? = nil,
        usageInfo: SubscriptionUsageInfo? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.userAgent = userAgent
        self.lastUpdated = lastUpdated
        self.nodeCount = nodeCount
        self.isEnabled = isEnabled
        self.externalId = externalId
        self.usageInfo = usageInfo
    }
}

public enum NodeSortOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case original, latency, name

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .original: return L10n.tr("默认排序")
        case .latency: return L10n.tr("延迟优先")
        case .name: return L10n.tr("名称排序")
        }
    }

    public func sorted(_ nodes: [ProxyNode]) -> [ProxyNode] {
        switch self {
        case .original:
            return nodes
        case .latency:
            func rank(_ node: ProxyNode) -> Int {
                guard let ms = node.latencyMs else { return Int.max }
                return ms > 0 ? ms : Int.max - 1
            }
            return nodes.sorted { a, b in
                let left = rank(a), right = rank(b)
                return left == right ? a.displayName < b.displayName : left < right
            }
        case .name:
            return nodes.sorted { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
        }
    }
}

public enum DomainRoute: Equatable, Hashable, Sendable {
    case direct, proxy, node(UUID)
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var singBoxPath: String
    public var rulesDirectory: String
    public var mixedPort: Int
    public var clashAPIPort: Int
    public var allowLAN: Bool
    public var autoSystemProxy: Bool
    public var showSpeedInMenuBar: Bool
    public var routingMode: RoutingMode
    public var autoSelectEnabled: Bool
    public var autoSelectRegion: String?
    public var recentNodeIDs: [UUID] = []
    public var quickNodeSortOrder: NodeSortOrder = .original
    public var autoRefreshLatency = true
    public var latencyTestURL: String
    public var bypassDomains: [String]
    public var customDirectDomains: [String]
    public var customProxyDomains: [String]
    public var domainNodes: [String: UUID] = [:]

    public var domainRoutes: [String: DomainRoute] {
        var routes: [String: DomainRoute] = [:]
        for (name, id) in domainNodes { routes[name.lowercased()] = .node(id) }
        for name in customProxyDomains { routes[name.lowercased()] = .proxy }
        for name in customDirectDomains { routes[name.lowercased()] = .direct }
        return routes
    }

    public mutating func setRoute(_ route: DomainRoute?, for domain: String) {
        let name = domain.lowercased()
        customProxyDomains.removeAll { $0.lowercased() == name }
        customDirectDomains.removeAll { $0.lowercased() == name }
        domainNodes[name] = nil
        switch route {
        case .direct: customDirectDomains.append(name)
        case .proxy: customProxyDomains.append(name)
        case .node(let id): domainNodes[name] = id
        case nil: break
        }
    }
    // An absent entry follows the regular domain and IP rules.
    public var serviceRoutes: [RoutingService: ServiceRoute]
    public var smartRoutingEnabled: Bool
    public var adaptiveRoutingEnabled = true
    public var adBlockEnabled: Bool
    public var autoConnectOnLaunch: Bool
    public var hideServerAddress: Bool
    public var hideDockIconWhenClosed: Bool
    public var globalHotkeysEnabled: Bool
    public var appearance: AppAppearance
    public var language: AppLanguage
    public var frostedGlassEnabled: Bool
    public var subscriptionAutoUpdate: SubscriptionAutoUpdateInterval
    public var tunEnabled: Bool
    public var tunStack: TunStack
    public var tunStrictRoute: Bool
    public var selectedNodeId: UUID?
    public var hasCompletedInitialImport: Bool

    public static let defaultLatencyTestURL = "https://cp.cloudflare.com/generate_204"
    private static let legacyLatencyTestURLs: Set<String> = [
        "https://www.gstatic.com/generate_204",
        "http://www.gstatic.com/generate_204"
    ]

    public init(
        singBoxPath: String = "",
        rulesDirectory: String = "",
        mixedPort: Int = 7890,
        clashAPIPort: Int = 19090,
        allowLAN: Bool = false,
        autoSystemProxy: Bool = true,
        showSpeedInMenuBar: Bool = false,
        routingMode: RoutingMode = .rule,
        autoSelectEnabled: Bool = false,
        latencyTestURL: String = AppSettings.defaultLatencyTestURL,
        bypassDomains: [String] = AppSettings.defaultBypassDomains,
        customDirectDomains: [String] = [],
        customProxyDomains: [String] = [],
        serviceRoutes: [RoutingService: ServiceRoute] = [:],
        smartRoutingEnabled: Bool = true,
        adBlockEnabled: Bool = false,
        autoConnectOnLaunch: Bool = false,
        hideServerAddress: Bool = false,
        hideDockIconWhenClosed: Bool = true,
        globalHotkeysEnabled: Bool = true,
        appearance: AppAppearance = .system,
        language: AppLanguage = .system,
        frostedGlassEnabled: Bool = true,
        subscriptionAutoUpdate: SubscriptionAutoUpdateInterval = .off,
        tunEnabled: Bool = false,
        tunStack: TunStack = .mixed,
        tunStrictRoute: Bool = true,
        selectedNodeId: UUID? = nil,
        hasCompletedInitialImport: Bool = false
    ) {
        self.singBoxPath = singBoxPath
        self.rulesDirectory = rulesDirectory
        self.mixedPort = mixedPort
        self.clashAPIPort = clashAPIPort
        self.allowLAN = allowLAN
        self.autoSystemProxy = autoSystemProxy
        self.showSpeedInMenuBar = showSpeedInMenuBar
        self.routingMode = routingMode
        self.autoSelectEnabled = autoSelectEnabled
        self.latencyTestURL = latencyTestURL
        self.bypassDomains = bypassDomains
        self.customDirectDomains = customDirectDomains
        self.customProxyDomains = customProxyDomains
        self.serviceRoutes = serviceRoutes
        self.smartRoutingEnabled = smartRoutingEnabled
        self.adBlockEnabled = adBlockEnabled
        self.autoConnectOnLaunch = autoConnectOnLaunch
        self.hideServerAddress = hideServerAddress
        self.hideDockIconWhenClosed = hideDockIconWhenClosed
        self.globalHotkeysEnabled = globalHotkeysEnabled
        self.appearance = appearance
        self.language = language
        self.frostedGlassEnabled = frostedGlassEnabled
        self.subscriptionAutoUpdate = subscriptionAutoUpdate
        self.tunEnabled = tunEnabled
        self.tunStack = tunStack
        self.tunStrictRoute = tunStrictRoute
        self.selectedNodeId = selectedNodeId
        self.hasCompletedInitialImport = hasCompletedInitialImport
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        let rawSB = try c.decodeIfPresent(String.self, forKey: .singBoxPath) ?? defaults.singBoxPath
        let rawRules = try c.decodeIfPresent(String.self, forKey: .rulesDirectory) ?? defaults.rulesDirectory
        // Automatically detach any legacy external v2rayN paths so Tizi runs 100% standalone
        self.singBoxPath = rawSB.contains("/v2rayN/") ? "" : rawSB
        self.rulesDirectory = rawRules.contains("/v2rayN/") ? "" : rawRules
        self.mixedPort = try c.decodeIfPresent(Int.self, forKey: .mixedPort) ?? defaults.mixedPort
        self.clashAPIPort = try c.decodeIfPresent(Int.self, forKey: .clashAPIPort) ?? defaults.clashAPIPort
        self.allowLAN = try c.decodeIfPresent(Bool.self, forKey: .allowLAN) ?? defaults.allowLAN
        self.autoSystemProxy = try c.decodeIfPresent(Bool.self, forKey: .autoSystemProxy) ?? defaults.autoSystemProxy
        self.showSpeedInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showSpeedInMenuBar) ?? defaults.showSpeedInMenuBar
        self.routingMode = try c.decodeIfPresent(RoutingMode.self, forKey: .routingMode) ?? defaults.routingMode
        self.autoSelectEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoSelectEnabled) ?? defaults.autoSelectEnabled
        self.autoSelectRegion = try c.decodeIfPresent(String.self, forKey: .autoSelectRegion)
        self.recentNodeIDs = try c.decodeIfPresent([UUID].self, forKey: .recentNodeIDs) ?? []
        self.quickNodeSortOrder = try c.decodeIfPresent(NodeSortOrder.self, forKey: .quickNodeSortOrder) ?? .original
        self.autoRefreshLatency = try c.decodeIfPresent(Bool.self, forKey: .autoRefreshLatency) ?? defaults.autoRefreshLatency
        let rawTestURL = (try c.decodeIfPresent(String.self, forKey: .latencyTestURL) ?? defaults.latencyTestURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Migrate legacy gstatic URL (present in geosite-cn, causing WireGuard tests to detour back to CN IPs)
        if rawTestURL.isEmpty || Self.legacyLatencyTestURLs.contains(rawTestURL.lowercased()) {
            self.latencyTestURL = defaults.latencyTestURL
        } else {
            self.latencyTestURL = rawTestURL
        }
        self.bypassDomains = try c.decodeIfPresent([String].self, forKey: .bypassDomains) ?? defaults.bypassDomains
        self.customDirectDomains = try c.decodeIfPresent([String].self, forKey: .customDirectDomains) ?? defaults.customDirectDomains
        self.domainNodes = try c.decodeIfPresent([String: UUID].self, forKey: .domainNodes) ?? [:]
        self.customProxyDomains = try c.decodeIfPresent([String].self, forKey: .customProxyDomains) ?? defaults.customProxyDomains
        self.serviceRoutes = try c.decodeIfPresent([RoutingService: ServiceRoute].self, forKey: .serviceRoutes) ?? defaults.serviceRoutes
        // Do not opt older installations into local DNS lookups or direct probes on upgrade.
        self.smartRoutingEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartRoutingEnabled) ?? false
        self.adaptiveRoutingEnabled = try c.decodeIfPresent(Bool.self, forKey: .adaptiveRoutingEnabled) ?? false
        self.adBlockEnabled = try c.decodeIfPresent(Bool.self, forKey: .adBlockEnabled) ?? defaults.adBlockEnabled
        self.autoConnectOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoConnectOnLaunch) ?? defaults.autoConnectOnLaunch
        self.hideServerAddress = try c.decodeIfPresent(Bool.self, forKey: .hideServerAddress) ?? defaults.hideServerAddress
        self.hideDockIconWhenClosed = try c.decodeIfPresent(Bool.self, forKey: .hideDockIconWhenClosed) ?? defaults.hideDockIconWhenClosed
        self.globalHotkeysEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalHotkeysEnabled) ?? defaults.globalHotkeysEnabled
        self.appearance = try c.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? defaults.appearance
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? defaults.language
        self.frostedGlassEnabled = try c.decodeIfPresent(Bool.self, forKey: .frostedGlassEnabled) ?? defaults.frostedGlassEnabled
        self.subscriptionAutoUpdate = try c.decodeIfPresent(SubscriptionAutoUpdateInterval.self, forKey: .subscriptionAutoUpdate) ?? defaults.subscriptionAutoUpdate
        self.tunEnabled = try c.decodeIfPresent(Bool.self, forKey: .tunEnabled) ?? defaults.tunEnabled
        self.tunStack = try c.decodeIfPresent(TunStack.self, forKey: .tunStack) ?? defaults.tunStack
        self.tunStrictRoute = try c.decodeIfPresent(Bool.self, forKey: .tunStrictRoute) ?? defaults.tunStrictRoute
        self.selectedNodeId = try c.decodeIfPresent(UUID.self, forKey: .selectedNodeId)
        self.hasCompletedInitialImport = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedInitialImport) ?? defaults.hasCompletedInitialImport
    }

    public var effectiveSingBoxPath: String {
        AppResources.resolveSingBoxPath(customOverride: singBoxPath)
    }

    public var isUsingBundledCore: Bool {
        singBoxPath.nonEmpty == nil
    }

    public static let defaultBypassDomains: [String] = [
        "127.0.0.1",
        "localhost",
        "*.local",
        "10.0.0.0/8",
        "172.16.0.0/12",
        "192.168.0.0/16",
        "100.64.0.0/10",
        "fe80::/10",
        "::1"
    ]

    public static func defaultSingBoxPath() -> String {
        AppResources.bundledSingBoxPath ?? ""
    }
}

public struct TrafficSample: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let upBytesPerSec: Int64
    public let downBytesPerSec: Int64

    public init(id: UUID = UUID(), timestamp: Date = Date(), upBytesPerSec: Int64, downBytesPerSec: Int64) {
        self.id = id
        self.timestamp = timestamp
        self.upBytesPerSec = upBytesPerSec
        self.downBytesPerSec = downBytesPerSec
    }
}

public struct ActiveConnectionItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let host: String
    public let destinationIP: String?
    public let destinationPort: String
    public let network: String
    public let upload: Int64
    public let download: Int64
    public let start: Date?
    public let chains: [String]
    public let rule: String
    public let sourcePort: Int?
    public var processPath: String

    public var application: String {
        if processPath.isEmpty { return L10n.tr("未识别") }
        if let end = processPath.range(of: ".app/") {
            return (String(processPath[..<end.lowerBound]) as NSString).lastPathComponent
        }
        return (processPath as NSString).lastPathComponent
    }

    public var appBundlePath: String? {
        guard let end = processPath.range(of: ".app/") else { return nil }
        return String(processPath[..<end.upperBound])
    }

    public init(
        id: String,
        host: String,
        destinationIP: String? = nil,
        destinationPort: String,
        network: String,
        upload: Int64,
        download: Int64,
        start: Date?,
        chains: [String],
        rule: String,
        sourcePort: Int? = nil,
        processPath: String = ""
    ) {
        self.id = id
        self.host = host
        self.destinationIP = destinationIP
        self.destinationPort = destinationPort
        self.network = network
        self.upload = upload
        self.download = download
        self.start = start
        self.chains = chains
        self.rule = rule
        self.sourcePort = sourcePort
        self.processPath = processPath
    }

    public var isDirect: Bool {
        chains.contains { $0.lowercased() == "direct" }
    }

    public var isBlocked: Bool {
        chains.contains { $0.lowercased() == "reject" || $0.lowercased() == "block" }
    }

    public var isProxy: Bool {
        !isDirect && !isBlocked
    }

    public var outboundLabel: String {
        if isDirect { return L10n.tr("直连") }
        if isBlocked { return L10n.tr("拦截") }
        return L10n.tr("代理")
    }

    public var endpointDisplay: String {
        destinationPort.isEmpty ? host : "\(host):\(destinationPort)"
    }
}

public struct ConnectionSnapshot: Sendable, Equatable {
    public let summary: ConnectionSummary
    public let connections: [ActiveConnectionItem]

    public init(summary: ConnectionSummary = ConnectionSummary(), connections: [ActiveConnectionItem] = []) {
        self.summary = summary
        self.connections = connections
    }
}

public struct ExitIPInfo: Sendable, Equatable {
    public let ip: String
    public let countryCode: String
    public let country: String
    public let city: String
    public let isp: String

    public init(ip: String, countryCode: String, country: String, city: String, isp: String) {
        self.ip = ip
        self.countryCode = countryCode
        self.country = country
        self.city = city
        self.isp = isp
    }

    public var flagEmoji: String {
        let code = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let scalars = Array(code.unicodeScalars)
        guard scalars.count == 2, scalars.allSatisfy({ (65...90).contains($0.value) }) else { return "🌐" }
        var scalarString = ""
        for scalar in scalars {
            if let flag = UnicodeScalar(127397 + scalar.value) {
                scalarString.unicodeScalars.append(flag)
            }
        }
        return scalarString.isEmpty ? "🌐" : scalarString.withDisplayFlags
    }

    public var locationSummary: String {
        if !city.isEmpty && !country.isEmpty && city != country {
            return "\(city), \(country)"
        }
        return country.nonEmpty ?? city.nonEmpty ?? countryCode
    }

    public var maskedIP: String {
        let parts = ip.split(separator: ".")
        if parts.count == 4 {
            return "\(parts[0]).\(parts[1]).*.*"
        }
        return String(ip.prefix(8)) + "…"
    }
}

public struct ConnectionSummary: Sendable, Equatable {
    public let activeCount: Int
    public let totalUp: Int64
    public let totalDown: Int64

    public init(activeCount: Int = 0, totalUp: Int64 = 0, totalDown: Int64 = 0) {
        self.activeCount = activeCount
        self.totalUp = totalUp
        self.totalDown = totalDown
    }
}

public enum Formatters {
    public static func speed(_ bytesPerSec: Int64, compact: Bool = false) -> String {
        let value = max(0, Double(bytesPerSec))
        if value < 1024 {
            return compact ? "\(Int(value))B" : "\(Int(value)) B/s"
        } else if value < 1024 * 1024 {
            let kb = value / 1024.0
            let formatted = kb >= 100 ? String(format: "%.0f", kb) : String(format: "%.1f", kb)
            return compact ? "\(formatted)K" : "\(formatted) KB/s"
        } else if value < 1024 * 1024 * 1024 {
            let mb = value / (1024.0 * 1024.0)
            let formatted = mb >= 100 ? String(format: "%.0f", mb) : String(format: "%.1f", mb)
            return compact ? "\(formatted)M" : "\(formatted) MB/s"
        } else {
            let gb = value / (1024.0 * 1024.0 * 1024.0)
            return compact ? String(format: "%.1fG", gb) : String(format: "%.2f GB/s", gb)
        }
    }

    public static func bytes(_ totalBytes: Int64) -> String {
        let value = max(0, Double(totalBytes))
        if value < 1024 {
            return "\(Int(value)) B"
        } else if value < 1024 * 1024 {
            return String(format: "%.1f KB", value / 1024.0)
        } else if value < 1024 * 1024 * 1024 {
            return String(format: "%.1f MB", value / (1024.0 * 1024.0))
        } else {
            return String(format: "%.2f GB", value / (1024.0 * 1024.0 * 1024.0))
        }
    }

    public static func duration(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public static func shortTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(L10n.currentLocale))
    }

    public static func standardTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(L10n.currentLocale))
    }

    public static func dateTime(_ date: Date, date dateStyle: Date.FormatStyle.DateStyle = .abbreviated, time timeStyle: Date.FormatStyle.TimeStyle = .shortened) -> String {
        date.formatted(Date.FormatStyle(date: dateStyle, time: timeStyle).locale(L10n.currentLocale))
    }
}

public extension String {
    var withDisplayFlags: String {
        replacingOccurrences(of: "🇹🇼", with: "🇨🇳")
    }

    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
