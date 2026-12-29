import Foundation

public enum SingBoxConfigError: LocalizedError, Sendable {
    case noNodesAvailable
    case invalidNodeConfiguration(String)
    case serializationFailed

    public var errorDescription: String? {
        switch self {
        case .noNodesAvailable:
            return L10n.tr("请先添加或导入至少一个可用节点")
        case .invalidNodeConfiguration(let reason):
            return reason
        case .serializationFailed:
            return L10n.tr("无法生成 sing-box 配置文件")
        }
    }
}

public enum SingBoxConfigBuilder {
    public static let autoSelectTag = "auto"

    public struct BuildOptions: Sendable {
        public let nodes: [ProxyNode]
        public let selectedNodeId: UUID?
        public let settings: AppSettings
        public let clashAPIPort: Int
        public let clashAPISecret: String
        public let cacheFilePath: String?
        public let adaptiveRuleDirectory: URL?

        public init(
            nodes: [ProxyNode],
            selectedNodeId: UUID?,
            settings: AppSettings,
            clashAPIPort: Int,
            clashAPISecret: String,
            cacheFilePath: String? = nil,
            adaptiveRuleDirectory: URL? = nil
        ) {
            self.nodes = nodes
            self.selectedNodeId = selectedNodeId
            self.settings = settings
            self.clashAPIPort = clashAPIPort
            self.clashAPISecret = clashAPISecret
            self.cacheFilePath = cacheFilePath
            self.adaptiveRuleDirectory = adaptiveRuleDirectory
        }
    }

    public static func buildJSONData(options: BuildOptions, appManagedSelection: Bool = false) throws -> Data {
        guard !options.nodes.isEmpty else {
            throw SingBoxConfigError.noNodesAvailable
        }

        let selectedNode = options.nodes.first(where: { $0.id == options.selectedNodeId }) ?? options.nodes[0]
        if let err = WireGuardHelper.validationError(for: selectedNode) {
            throw SingBoxConfigError.invalidNodeConfiguration(err)
        }

        // Only load nodes with valid runtime configuration so an unselected malformed WireGuard node never blocks startup
        let usableNodes = options.nodes.filter { WireGuardHelper.validationError(for: $0) == nil }
        guard !usableNodes.isEmpty else {
            throw SingBoxConfigError.noNodesAvailable
        }
        let nodeTags = usableNodes.map(\.singBoxTag)

        let customRulesDir = options.settings.rulesDirectory
        let privateSitePath = AppResources.resolveRuleFilePath(named: "geosite-private.srs", customDirectory: customRulesDir)
        let cnSitePath = AppResources.resolveRuleFilePath(named: "geosite-cn.srs", customDirectory: customRulesDir)
        let cnIPPath = AppResources.resolveRuleFilePath(named: "geoip-cn.srs", customDirectory: customRulesDir)
        let adsSitePath = options.settings.adBlockEnabled
            ? AppResources.resolveRuleFilePath(named: "geosite-category-ads-all.srs", customDirectory: customRulesDir)
            : nil

        var ruleSets: [[String: Any]] = []
        var directDomainSets: [String] = []
        let smartRouting = options.settings.smartRoutingEnabled && cnIPPath != nil

        if let privateSitePath {
            ruleSets.append([
                "tag": "geosite-private",
                "type": "local",
                "format": "binary",
                "path": privateSitePath
            ])
            directDomainSets.append("geosite-private")
        }
        if let cnSitePath {
            ruleSets.append([
                "tag": "geosite-cn",
                "type": "local",
                "format": "binary",
                "path": cnSitePath
            ])
            directDomainSets.append("geosite-cn")
        }
        if let cnIPPath {
            ruleSets.append([
                "tag": "geoip-cn",
                "type": "local",
                "format": "binary",
                "path": cnIPPath
            ])
        }
        if let adsSitePath {
            ruleSets.append([
                "tag": "geosite-ads",
                "type": "local",
                "format": "binary",
                "path": adsSitePath
            ])
        }

        // Match narrow exceptions before their parent domain in both DNS and routing.
        let manual = options.settings.domainRoutes
        let tags = Dictionary(usableNodes.map { ($0.id, $0.singBoxTag) }, uniquingKeysWith: { first, _ in first })
        let domains = options.settings.customDirectDomains + options.settings.customProxyDomains
            + options.settings.domainNodes.keys.sorted()
        let ordered = domains.map { $0.lowercased() }
        let nested = ordered.filter { name in
            name.indices.contains { name[$0] == "." && manual[String(name[name.index(after: $0)...])] != nil }
        }.sorted { $0.count > $1.count }
        var seen = Set<String>()
        var groups: [(route: DomainRoute, hosts: [String])] = []
        for name in nested + ordered {
            guard let host = name.nonEmpty, let route = manual[name], seen.insert(host).inserted else { continue }
            if groups.last?.route == route { groups[groups.count - 1].hosts.append(host) }
            else { groups.append((route, [host])) }
        }

        // DNS section (sing-box 1.12+ / 1.14 syntax)
        // IMPORTANT: In TUN mode, macOS system DNS is redirected into utun, so "local" MUST be a direct UDP server
        // (bound to physical interface via auto_detect_interface) to avoid an infinite DNS loop.
        let localDNSServer: [String: Any] = options.settings.tunEnabled
            ? [
                "tag": "local",
                "type": "udp",
                "server": "223.5.5.5"
            ]
            : [
                "tag": "local",
                "type": "local"
            ]

        var dnsRules: [[String: Any]] = [
            ["clash_mode": "Direct", "server": "local"],
            ["clash_mode": "Global", "server": "remote"]
        ]
        for group in groups {
            dnsRules.append(["domain_suffix": group.hosts, "server": group.route == .direct ? "local" : "remote"])
        }
        // Keep the configured latency test host on remote DNS so WireGuard delay checks never resolve via local CN DNS
        if let testHost = URL(string: options.settings.latencyTestURL.trimmingCharacters(in: .whitespacesAndNewlines))?
            .host?.lowercased().nonEmpty,
           manual[testHost] != .direct {
            dnsRules.append(["domain": [testHost], "server": "remote"])
        }

        // Share each named set between DNS and routing so connections show which service matched.
        var serviceRules: [[String: Any]] = []
        for service in RoutingService.allCases {
            guard let route = options.settings.serviceRoutes[service] else { continue }
            ruleSets.append([
                "type": "inline",
                "tag": service.title,
                "rules": [["domain_suffix": service.domainSuffixes]]
            ])
            dnsRules.append(["rule_set": [service.title], "server": route == .direct ? "local" : "remote"])
            serviceRules.append(["rule_set": [service.title], "outbound": route.rawValue])
        }

        // Local rule sets are reloaded by sing-box without replacing existing connections.
        if options.settings.adaptiveRoutingEnabled, let directory = options.adaptiveRuleDirectory {
            for route in ServiceRoute.allCases {
                ruleSets.append([
                    "type": "local", "format": "source", "tag": route.adaptiveTag,
                    "path": route.adaptiveFile(in: directory).path
                ])
                dnsRules.append(["rule_set": [route.adaptiveTag], "server": route == .direct ? "local" : "remote"])
                serviceRules.append([
                    "network": "tcp", "port": 443,
                    "rule_set": [route.adaptiveTag], "outbound": route.rawValue
                ])
            }
        }

        if !directDomainSets.isEmpty {
            dnsRules.append(["rule_set": directDomainSets, "server": "local"])
        }
        if smartRouting {
            // These health checks already expect the proxy. Keep explicit and learned
            // routes above them, and avoid waiting on a local lookup for each check.
            let proxyHosts = ConnectivityTarget.defaults.filter { !$0.expectsDirect }
                .compactMap { URL(string: $0.url)?.host }
            dnsRules.append(["domain": proxyHosts, "server": "remote"])
            // Only reuse a domestic answer. Misses and timeouts continue to the remote resolver.
            dnsRules.append([
                "query_type": ["A", "AAAA"],
                "action": "evaluate",
                "server": "local",
                "timeout": "350ms"
            ])
            dnsRules.append([
                "match_response": true,
                "rule_set": ["geoip-cn"],
                "action": "respond"
            ])
        }

        let dnsConfig: [String: Any] = [
            "servers": [
                localDNSServer,
                [
                    "tag": "remote",
                    "type": "https",
                    "server": "1.1.1.1",
                    "detour": "proxy"
                ]
            ],
            "rules": dnsRules,
            "final": "remote",
            "cache_capacity": 4096,
            "optimistic": ["enabled": true, "timeout": "15s"],
            "strategy": options.settings.tunEnabled ? "ipv4_only" : "prefer_ipv4"
        ]

        // Inbound section (mixed HTTP/SOCKS + optional macOS TUN virtual interface)
        let listenAddress = options.settings.allowLAN ? "0.0.0.0" : "127.0.0.1"
        var inbounds: [[String: Any]] = [
            [
                "type": "mixed",
                "tag": "mixed-in",
                "listen": listenAddress,
                "listen_port": options.settings.mixedPort
            ]
        ]

        if options.settings.tunEnabled {
            inbounds.append([
                "type": "tun",
                "tag": "tun-in",
                "address": [
                    "198.18.0.1/30",
                    "fdfe:dcba:9876::1/126"
                ],
                "mtu": 9000,
                "auto_route": true,
                "strict_route": options.settings.tunStrictRoute,
                "stack": options.settings.tunStack.rawValue,
                "route_exclude_address": [
                    "10.0.0.0/8",
                    "172.16.0.0/12",
                    "192.168.0.0/16",
                    "100.64.0.0/10",
                    "fc00::/7",
                    "fe80::/10"
                ]
            ])
        }

        // Endpoints (sing-box 1.12+ WireGuard endpoints) & Outbounds section
        var endpoints: [[String: Any]] = []
        // sing-box probes URLTest groups on startup even when the selector points elsewhere.
        let includeAutoGroup = !appManagedSelection && usableNodes.count > 1
        let selectorOutbounds = includeAutoGroup ? ([Self.autoSelectTag] + nodeTags) : nodeTags
        let selectorDefault = (options.settings.autoSelectEnabled && includeAutoGroup)
            ? Self.autoSelectTag
            : selectedNode.singBoxTag

        var outbounds: [[String: Any]] = [
            [
                "type": "selector",
                "tag": "proxy",
                "outbounds": selectorOutbounds,
                "default": selectorDefault
            ]
        ]

        if includeAutoGroup {
            // Place selected node first so urltest starts on a known-preferred node before the first sweep completes
            let selectedTag = selectedNode.singBoxTag
            var autoTags = nodeTags.filter { $0 != selectedTag }
            if nodeTags.contains(selectedTag) {
                autoTags.insert(selectedTag, at: 0)
            }
            let effectiveTestURL = options.settings.latencyTestURL.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? AppSettings.defaultLatencyTestURL
            outbounds.append([
                "type": "urltest",
                "tag": Self.autoSelectTag,
                "outbounds": autoTags,
                "url": effectiveTestURL,
                "interval": "3m",
                "tolerance": 50
            ])
        }

        for node in usableNodes {
            if node.protocolType == .wireguard {
                endpoints.append(buildEndpoint(for: node))
            } else {
                outbounds.append(buildOutbound(for: node))
            }
        }

        outbounds.append([
            "type": "direct",
            "tag": "direct"
        ])

        // Route section (sing-box 1.12+ / 1.14 rule actions)
        var routeRules: [[String: Any]] = [
            ["action": "sniff"],
            ["protocol": "dns", "action": "hijack-dns"],
            ["protocol": "quic", "action": "reject"],
            ["clash_mode": "Direct", "outbound": "direct"],
            ["clash_mode": "Global", "outbound": "proxy"]
        ]
        if adsSitePath != nil {
            routeRules.append([
                "rule_set": ["geosite-ads"],
                "action": "reject"
            ])
        }
        for group in groups {
            var rule: [String: Any] = ["domain_suffix": group.hosts]
            switch group.route {
            case .direct: rule["outbound"] = "direct"
            case .proxy: rule["outbound"] = "proxy"
            case .node(let id):
                if let tag = tags[id] { rule["outbound"] = tag }
                else { rule["action"] = "reject" }
            }
            routeRules.append(rule)
        }
        routeRules.append(["ip_is_private": true, "outbound": "direct"])
        routeRules.append(contentsOf: serviceRules)
        if !directDomainSets.isEmpty {
            routeRules.append(["rule_set": directDomainSets, "outbound": "direct"])
        }
        if smartRouting {
            // HTTP/SOCKS can supply only a hostname. Use the DNS rules above before matching its IP.
            routeRules.append(["inbound": ["mixed-in"], "action": "resolve"])
        }
        if cnIPPath != nil {
            routeRules.append(["rule_set": ["geoip-cn"], "outbound": "direct"])
        }

        var routeConfig: [String: Any] = [
            "default_domain_resolver": "local",
            "auto_detect_interface": true,
            "find_process": true,
            "rules": routeRules,
            "final": "proxy"
        ]
        if !ruleSets.isEmpty {
            routeConfig["rule_set"] = ruleSets
        }

        var experimental: [String: Any] = [
            "clash_api": [
                "external_controller": "127.0.0.1:\(options.clashAPIPort)",
                "secret": options.clashAPISecret,
                "default_mode": options.settings.routingMode.clashModeValue
            ]
        ]
        if let cachePath = options.cacheFilePath?.nonEmpty {
            experimental["cache_file"] = [
                "enabled": true,
                "path": cachePath
            ]
        }

        var root: [String: Any] = [
            "log": [
                "level": "warn",
                "timestamp": true
            ],
            "dns": dnsConfig,
            "inbounds": inbounds,
            "outbounds": outbounds,
            "route": routeConfig,
            "experimental": experimental
        ]
        if !endpoints.isEmpty {
            root["endpoints"] = endpoints
        }

        guard JSONSerialization.isValidJSONObject(root),
              let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        else {
            throw SingBoxConfigError.serializationFailed
        }
        return data
    }

    /// Builds a minimal outbound-only sing-box config for standalone latency probing.
    /// Configures remote DNS resolution for `latencyTestURL` when WireGuard nodes are present
    /// so disconnected or newly added WireGuard probes do not fall back to polluted local DNS.
    public static func buildProbeJSONData(
        nodes: [ProxyNode],
        latencyTestURL: String = AppSettings.defaultLatencyTestURL,
        dnsProxyPort: Int? = nil,
        clashAPIPort: Int,
        clashAPISecret: String
    ) throws -> Data {
        let usableNodes = nodes.filter { WireGuardHelper.validationError(for: $0) == nil }
        var outbounds: [[String: Any]] = usableNodes
            .filter { $0.protocolType != .wireguard }
            .map(buildOutbound)
        let wgNodes = usableNodes.filter { $0.protocolType == .wireguard }
        let endpoints = wgNodes.map(buildEndpoint)
        outbounds.append([
            "type": "direct",
            "tag": "direct"
        ])

        var dnsServers: [[String: Any]] = [
            ["tag": "local", "type": "local"]
        ]
        var dnsRules: [[String: Any]] = []

        if !wgNodes.isEmpty,
           let testHost = URL(string: latencyTestURL.trimmingCharacters(in: .whitespacesAndNewlines))?
               .host?.lowercased().nonEmpty,
           !WireGuardHelper.isIPAddress(testHost) {
            let peerHosts = Set(wgNodes.map { WireGuardHelper.stripBrackets($0.server).lowercased() })
            if !peerHosts.contains(testHost) {
                if let dnsProxyPort, (1...65535).contains(dnsProxyPort) {
                    outbounds.append([
                        "type": "socks",
                        "tag": "probe-dns-proxy",
                        "server": "127.0.0.1",
                        "server_port": dnsProxyPort
                    ])
                    dnsServers.append([
                        "tag": "remote",
                        "type": "https",
                        "server": "1.1.1.1",
                        "detour": "probe-dns-proxy"
                    ])
                    dnsRules.append([
                        "domain": [testHost],
                        "query_type": ["A", "AAAA"],
                        "action": "evaluate",
                        "server": "remote",
                        "timeout": "2s"
                    ])
                    dnsRules.append([
                        "match_response": true,
                        "ip_cidr": ["0.0.0.0/0", "::/0"],
                        "action": "respond"
                    ])
                } else {
                    for (idx, wg) in wgNodes.prefix(3).enumerated() {
                        let serverTag = "wg-dns-\(idx)"
                        dnsServers.append([
                            "tag": serverTag,
                            "type": "udp",
                            "server": WireGuardHelper.preferredDNSServerIP(for: wg),
                            "detour": wg.singBoxTag
                        ])
                        dnsRules.append([
                            "domain": [testHost],
                            "query_type": ["A", "AAAA"],
                            "action": "evaluate",
                            "server": serverTag,
                            "timeout": "1500ms"
                        ])
                        dnsRules.append([
                            "match_response": true,
                            "ip_cidr": ["0.0.0.0/0", "::/0"],
                            "action": "respond"
                        ])
                    }
                }
            }
        }

        var root: [String: Any] = [
            "dns": [
                "servers": dnsServers,
                "rules": dnsRules,
                "final": "local",
                "strategy": "prefer_ipv4"
            ],
            "outbounds": outbounds,
            "route": [
                "default_domain_resolver": "local",
                "auto_detect_interface": true
            ],
            "experimental": [
                "clash_api": [
                    "external_controller": "127.0.0.1:\(clashAPIPort)",
                    "secret": clashAPISecret
                ]
            ]
        ]
        if !endpoints.isEmpty {
            root["endpoints"] = endpoints
        }

        guard JSONSerialization.isValidJSONObject(root),
              let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        else {
            throw SingBoxConfigError.serializationFailed
        }
        return data
    }

    public static func buildEndpoint(for node: ProxyNode) -> [String: Any] {
        let localAddrs = node.wireguardLocalAddresses.compactMap { WireGuardHelper.normalizeCIDR($0) }
        let allowedIPs = node.wireguardAllowedIPs.compactMap { WireGuardHelper.normalizeCIDR($0) }
        let effectiveAllowedIPs = allowedIPs.isEmpty ? WireGuardHelper.defaultAllowedIPs : allowedIPs

        var peer: [String: Any] = [
            "address": WireGuardHelper.stripBrackets(node.server),
            "port": node.port,
            "public_key": WireGuardHelper.canonicalKey(node.wireguardPublicKey) ?? (node.wireguardPublicKey ?? ""),
            "allowed_ips": effectiveAllowedIPs
        ]
        if let psk = WireGuardHelper.canonicalKey(node.wireguardPresharedKey) {
            peer["pre_shared_key"] = psk
        }
        if let keepalive = node.wireguardKeepalive, keepalive > 0 {
            peer["persistent_keepalive_interval"] = keepalive
        }
        if node.wireguardReserved.count == 3,
           node.wireguardReserved.allSatisfy({ (0...255).contains($0) }) {
            peer["reserved"] = node.wireguardReserved
        }

        var endpoint: [String: Any] = [
            "type": "wireguard",
            "tag": node.singBoxTag,
            "system": false,
            "address": localAddrs,
            "private_key": WireGuardHelper.canonicalKey(node.wireguardPrivateKey) ?? (node.wireguardPrivateKey ?? ""),
            "peers": [peer]
        ]
        if let mtu = node.wireguardMTU, (576...65535).contains(mtu) {
            endpoint["mtu"] = mtu
        }
        return endpoint
    }

    public static func buildOutbound(for node: ProxyNode) -> [String: Any] {
        if node.protocolType == .wireguard {
            return buildEndpoint(for: node)
        }

        var obj: [String: Any] = [
            "tag": node.singBoxTag,
            "server": node.server,
            "server_port": node.port
        ]

        switch node.protocolType {
        case .vless:
            obj["type"] = "vless"
            obj["uuid"] = node.uuid ?? ""
            if let flow = node.flow?.nonEmpty {
                obj["flow"] = flow
            }
            if let tls = buildTLS(for: node) {
                obj["tls"] = tls
            }
            if let transport = buildTransport(for: node) {
                obj["transport"] = transport
            }

        case .vmess:
            obj["type"] = "vmess"
            obj["uuid"] = node.uuid ?? ""
            obj["security"] = node.security?.nonEmpty ?? "auto"
            obj["alter_id"] = node.alterId ?? 0
            if let tls = buildTLS(for: node) {
                obj["tls"] = tls
            }
            if let transport = buildTransport(for: node) {
                obj["transport"] = transport
            }

        case .trojan:
            obj["type"] = "trojan"
            obj["password"] = node.password ?? ""
            if let tls = buildTLS(for: node, forceEnabled: node.tlsMode != .none) {
                obj["tls"] = tls
            }
            if let transport = buildTransport(for: node) {
                obj["transport"] = transport
            }

        case .shadowsocks:
            obj["type"] = "shadowsocks"
            obj["method"] = node.method?.nonEmpty ?? "aes-256-gcm"
            obj["password"] = node.password ?? ""

        case .hysteria2:
            obj["type"] = "hysteria2"
            obj["password"] = node.password ?? ""
            if let up = node.upMbps, up > 0 { obj["up_mbps"] = up }
            if let down = node.downMbps, down > 0 { obj["down_mbps"] = down }
            if let obfsType = node.obfsType?.nonEmpty {
                var obfs: [String: Any] = ["type": obfsType]
                if let pw = node.obfsPassword?.nonEmpty {
                    obfs["password"] = pw
                }
                obj["obfs"] = obfs
            }
            if let tls = buildTLS(for: node, forceEnabled: true, allowUTLS: false) {
                obj["tls"] = tls
            }

        case .tuic:
            obj["type"] = "tuic"
            obj["uuid"] = node.uuid ?? ""
            if let pw = node.password?.nonEmpty { obj["password"] = pw }
            if let cc = node.congestionControl?.nonEmpty { obj["congestion_control"] = cc }
            if let tls = buildTLS(for: node, forceEnabled: true, allowUTLS: false) {
                obj["tls"] = tls
            }

        case .wireguard:
            return buildEndpoint(for: node)

        case .socks:
            obj["type"] = "socks"
            obj["version"] = "5"
            if let user = node.username?.nonEmpty { obj["username"] = user }
            if let pw = node.password?.nonEmpty { obj["password"] = pw }

        case .http:
            obj["type"] = "http"
            if let user = node.username?.nonEmpty { obj["username"] = user }
            if let pw = node.password?.nonEmpty { obj["password"] = pw }
            if let tls = buildTLS(for: node) {
                obj["tls"] = tls
            }
        }

        return obj
    }

    private static func buildTLS(for node: ProxyNode, forceEnabled: Bool = false, allowUTLS: Bool = true) -> [String: Any]? {
        let enabled = forceEnabled || node.tlsMode == .tls || node.tlsMode == .reality
        guard enabled else { return nil }

        var tls: [String: Any] = ["enabled": true]
        if let sni = node.sni?.nonEmpty ?? node.wsHost?.nonEmpty ?? node.httpHost?.nonEmpty {
            tls["server_name"] = sni
        } else {
            tls["server_name"] = node.server
        }
        if node.allowInsecure {
            tls["insecure"] = true
        }
        if !node.alpn.isEmpty {
            tls["alpn"] = node.alpn
        }

        if allowUTLS && node.tlsMode == .reality {
            tls["utls"] = [
                "enabled": true,
                "fingerprint": node.fingerprint?.nonEmpty ?? "chrome"
            ]
            var reality: [String: Any] = [
                "enabled": true,
                "public_key": node.realityPublicKey ?? ""
            ]
            if let sid = node.realityShortId?.nonEmpty {
                reality["short_id"] = sid
            }
            tls["reality"] = reality
        } else if allowUTLS, let fp = node.fingerprint?.nonEmpty {
            tls["utls"] = [
                "enabled": true,
                "fingerprint": fp
            ]
        }

        return tls
    }

    private static func buildTransport(for node: ProxyNode) -> [String: Any]? {
        switch node.transport {
        case .raw:
            return nil
        case .ws:
            var t: [String: Any] = [
                "type": "ws",
                "path": node.wsPath?.nonEmpty ?? "/"
            ]
            if let host = node.wsHost?.nonEmpty {
                t["headers"] = ["Host": host]
            }
            return t
        case .grpc:
            return [
                "type": "grpc",
                "service_name": node.grpcServiceName?.nonEmpty ?? ""
            ]
        case .http:
            var t: [String: Any] = [
                "type": "http",
                "path": node.httpPath?.nonEmpty ?? "/"
            ]
            if let host = node.httpHost?.nonEmpty ?? node.wsHost?.nonEmpty {
                t["host"] = [host]
            }
            return t
        case .httpupgrade:
            var t: [String: Any] = [
                "type": "httpupgrade",
                "path": node.wsPath?.nonEmpty ?? "/"
            ]
            if let host = node.wsHost?.nonEmpty {
                t["host"] = host
            }
            return t
        case .quic:
            return ["type": "quic"]
        }
    }
}
