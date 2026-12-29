import Foundation

public enum ShareLinkParser {
    /// Parses WireGuard `.conf` INI files, plain URI lists, Base64-encoded subscriptions, or Clash YAML proxy lists.
    public static func parse(text: String, subscriptionId: UUID? = nil, defaultName: String? = nil) -> [ProxyNode] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // 0. Try WireGuard .conf (INI format with [Interface] / [Peer])
        if looksLikeWireGuardConf(trimmed) {
            let wgNodes = parseWireGuardConf(trimmed, subscriptionId: subscriptionId, defaultName: defaultName)
            if !wgNodes.isEmpty {
                return wgNodes
            }
        }

        // 1. Try direct URI lines first
        let directLines = splitLines(trimmed)
        let directNodes = directLines.compactMap { parseURI($0, subscriptionId: subscriptionId) }
        if !directNodes.isEmpty {
            return directNodes
        }

        // 2. Try Clash YAML (`proxies:`) if it looks like YAML
        if trimmed.contains("proxies:") {
            let clashNodes = parseClashYAML(trimmed, subscriptionId: subscriptionId)
            if !clashNodes.isEmpty {
                return clashNodes
            }
        }

        // 3. Try Base64 decoding subscription payload (or Base64-encoded .conf / YAML)
        if let decoded = decodeBase64Flexible(trimmed) {
            let decodedTrimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            if looksLikeWireGuardConf(decodedTrimmed) {
                let wgNodes = parseWireGuardConf(decodedTrimmed, subscriptionId: subscriptionId, defaultName: defaultName)
                if !wgNodes.isEmpty {
                    return wgNodes
                }
            }
            let decodedLines = splitLines(decoded)
            let decodedNodes = decodedLines.compactMap { parseURI($0, subscriptionId: subscriptionId) }
            if !decodedNodes.isEmpty {
                return decodedNodes
            }
            if decodedTrimmed.contains("proxies:") {
                let clashNodes = parseClashYAML(decodedTrimmed, subscriptionId: subscriptionId)
                if !clashNodes.isEmpty {
                    return clashNodes
                }
            }
        }

        return []
    }

    /// Extracts standalone HTTP/HTTPS subscription URLs from pasted or dropped text.
    public static func extractSubscriptionURLs(from text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !looksLikeWireGuardConf(trimmed), !trimmed.contains("proxies:") else {
            return []
        }

        var seen = Set<String>()
        var urls: [String] = []
        for rawLine in splitLines(trimmed) {
            if rawLine.hasPrefix("#") || rawLine.hasPrefix(";") { continue }
            let candidate = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "<>\"' "))
            let lower = candidate.lowercased()
            guard (lower.hasPrefix("http://") || lower.hasPrefix("https://")),
                  !candidate.contains(" "),
                  let parsed = URL(string: candidate),
                  let host = parsed.host?.nonEmpty,
                  host.contains(".") || host.lowercased() == "localhost"
            else { continue }
            if seen.insert(candidate).inserted {
                urls.append(candidate)
            }
        }
        return urls
    }

    public static func parseURI(_ raw: String, subscriptionId: UUID? = nil) -> ProxyNode? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        let lower = line.lowercased()

        if lower.hasPrefix("vless://") {
            return parseVLESS(line, subscriptionId: subscriptionId)
        } else if lower.hasPrefix("vmess://") {
            return parseVMess(line, subscriptionId: subscriptionId)
        } else if lower.hasPrefix("trojan://") {
            return parseTrojan(line, subscriptionId: subscriptionId)
        } else if lower.hasPrefix("ss://") {
            return parseShadowsocks(line, subscriptionId: subscriptionId)
        } else if lower.hasPrefix("hysteria2://") || lower.hasPrefix("hy2://") {
            return parseHysteria2(line, subscriptionId: subscriptionId)
        } else if lower.hasPrefix("tuic://") {
            return parseTUIC(line, subscriptionId: subscriptionId)
        } else if lower.hasPrefix("wireguard://") || lower.hasPrefix("wg://") {
            return parseWireGuardURI(line, subscriptionId: subscriptionId)
        } else if lower.hasPrefix("socks://") || lower.hasPrefix("socks5://") {
            return parseSocks(line, subscriptionId: subscriptionId)
        }
        return nil
    }

    // MARK: - VLESS

    private static func splitURIFragment(_ uri: String) -> (main: String, fragment: String?) {
        guard let hashIdx = uri.firstIndex(of: "#") else { return (uri, nil) }
        let main = String(uri[..<hashIdx])
        let rawFrag = String(uri[uri.index(after: hashIdx)...])
        return (main, decodeFragment(rawFrag))
    }

    private static func parseVLESS(_ uri: String, subscriptionId: UUID?) -> ProxyNode? {
        let (main, fragmentRemark) = splitURIFragment(uri)
        if let comps = URLComponents(string: main),
           let host = comps.host?.nonEmpty,
           let port = comps.port, (1...65535).contains(port),
           let uuid = comps.user?.nonEmpty {
            let q = queryMap(comps)
            let remark = fragmentRemark ?? decodeFragment(q["remarks"]) ?? "\(host):\(port)"
            let transport = TransportType.from(q["type"] ?? q["obfs"])
            let tlsMode = TLSMode.from(q["security"])
            let alpn = splitCSV(q["alpn"])

            return ProxyNode(
                name: remark,
                protocolType: .vless,
                server: host,
                port: port,
                uuid: uuid,
                security: q["encryption"]?.nonEmpty,
                flow: q["flow"]?.nonEmpty,
                transport: transport,
                wsPath: transport == .ws || transport == .httpupgrade ? q["path"]?.nonEmpty : nil,
                wsHost: transport == .ws || transport == .httpupgrade ? (q["host"]?.nonEmpty ?? q["obfsParam"]?.nonEmpty) : nil,
                grpcServiceName: transport == .grpc ? (q["serviceName"]?.nonEmpty ?? q["servicename"]?.nonEmpty) : nil,
                httpPath: transport == .http ? q["path"]?.nonEmpty : nil,
                httpHost: transport == .http ? q["host"]?.nonEmpty : nil,
                tlsMode: tlsMode,
                sni: q["sni"]?.nonEmpty ?? q["peer"]?.nonEmpty,
                alpn: alpn,
                fingerprint: q["fp"]?.nonEmpty,
                allowInsecure: isTruthy(q["allowInsecure"] ?? q["insecure"]),
                realityPublicKey: q["pbk"]?.nonEmpty,
                realityShortId: q["sid"]?.nonEmpty,
                subscriptionId: subscriptionId
            )
        }

        // Shadowrocket Base64 VLESS format: vless://<base64(method:uuid@host:port)>?tls=1&remarks=...
        let withoutScheme = String(main.dropFirst("vless://".count))
        let encodedPart: String
        var q: [String: String] = [:]
        if let qIdx = withoutScheme.firstIndex(of: "?") {
            encodedPart = String(withoutScheme[..<qIdx])
            let queryStr = String(withoutScheme[withoutScheme.index(after: qIdx)...])
            if let comps = URLComponents(string: "http://placeholder?\(queryStr)") {
                q = queryMap(comps)
            }
        } else {
            encodedPart = withoutScheme
        }

        guard let decoded = decodeBase64Flexible(encodedPart),
              let atIdx = decoded.lastIndex(of: "@")
        else { return nil }
        let credPart = String(decoded[..<atIdx])
        let hostPortPart = String(decoded[decoded.index(after: atIdx)...])
        guard let (host, port) = splitHostPort(hostPortPart) else { return nil }

        let uuid: String
        let encryption: String?
        if let colonIdx = credPart.firstIndex(of: ":") {
            encryption = String(credPart[..<colonIdx]).nonEmpty
            uuid = String(credPart[credPart.index(after: colonIdx)...])
        } else {
            encryption = nil
            uuid = credPart
        }
        guard !uuid.isEmpty else { return nil }

        let remark = fragmentRemark ?? decodeFragment(q["remarks"]) ?? "\(host):\(port)"
        let transport = TransportType.from(q["obfs"] ?? q["type"])
        let tlsMode: TLSMode = {
            if let pbk = q["pbk"]?.nonEmpty, !pbk.isEmpty { return .reality }
            if isTruthy(q["tls"]) { return .tls }
            return TLSMode.from(q["security"])
        }()

        return ProxyNode(
            name: remark,
            protocolType: .vless,
            server: host,
            port: port,
            uuid: uuid,
            security: encryption,
            flow: q["flow"]?.nonEmpty,
            transport: transport,
            wsPath: transport == .ws || transport == .httpupgrade ? q["path"]?.nonEmpty : nil,
            wsHost: transport == .ws || transport == .httpupgrade ? (q["obfsParam"]?.nonEmpty ?? q["host"]?.nonEmpty) : nil,
            grpcServiceName: transport == .grpc ? (q["serviceName"]?.nonEmpty ?? q["path"]?.nonEmpty) : nil,
            httpPath: transport == .http ? q["path"]?.nonEmpty : nil,
            httpHost: transport == .http ? (q["obfsParam"]?.nonEmpty ?? q["host"]?.nonEmpty) : nil,
            tlsMode: tlsMode,
            sni: q["sni"]?.nonEmpty ?? q["peer"]?.nonEmpty ?? host,
            alpn: splitCSV(q["alpn"]),
            fingerprint: q["fp"]?.nonEmpty,
            allowInsecure: isTruthy(q["allowInsecure"] ?? q["insecure"]),
            realityPublicKey: q["pbk"]?.nonEmpty,
            realityShortId: q["sid"]?.nonEmpty,
            subscriptionId: subscriptionId
        )
    }

    // MARK: - VMess

    private static func parseVMess(_ uri: String, subscriptionId: UUID?) -> ProxyNode? {
        let payload = String(uri.dropFirst("vmess://".count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let decoded = decodeBase64Flexible(payload),
              let data = decoded.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        guard let server = stringValue(json["add"])?.nonEmpty,
              let port = intValue(json["port"]), (1...65535).contains(port),
              let uuid = stringValue(json["id"])?.nonEmpty
        else { return nil }

        let remark = stringValue(json["ps"])?.nonEmpty ?? "\(server):\(port)"
        let transport = TransportType.from(stringValue(json["net"]))
        let tlsStr = stringValue(json["tls"])
        let tlsMode: TLSMode = (tlsStr?.lowercased() == "tls") ? .tls : .none
        let host = stringValue(json["host"])?.nonEmpty
        let path = stringValue(json["path"])?.nonEmpty
        let sni = stringValue(json["sni"])?.nonEmpty ?? host

        return ProxyNode(
            name: remark,
            protocolType: .vmess,
            server: server,
            port: port,
            uuid: uuid,
            alterId: intValue(json["aid"]) ?? 0,
            security: stringValue(json["scy"])?.nonEmpty ?? "auto",
            transport: transport,
            wsPath: (transport == .ws || transport == .httpupgrade) ? path : nil,
            wsHost: (transport == .ws || transport == .httpupgrade) ? host : nil,
            grpcServiceName: transport == .grpc ? path : nil,
            httpPath: transport == .http ? path : nil,
            httpHost: transport == .http ? host : nil,
            tlsMode: tlsMode,
            sni: sni,
            alpn: splitCSV(stringValue(json["alpn"])),
            fingerprint: stringValue(json["fp"])?.nonEmpty,
            allowInsecure: isTruthy(stringValue(json["skip-cert-verify"])),
            subscriptionId: subscriptionId
        )
    }

    // MARK: - Trojan

    private static func parseTrojan(_ uri: String, subscriptionId: UUID?) -> ProxyNode? {
        let (main, fragmentRemark) = splitURIFragment(uri)
        guard let comps = URLComponents(string: main),
              let host = comps.host?.nonEmpty,
              let port = comps.port, (1...65535).contains(port),
              let password = comps.user?.nonEmpty
        else { return nil }

        let q = queryMap(comps)
        let remark = fragmentRemark ?? "\(host):\(port)"
        let transport = TransportType.from(q["type"])
        let sec = q["security"]?.lowercased()
        let tlsMode: TLSMode = sec == "reality" ? .reality : (sec == "none" ? .none : .tls)

        return ProxyNode(
            name: remark,
            protocolType: .trojan,
            server: host,
            port: port,
            password: password,
            transport: transport,
            wsPath: (transport == .ws || transport == .httpupgrade) ? q["path"]?.nonEmpty : nil,
            wsHost: (transport == .ws || transport == .httpupgrade) ? q["host"]?.nonEmpty : nil,
            grpcServiceName: transport == .grpc ? (q["serviceName"]?.nonEmpty ?? q["servicename"]?.nonEmpty) : nil,
            httpPath: transport == .http ? q["path"]?.nonEmpty : nil,
            httpHost: transport == .http ? q["host"]?.nonEmpty : nil,
            tlsMode: tlsMode,
            sni: q["sni"]?.nonEmpty ?? q["peer"]?.nonEmpty ?? host,
            alpn: splitCSV(q["alpn"]),
            fingerprint: q["fp"]?.nonEmpty,
            allowInsecure: isTruthy(q["allowInsecure"] ?? q["insecure"]),
            realityPublicKey: q["pbk"]?.nonEmpty,
            realityShortId: q["sid"]?.nonEmpty,
            subscriptionId: subscriptionId
        )
    }

    // MARK: - Shadowsocks

    private static func parseShadowsocks(_ uri: String, subscriptionId: UUID?) -> ProxyNode? {
        let withoutScheme = String(uri.dropFirst("ss://".count))
        var body = withoutScheme
        var remark: String?

        if let hashIdx = body.firstIndex(of: "#") {
            remark = decodeFragment(String(body[body.index(after: hashIdx)...]))
            body = String(body[..<hashIdx])
        }
        // Strip optional plugin query
        if let qIdx = body.firstIndex(of: "?") {
            body = String(body[..<qIdx])
        }

        // Case A: SIP002 -> userinfo@host:port
        if let atIdx = body.lastIndex(of: "@") {
            let userPart = String(body[..<atIdx])
            let hostPortPart = String(body[body.index(after: atIdx)...])
            guard let (host, port) = splitHostPort(hostPortPart) else { return nil }

            let decodedUser: String
            if userPart.contains(":") {
                decodedUser = userPart.removingPercentEncoding ?? userPart
            } else {
                decodedUser = decodeBase64Flexible(userPart) ?? userPart.removingPercentEncoding ?? userPart
            }
            guard let colonIdx = decodedUser.firstIndex(of: ":") else { return nil }
            let method = String(decodedUser[..<colonIdx])
            let password = String(decodedUser[decodedUser.index(after: colonIdx)...])
            guard !method.isEmpty else { return nil }

            return ProxyNode(
                name: remark ?? "\(host):\(port)",
                protocolType: .shadowsocks,
                server: host,
                port: port,
                password: password,
                method: method,
                subscriptionId: subscriptionId
            )
        }

        // Case B: Legacy -> base64(method:password@host:port)
        if let decoded = decodeBase64Flexible(body),
           let atIdx = decoded.lastIndex(of: "@") {
            let credPart = String(decoded[..<atIdx])
            let hostPortPart = String(decoded[decoded.index(after: atIdx)...])
            guard let (host, port) = splitHostPort(hostPortPart),
                  let colonIdx = credPart.firstIndex(of: ":")
            else { return nil }
            let method = String(credPart[..<colonIdx])
            let password = String(credPart[credPart.index(after: colonIdx)...])
            return ProxyNode(
                name: remark ?? "\(host):\(port)",
                protocolType: .shadowsocks,
                server: host,
                port: port,
                password: password,
                method: method,
                subscriptionId: subscriptionId
            )
        }

        return nil
    }

    // MARK: - Hysteria2

    private static func parseHysteria2(_ uri: String, subscriptionId: UUID?) -> ProxyNode? {
        let normalized = uri.lowercased().hasPrefix("hy2://")
            ? "hysteria2://" + uri.dropFirst("hy2://".count)
            : uri
        let (main, fragmentRemark) = splitURIFragment(normalized)
        guard let comps = URLComponents(string: main),
              let host = comps.host?.nonEmpty,
              let port = comps.port, (1...65535).contains(port)
        else { return nil }

        let q = queryMap(comps)
        let password: String
        if let user = comps.user?.nonEmpty, let pass = comps.password?.nonEmpty {
            password = "\(user):\(pass)"
        } else {
            password = comps.user?.nonEmpty ?? comps.password?.nonEmpty ?? ""
        }
        let remark = fragmentRemark ?? "\(host):\(port)"

        return ProxyNode(
            name: remark,
            protocolType: .hysteria2,
            server: host,
            port: port,
            password: password,
            tlsMode: .tls,
            sni: q["sni"]?.nonEmpty ?? host,
            alpn: splitCSV(q["alpn"]),
            allowInsecure: isTruthy(q["insecure"] ?? q["allowInsecure"]),
            obfsType: q["obfs"]?.nonEmpty,
            obfsPassword: q["obfs-password"]?.nonEmpty,
            upMbps: q["upmbps"].flatMap(Int.init),
            downMbps: q["downmbps"].flatMap(Int.init),
            subscriptionId: subscriptionId
        )
    }

    // MARK: - TUIC

    private static func parseTUIC(_ uri: String, subscriptionId: UUID?) -> ProxyNode? {
        let (main, fragmentRemark) = splitURIFragment(uri)
        guard let comps = URLComponents(string: main),
              let host = comps.host?.nonEmpty,
              let port = comps.port, (1...65535).contains(port),
              let uuid = comps.user?.nonEmpty
        else { return nil }

        let q = queryMap(comps)
        let remark = fragmentRemark ?? "\(host):\(port)"

        return ProxyNode(
            name: remark,
            protocolType: .tuic,
            server: host,
            port: port,
            uuid: uuid,
            password: comps.password?.nonEmpty,
            tlsMode: .tls,
            sni: q["sni"]?.nonEmpty ?? host,
            alpn: splitCSV(q["alpn"]),
            allowInsecure: isTruthy(q["allow_insecure"] ?? q["insecure"]),
            congestionControl: q["congestion_control"]?.nonEmpty ?? "bbr",
            subscriptionId: subscriptionId
        )
    }

    // MARK: - WireGuard (URI & .conf)

    private static func looksLikeWireGuardConf(_ text: String) -> Bool {
        var hasInterface = false
        var hasPeer = false
        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed == "[interface]" { hasInterface = true }
            if trimmed == "[peer]" { hasPeer = true }
            if hasInterface && hasPeer { return true }
        }
        return false
    }

    public static func parseWireGuardConf(_ text: String, subscriptionId: UUID? = nil, defaultName: String? = nil) -> [ProxyNode] {
        enum Section {
            case preamble
            case interface
            case peer
        }

        struct PeerRecord {
            var publicKey: String?
            var presharedKey: String?
            var allowedIPs: [String] = []
            var endpoint: String?
            var keepalive: Int?
            var reserved: [Int] = []
            var commentName: String?
        }

        var section: Section = .preamble
        var preambleName: String?
        var privateKey: String?
        var localAddresses: [String] = []
        var dnsServers: [String] = []
        var mtu: Int?
        var interfaceReserved: [Int] = []
        var peers: [PeerRecord] = []

        func parseCommentDirective(_ commentBody: String) -> (reserved: [Int]?, name: String?) {
            let body = commentBody.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return (nil, nil) }
            if let eq = body.firstIndex(of: "=") {
                let k = body[..<eq].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let v = body[body.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if k == "reserved" {
                    let parsed = WireGuardHelper.parseReserved(v)
                    return (parsed.count == 3 ? parsed : nil, nil)
                }
                if k == "name" || k == "remark" || k == "remarks" {
                    return (nil, v.nonEmpty)
                }
            }
            if let colon = body.firstIndex(of: ":") {
                let k = body[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let v = body[body.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if k == "name" || k == "remark" || k == "remarks" {
                    return (nil, v.nonEmpty)
                }
            }
            // Plain comment title line (avoid decorative separators or generator headers)
            let lower = body.lowercased()
            if !lower.hasPrefix("---") && !lower.hasPrefix("===") && !lower.hasPrefix("generated") {
                return (nil, body)
            }
            return (nil, nil)
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if trimmed.hasPrefix("#") || trimmed.hasPrefix(";") {
                let commentBody = String(trimmed.dropFirst())
                let directive = parseCommentDirective(commentBody)
                switch section {
                case .preamble:
                    if preambleName == nil, let name = directive.name {
                        preambleName = name
                    }
                case .interface:
                    if let res = directive.reserved {
                        interfaceReserved = res
                    }
                case .peer:
                    if !peers.isEmpty {
                        if let res = directive.reserved {
                            peers[peers.count - 1].reserved = res
                        } else if peers[peers.count - 1].commentName == nil, let name = directive.name {
                            peers[peers.count - 1].commentName = name
                        }
                    }
                }
                continue
            }

            let lower = trimmed.lowercased()
            if lower == "[interface]" {
                section = .interface
                continue
            } else if lower == "[peer]" {
                section = .peer
                peers.append(PeerRecord())
                continue
            } else if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                section = .preamble
                continue
            }

            guard let eqIdx = trimmed.firstIndex(of: "=") else { continue }
            let key = trimmed[..<eqIdx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var value = String(trimmed[trimmed.index(after: eqIdx)...])
            // Strip inline comments (# or ;) without affecting Base64 (+, /, =)
            if let hashIdx = value.firstIndex(of: "#") {
                value = String(value[..<hashIdx])
            }
            if let semiIdx = value.firstIndex(of: ";") {
                value = String(value[..<semiIdx])
            }
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }

            switch section {
            case .preamble:
                break
            case .interface:
                switch key {
                case "privatekey":
                    privateKey = WireGuardHelper.canonicalKey(value) ?? value
                case "address":
                    for cidr in WireGuardHelper.parseCIDRList(value) where !localAddresses.contains(cidr) {
                        localAddresses.append(cidr)
                    }
                case "dns":
                    for item in WireGuardHelper.parseStringList(value) where !dnsServers.contains(item) {
                        dnsServers.append(item)
                    }
                case "mtu":
                    if let m = Int(value), m > 0 { mtu = m }
                case "reserved":
                    let res = WireGuardHelper.parseReserved(value)
                    if res.count == 3 { interfaceReserved = res }
                default:
                    break
                }
            case .peer:
                guard !peers.isEmpty else { continue }
                let idx = peers.count - 1
                switch key {
                case "publickey":
                    peers[idx].publicKey = WireGuardHelper.canonicalKey(value) ?? value
                case "presharedkey":
                    peers[idx].presharedKey = WireGuardHelper.canonicalKey(value) ?? value
                case "allowedips":
                    for cidr in WireGuardHelper.parseCIDRList(value) where !peers[idx].allowedIPs.contains(cidr) {
                        peers[idx].allowedIPs.append(cidr)
                    }
                case "endpoint":
                    peers[idx].endpoint = value
                case "persistentkeepalive":
                    if let ka = Int(value), ka >= 0 { peers[idx].keepalive = ka }
                case "reserved":
                    let res = WireGuardHelper.parseReserved(value)
                    if res.count == 3 { peers[idx].reserved = res }
                default:
                    break
                }
            }
        }

        guard let validPrivateKey = WireGuardHelper.canonicalKey(privateKey) else {
            return []
        }

        var nodes: [ProxyNode] = []
        let baseName = defaultName?.nonEmpty ?? preambleName

        for (index, peer) in peers.enumerated() {
            guard let validPublicKey = WireGuardHelper.canonicalKey(peer.publicKey),
                  let endpointStr = peer.endpoint,
                  let (host, port) = splitHostPort(endpointStr)
            else { continue }

            let psk = peer.presharedKey.flatMap { WireGuardHelper.canonicalKey($0) }
            let resolvedReserved = peer.reserved.count == 3 ? peer.reserved : interfaceReserved
            let nodeName: String = {
                if peers.count == 1 {
                    return baseName ?? peer.commentName ?? "WireGuard (\(host))"
                }
                if let peerName = peer.commentName {
                    return peerName
                }
                if let baseName {
                    return "\(baseName) #\(index + 1)"
                }
                return "WireGuard (\(host))"
            }()

            nodes.append(
                ProxyNode(
                    name: nodeName,
                    protocolType: .wireguard,
                    server: host,
                    port: port,
                    wireguardPrivateKey: validPrivateKey,
                    wireguardPublicKey: validPublicKey,
                    wireguardPresharedKey: psk,
                    wireguardLocalAddresses: localAddresses,
                    wireguardAllowedIPs: peer.allowedIPs,
                    wireguardMTU: mtu,
                    wireguardReserved: resolvedReserved,
                    wireguardKeepalive: peer.keepalive,
                    wireguardDNS: dnsServers,
                    subscriptionId: subscriptionId
                )
            )
        }

        return nodes
    }

    private static func parseWireGuardURI(_ uri: String, subscriptionId: UUID?) -> ProxyNode? {
        let lower = uri.lowercased()
        let prefixLen = lower.hasPrefix("wireguard://") ? "wireguard://".count : "wg://".count
        var remainder = String(uri.dropFirst(prefixLen))

        var fragment: String?
        if let hashIdx = remainder.firstIndex(of: "#") {
            fragment = decodeFragment(String(remainder[remainder.index(after: hashIdx)...]))
            remainder = String(remainder[..<hashIdx])
        }

        var queryItems: [String: String] = [:]
        if let qIdx = remainder.firstIndex(of: "?") {
            let queryStr = String(remainder[remainder.index(after: qIdx)...])
            remainder = String(remainder[..<qIdx])
            for pair in queryStr.split(separator: "&", omittingEmptySubsequences: true) {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard let rawKey = kv.first else { continue }
                let key = (String(rawKey).removingPercentEncoding ?? String(rawKey)).lowercased()
                let rawVal = kv.count > 1 ? String(kv[1]) : ""
                let val = rawVal.removingPercentEncoding ?? rawVal
                queryItems[key] = val
            }
        }

        // Split userinfo@host:port using last '@' so unencoded '/' or '+' in Base64 PrivateKey never breaks parsing
        var userPrivateKey: String?
        var hostPortPart = remainder
        if let atIdx = remainder.lastIndex(of: "@") {
            let rawUser = String(remainder[..<atIdx])
            userPrivateKey = rawUser.removingPercentEncoding ?? rawUser
            hostPortPart = String(remainder[remainder.index(after: atIdx)...])
        }
        while hostPortPart.hasSuffix("/") {
            hostPortPart.removeLast()
        }

        guard let (host, port) = splitHostPort(hostPortPart) else { return nil }

        let rawPriv = userPrivateKey?.nonEmpty
            ?? queryItems["privatekey"]?.nonEmpty
            ?? queryItems["private_key"]?.nonEmpty
            ?? queryItems["secretkey"]?.nonEmpty
        let rawPub = queryItems["publickey"]?.nonEmpty
            ?? queryItems["public_key"]?.nonEmpty
            ?? queryItems["pbk"]?.nonEmpty
            ?? queryItems["peer_public_key"]?.nonEmpty
        guard let privateKey = WireGuardHelper.canonicalKey(rawPriv),
              let publicKey = WireGuardHelper.canonicalKey(rawPub)
        else { return nil }

        let rawPsk = queryItems["presharedkey"]?.nonEmpty
            ?? queryItems["pre_shared_key"]?.nonEmpty
            ?? queryItems["psk"]?.nonEmpty
        let psk = rawPsk.flatMap { WireGuardHelper.canonicalKey($0) }

        var localAddresses = WireGuardHelper.parseCIDRList(
            queryItems["address"] ?? queryItems["ip"] ?? queryItems["local_address"] ?? queryItems["localaddress"]
        )
        if let ipv6 = queryItems["ipv6"]?.nonEmpty {
            for cidr in WireGuardHelper.parseCIDRList(ipv6) where !localAddresses.contains(cidr) {
                localAddresses.append(cidr)
            }
        }
        let allowedIPs = WireGuardHelper.parseCIDRList(queryItems["allowedips"] ?? queryItems["allowed_ips"])
        let reserved = WireGuardHelper.parseReserved(queryItems["reserved"])
        let mtu = queryItems["mtu"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
        let keepalive = (queryItems["keepalive"] ?? queryItems["persistent_keepalive"] ?? queryItems["persistent_keepalive_interval"])
            .flatMap(Int.init)
            .flatMap { $0 > 0 ? $0 : nil }
        let dns = WireGuardHelper.parseStringList(queryItems["dns"])

        return ProxyNode(
            name: fragment ?? "WireGuard (\(host))",
            protocolType: .wireguard,
            server: host,
            port: port,
            wireguardPrivateKey: privateKey,
            wireguardPublicKey: publicKey,
            wireguardPresharedKey: psk,
            wireguardLocalAddresses: localAddresses,
            wireguardAllowedIPs: allowedIPs,
            wireguardMTU: mtu,
            wireguardReserved: reserved,
            wireguardKeepalive: keepalive,
            wireguardDNS: dns,
            subscriptionId: subscriptionId
        )
    }

    // MARK: - SOCKS

    private static func parseSocks(_ uri: String, subscriptionId: UUID?) -> ProxyNode? {
        let (main, fragmentRemark) = splitURIFragment(uri)
        guard let comps = URLComponents(string: main),
              let host = comps.host?.nonEmpty,
              let port = comps.port, (1...65535).contains(port)
        else { return nil }
        let remark = fragmentRemark ?? "\(host):\(port)"
        return ProxyNode(
            name: remark,
            protocolType: .socks,
            server: host,
            port: port,
            password: comps.password?.nonEmpty,
            username: comps.user?.nonEmpty,
            subscriptionId: subscriptionId
        )
    }

    // MARK: - Export Share Link

    public static func exportURI(for node: ProxyNode) -> String {
        let encodedName = node.displayName.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? node.displayName
        switch node.protocolType {
        case .vless:
            var comps = URLComponents()
            comps.scheme = "vless"
            comps.user = node.uuid ?? ""
            comps.host = node.server
            comps.port = node.port
            var items: [URLQueryItem] = [
                URLQueryItem(name: "encryption", value: node.security ?? "none"),
                URLQueryItem(name: "security", value: node.tlsMode.rawValue),
                URLQueryItem(name: "type", value: node.transport == .raw ? "tcp" : node.transport.rawValue)
            ]
            if let flow = node.flow?.nonEmpty { items.append(URLQueryItem(name: "flow", value: flow)) }
            if let sni = node.sni?.nonEmpty { items.append(URLQueryItem(name: "sni", value: sni)) }
            if let fp = node.fingerprint?.nonEmpty { items.append(URLQueryItem(name: "fp", value: fp)) }
            if let pbk = node.realityPublicKey?.nonEmpty { items.append(URLQueryItem(name: "pbk", value: pbk)) }
            if let sid = node.realityShortId?.nonEmpty { items.append(URLQueryItem(name: "sid", value: sid)) }
            if let path = node.wsPath?.nonEmpty ?? node.httpPath?.nonEmpty { items.append(URLQueryItem(name: "path", value: path)) }
            if let host = node.wsHost?.nonEmpty ?? node.httpHost?.nonEmpty { items.append(URLQueryItem(name: "host", value: host)) }
            if let svc = node.grpcServiceName?.nonEmpty { items.append(URLQueryItem(name: "serviceName", value: svc)) }
            if !node.alpn.isEmpty { items.append(URLQueryItem(name: "alpn", value: node.alpn.joined(separator: ","))) }
            if node.allowInsecure { items.append(URLQueryItem(name: "allowInsecure", value: "1")) }
            comps.queryItems = items
            return (comps.string ?? "") + "#\(encodedName)"

        case .vmess:
            var payload: [String: Any] = [
                "v": "2",
                "ps": node.displayName,
                "add": node.server,
                "port": node.port,
                "id": node.uuid ?? "",
                "aid": node.alterId ?? 0,
                "scy": node.security ?? "auto",
                "net": node.transport == .raw ? "tcp" : node.transport.rawValue,
                "type": "none",
                "host": node.wsHost ?? node.httpHost ?? "",
                "path": node.wsPath ?? node.httpPath ?? node.grpcServiceName ?? "",
                "tls": node.tlsMode == .tls ? "tls" : "",
                "sni": node.sni ?? ""
            ]
            if let fp = node.fingerprint?.nonEmpty { payload["fp"] = fp }
            if !node.alpn.isEmpty { payload["alpn"] = node.alpn.joined(separator: ",") }
            if node.allowInsecure { payload["skip-cert-verify"] = true }
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                return "vmess://\(data.base64EncodedString())"
            }
            return ""

        case .trojan:
            var comps = URLComponents()
            comps.scheme = "trojan"
            comps.user = node.password ?? ""
            comps.host = node.server
            comps.port = node.port
            var items: [URLQueryItem] = [
                URLQueryItem(name: "security", value: node.tlsMode.rawValue),
                URLQueryItem(name: "type", value: node.transport == .raw ? "tcp" : node.transport.rawValue)
            ]
            if let sni = node.sni?.nonEmpty { items.append(URLQueryItem(name: "sni", value: sni)) }
            if let fp = node.fingerprint?.nonEmpty { items.append(URLQueryItem(name: "fp", value: fp)) }
            if let pbk = node.realityPublicKey?.nonEmpty { items.append(URLQueryItem(name: "pbk", value: pbk)) }
            if let sid = node.realityShortId?.nonEmpty { items.append(URLQueryItem(name: "sid", value: sid)) }
            if let path = node.wsPath?.nonEmpty ?? node.httpPath?.nonEmpty { items.append(URLQueryItem(name: "path", value: path)) }
            if let host = node.wsHost?.nonEmpty ?? node.httpHost?.nonEmpty { items.append(URLQueryItem(name: "host", value: host)) }
            if let svc = node.grpcServiceName?.nonEmpty { items.append(URLQueryItem(name: "serviceName", value: svc)) }
            if !node.alpn.isEmpty { items.append(URLQueryItem(name: "alpn", value: node.alpn.joined(separator: ","))) }
            if node.allowInsecure { items.append(URLQueryItem(name: "allowInsecure", value: "1")) }
            comps.queryItems = items
            return (comps.string ?? "") + "#\(encodedName)"

        case .shadowsocks:
            let cred = "\(node.method ?? "aes-256-gcm"):\(node.password ?? "")"
            let encodedCred = Data(cred.utf8).base64EncodedString()
            let endpoint = WireGuardHelper.formatEndpoint(host: node.server, port: node.port)
            return "ss://\(encodedCred)@\(endpoint)#\(encodedName)"

        case .hysteria2:
            var comps = URLComponents()
            comps.scheme = "hysteria2"
            comps.user = node.password ?? ""
            comps.host = node.server
            comps.port = node.port
            var items: [URLQueryItem] = []
            if let sni = node.sni?.nonEmpty { items.append(URLQueryItem(name: "sni", value: sni)) }
            if !node.alpn.isEmpty { items.append(URLQueryItem(name: "alpn", value: node.alpn.joined(separator: ","))) }
            if node.allowInsecure { items.append(URLQueryItem(name: "insecure", value: "1")) }
            if let obfs = node.obfsType?.nonEmpty { items.append(URLQueryItem(name: "obfs", value: obfs)) }
            if let obfsPw = node.obfsPassword?.nonEmpty { items.append(URLQueryItem(name: "obfs-password", value: obfsPw)) }
            if let up = node.upMbps, up > 0 { items.append(URLQueryItem(name: "upmbps", value: String(up))) }
            if let down = node.downMbps, down > 0 { items.append(URLQueryItem(name: "downmbps", value: String(down))) }
            if !items.isEmpty { comps.queryItems = items }
            return (comps.string ?? "") + "#\(encodedName)"

        case .tuic:
            var comps = URLComponents()
            comps.scheme = "tuic"
            comps.user = node.uuid ?? ""
            comps.password = node.password
            comps.host = node.server
            comps.port = node.port
            var items: [URLQueryItem] = []
            if let sni = node.sni?.nonEmpty { items.append(URLQueryItem(name: "sni", value: sni)) }
            if !node.alpn.isEmpty { items.append(URLQueryItem(name: "alpn", value: node.alpn.joined(separator: ","))) }
            if node.allowInsecure { items.append(URLQueryItem(name: "allow_insecure", value: "1")) }
            if let cc = node.congestionControl?.nonEmpty { items.append(URLQueryItem(name: "congestion_control", value: cc)) }
            if !items.isEmpty { comps.queryItems = items }
            return (comps.string ?? "") + "#\(encodedName)"

        case .wireguard:
            let priv = percentEncodeWireGuardComponent(node.wireguardPrivateKey ?? "")
            let endpoint = WireGuardHelper.formatEndpoint(host: node.server, port: node.port)
            var params: [(String, String)] = []
            if let pub = node.wireguardPublicKey?.nonEmpty {
                params.append(("publickey", pub))
            }
            if !node.wireguardLocalAddresses.isEmpty {
                params.append(("address", node.wireguardLocalAddresses.joined(separator: ",")))
            }
            if let psk = node.wireguardPresharedKey?.nonEmpty {
                params.append(("presharedkey", psk))
            }
            if let mtu = node.wireguardMTU, mtu > 0 {
                params.append(("mtu", String(mtu)))
            }
            if node.wireguardReserved.count == 3 {
                params.append(("reserved", WireGuardHelper.formatReserved(node.wireguardReserved)))
            }
            if let ka = node.wireguardKeepalive, ka > 0 {
                params.append(("keepalive", String(ka)))
            }
            if !node.wireguardAllowedIPs.isEmpty && node.wireguardAllowedIPs != WireGuardHelper.defaultAllowedIPs {
                params.append(("allowedips", node.wireguardAllowedIPs.joined(separator: ",")))
            }
            if !node.wireguardDNS.isEmpty {
                params.append(("dns", node.wireguardDNS.joined(separator: ",")))
            }
            let query = params
                .map { "\($0.0)=\(percentEncodeWireGuardComponent($0.1))" }
                .joined(separator: "&")
            let querySuffix = query.isEmpty ? "" : "?\(query)"
            return "wireguard://\(priv)@\(endpoint)\(querySuffix)#\(encodedName)"

        case .socks, .http:
            let scheme = node.protocolType == .socks ? "socks5" : "http"
            let endpoint = WireGuardHelper.formatEndpoint(host: node.server, port: node.port)
            let userInfo: String
            if let user = node.username?.nonEmpty {
                let encodedUser = user.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? user
                if let pw = node.password?.nonEmpty {
                    let encodedPw = pw.addingPercentEncoding(withAllowedCharacters: .urlPasswordAllowed) ?? pw
                    userInfo = "\(encodedUser):\(encodedPw)@"
                } else {
                    userInfo = "\(encodedUser)@"
                }
            } else {
                userInfo = ""
            }
            return "\(scheme)://\(userInfo)\(endpoint)#\(encodedName)"
        }
    }

    /// Exports a WireGuard node as a standard `.conf` file compatible with official WireGuard clients.
    public static func exportWireGuardConf(for node: ProxyNode) -> String {
        guard node.protocolType == .wireguard else { return "" }
        var lines: [String] = []
        lines.append("# \(node.displayName)")
        lines.append("[Interface]")
        if let priv = node.wireguardPrivateKey?.nonEmpty {
            lines.append("PrivateKey = \(priv)")
        }
        if !node.wireguardLocalAddresses.isEmpty {
            lines.append("Address = \(node.wireguardLocalAddresses.joined(separator: ", "))")
        }
        if !node.wireguardDNS.isEmpty {
            lines.append("DNS = \(node.wireguardDNS.joined(separator: ", "))")
        }
        if let mtu = node.wireguardMTU, mtu > 0 {
            lines.append("MTU = \(mtu)")
        }
        lines.append("")
        lines.append("[Peer]")
        if let pub = node.wireguardPublicKey?.nonEmpty {
            lines.append("PublicKey = \(pub)")
        }
        if let psk = node.wireguardPresharedKey?.nonEmpty {
            lines.append("PresharedKey = \(psk)")
        }
        let allowed = node.wireguardAllowedIPs.isEmpty ? WireGuardHelper.defaultAllowedIPs : node.wireguardAllowedIPs
        lines.append("AllowedIPs = \(allowed.joined(separator: ", "))")
        lines.append("Endpoint = \(WireGuardHelper.formatEndpoint(host: node.server, port: node.port))")
        if let ka = node.wireguardKeepalive, ka > 0 {
            lines.append("PersistentKeepalive = \(ka)")
        }
        if node.wireguardReserved.count == 3 {
            lines.append("# Reserved = \(WireGuardHelper.formatReserved(node.wireguardReserved))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static let wireGuardStrictAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    private static func percentEncodeWireGuardComponent(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: wireGuardStrictAllowed) ?? raw
    }

    // MARK: - Lightweight Clash YAML Parser

    private static func parseClashYAML(_ yaml: String, subscriptionId: UUID?) -> [ProxyNode] {
        var nodes: [ProxyNode] = []
        let lines = yaml.components(separatedBy: .newlines)
        var inProxies = false
        var currentDict: [String: String] = [:]
        var itemIndent: Int?
        var pendingListKey: String?
        var nestedStack: [(indent: Int, key: String)] = []

        func flushCurrent() {
            guard !currentDict.isEmpty else { return }
            if let node = buildClashNode(from: currentDict, subscriptionId: subscriptionId) {
                nodes.append(node)
            }
            currentDict = [:]
            pendingListKey = nil
            nestedStack = []
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let indent = rawLine.prefix { $0 == " " || $0 == "\t" }.count

            if !rawLine.hasPrefix(" ") && !rawLine.hasPrefix("\t") && !rawLine.hasPrefix("-") {
                if trimmed.hasPrefix("proxies:") {
                    inProxies = true
                    itemIndent = nil
                    continue
                } else if inProxies {
                    flushCurrent()
                    inProxies = false
                    itemIndent = nil
                    continue
                }
            }

            guard inProxies else { continue }

            // Inline flow style: - { name: ..., type: ..., server: ..., port: ... }
            if trimmed.hasPrefix("- {") || trimmed.hasPrefix("-{") {
                flushCurrent()
                itemIndent = indent
                if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}") {
                    let inner = String(trimmed[trimmed.index(after: start)..<end])
                    let map = parseFlowMap(inner)
                    if let node = buildClashNode(from: map, subscriptionId: subscriptionId) {
                        nodes.append(node)
                    }
                }
                continue
            }

            // Block list style: - name: ... OR nested sequence item under a key (e.g. allowed-ips: / reserved: / peers:)
            if trimmed.hasPrefix("- ") {
                let rest = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if let listKey = pendingListKey, let baseIndent = itemIndent, indent > baseIndent {
                    if listKey == "peers" {
                        if let (k, v) = splitKeyValue(rest), !v.isEmpty, currentDict[k] == nil {
                            currentDict[k] = v
                        }
                    } else {
                        let cleanItem = rest.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                        if let existing = currentDict[listKey], !existing.isEmpty {
                            currentDict[listKey] = "\(existing),\(cleanItem)"
                        } else {
                            currentDict[listKey] = cleanItem
                        }
                    }
                    continue
                }
                flushCurrent()
                itemIndent = indent
                if let (k, v) = splitKeyValue(rest) {
                    if v.isEmpty {
                        pendingListKey = k
                    } else {
                        currentDict[k] = v
                        pendingListKey = nil
                    }
                }
            } else if let (k, v) = splitKeyValue(trimmed) {
                while let last = nestedStack.last, indent <= last.indent {
                    nestedStack.removeLast()
                }
                if v.isEmpty {
                    pendingListKey = k
                    nestedStack.append((indent: indent, key: k))
                } else {
                    if pendingListKey != "peers" || (itemIndent.map { indent <= $0 + 2 } ?? true) {
                        pendingListKey = nil
                    }
                    let fullKey = nestedStack.isEmpty
                        ? k
                        : (nestedStack.map(\.key) + [k]).joined(separator: ".")
                    if currentDict[fullKey] == nil {
                        currentDict[fullKey] = v
                    }
                    if !nestedStack.isEmpty && currentDict[k] == nil {
                        currentDict[k] = v
                    }
                }
            }
        }
        flushCurrent()
        return nodes
    }

    private static func parseFlowMap(_ inner: String) -> [String: String] {
        var result: [String: String] = [:]
        var token = ""
        var depth = 0
        var inQuote: Character?
        var parts: [String] = []

        for ch in inner {
            if let q = inQuote {
                if ch == q { inQuote = nil }
                token.append(ch)
            } else {
                if ch == "\"" || ch == "'" {
                    inQuote = ch
                    token.append(ch)
                } else if ch == "{" || ch == "[" {
                    depth += 1
                    token.append(ch)
                } else if ch == "}" || ch == "]" {
                    depth = max(0, depth - 1)
                    token.append(ch)
                } else if ch == "," && depth == 0 {
                    parts.append(token)
                    token = ""
                } else {
                    token.append(ch)
                }
            }
        }
        if !token.isEmpty { parts.append(token) }

        for part in parts {
            if let (k, v) = splitKeyValue(part) {
                if v.hasPrefix("{") && v.hasSuffix("}") {
                    let nested = parseFlowMap(String(v.dropFirst().dropLast()))
                    for (nk, nv) in nested {
                        result["\(k).\(nk)"] = nv
                    }
                } else {
                    result[k] = v
                }
            }
        }
        return result
    }

    private static func splitKeyValue(_ s: String) -> (String, String)? {
        guard let colon = s.firstIndex(of: ":") else { return nil }
        let key = s[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var val = s[s.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
        if (val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2)
            || (val.hasPrefix("'") && val.hasSuffix("'") && val.count >= 2) {
            val = String(val.dropFirst().dropLast())
        } else if val.hasPrefix("#") {
            val = ""
        } else if !val.hasPrefix("{") {
            if let commentRange = val.range(of: " #") ?? val.range(of: "\t#") {
                val = val[..<commentRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard !key.isEmpty else { return nil }
        return (key, val)
    }

    private static func parseClashMbps(_ raw: String?) -> Int? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let digits = raw.prefix { $0.isNumber }
        guard let value = Int(digits), value > 0 else { return nil }
        return value
    }

    private static func buildClashNode(from map: [String: String], subscriptionId: UUID?) -> ProxyNode? {
        guard let type = map["type"]?.lowercased(),
              let server = map["server"]?.nonEmpty,
              let port = map["port"].flatMap(Int.init), (1...65535).contains(port)
        else { return nil }

        let name = map["name"]?.nonEmpty ?? "\(server):\(port)"
        let insecure = isTruthy(map["skip-cert-verify"])
        let alpn = WireGuardHelper.parseStringList(map["alpn"])

        switch type {
        case "ss", "shadowsocks":
            return ProxyNode(
                name: name,
                protocolType: .shadowsocks,
                server: server,
                port: port,
                password: map["password"]?.nonEmpty,
                method: map["cipher"]?.nonEmpty,
                subscriptionId: subscriptionId
            )
        case "vmess":
            let tls = isTruthy(map["tls"])
            let transport = TransportType.from(map["network"])
            return ProxyNode(
                name: name,
                protocolType: .vmess,
                server: server,
                port: port,
                uuid: map["uuid"]?.nonEmpty,
                alterId: map["alterid"].flatMap(Int.init) ?? 0,
                security: map["cipher"]?.nonEmpty ?? "auto",
                transport: transport,
                wsPath: (transport == .ws || transport == .httpupgrade) ? (map["ws-opts.path"]?.nonEmpty ?? map["path"]?.nonEmpty) : nil,
                wsHost: (transport == .ws || transport == .httpupgrade) ? map["ws-opts.headers.host"]?.nonEmpty : nil,
                grpcServiceName: transport == .grpc ? map["grpc-opts.grpc-service-name"]?.nonEmpty : nil,
                tlsMode: tls ? .tls : .none,
                sni: map["servername"]?.nonEmpty ?? map["sni"]?.nonEmpty,
                alpn: alpn,
                fingerprint: map["client-fingerprint"]?.nonEmpty,
                allowInsecure: insecure,
                subscriptionId: subscriptionId
            )
        case "vless":
            let hasReality = map["reality-opts.public-key"]?.nonEmpty != nil
            let tlsMode: TLSMode = hasReality ? .reality : (isTruthy(map["tls"]) ? .tls : .none)
            let transport = TransportType.from(map["network"])
            return ProxyNode(
                name: name,
                protocolType: .vless,
                server: server,
                port: port,
                uuid: map["uuid"]?.nonEmpty,
                flow: map["flow"]?.nonEmpty,
                transport: transport,
                wsPath: (transport == .ws || transport == .httpupgrade) ? (map["ws-opts.path"]?.nonEmpty ?? map["path"]?.nonEmpty) : nil,
                wsHost: (transport == .ws || transport == .httpupgrade) ? map["ws-opts.headers.host"]?.nonEmpty : nil,
                grpcServiceName: transport == .grpc ? map["grpc-opts.grpc-service-name"]?.nonEmpty : nil,
                tlsMode: tlsMode,
                sni: map["servername"]?.nonEmpty ?? map["sni"]?.nonEmpty,
                alpn: alpn,
                fingerprint: map["client-fingerprint"]?.nonEmpty,
                allowInsecure: insecure,
                realityPublicKey: map["reality-opts.public-key"]?.nonEmpty,
                realityShortId: map["reality-opts.short-id"]?.nonEmpty,
                subscriptionId: subscriptionId
            )
        case "trojan":
            let transport = TransportType.from(map["network"])
            return ProxyNode(
                name: name,
                protocolType: .trojan,
                server: server,
                port: port,
                password: map["password"]?.nonEmpty,
                transport: transport,
                wsPath: (transport == .ws || transport == .httpupgrade) ? map["ws-opts.path"]?.nonEmpty : nil,
                wsHost: (transport == .ws || transport == .httpupgrade) ? map["ws-opts.headers.host"]?.nonEmpty : nil,
                grpcServiceName: transport == .grpc ? map["grpc-opts.grpc-service-name"]?.nonEmpty : nil,
                tlsMode: .tls,
                sni: map["sni"]?.nonEmpty ?? map["servername"]?.nonEmpty ?? server,
                alpn: alpn,
                fingerprint: map["client-fingerprint"]?.nonEmpty,
                allowInsecure: insecure,
                subscriptionId: subscriptionId
            )
        case "hysteria2":
            return ProxyNode(
                name: name,
                protocolType: .hysteria2,
                server: server,
                port: port,
                password: map["password"]?.nonEmpty,
                tlsMode: .tls,
                sni: map["sni"]?.nonEmpty ?? server,
                alpn: alpn,
                allowInsecure: insecure,
                obfsType: map["obfs"]?.nonEmpty,
                obfsPassword: map["obfs-password"]?.nonEmpty,
                upMbps: parseClashMbps(map["up"]),
                downMbps: parseClashMbps(map["down"]),
                subscriptionId: subscriptionId
            )
        case "tuic":
            return ProxyNode(
                name: name,
                protocolType: .tuic,
                server: server,
                port: port,
                uuid: map["uuid"]?.nonEmpty,
                password: map["password"]?.nonEmpty,
                tlsMode: .tls,
                sni: map["sni"]?.nonEmpty ?? server,
                alpn: alpn,
                allowInsecure: insecure,
                congestionControl: map["congestion-controller"]?.nonEmpty ?? map["congestion-control"]?.nonEmpty ?? "bbr",
                subscriptionId: subscriptionId
            )
        case "socks5", "socks":
            return ProxyNode(
                name: name,
                protocolType: .socks,
                server: server,
                port: port,
                password: map["password"]?.nonEmpty,
                username: map["username"]?.nonEmpty,
                subscriptionId: subscriptionId
            )
        case "http":
            return ProxyNode(
                name: name,
                protocolType: .http,
                server: server,
                port: port,
                password: map["password"]?.nonEmpty,
                username: map["username"]?.nonEmpty,
                tlsMode: isTruthy(map["tls"]) ? .tls : .none,
                sni: map["sni"]?.nonEmpty,
                allowInsecure: insecure,
                subscriptionId: subscriptionId
            )
        case "wireguard", "wg":
            guard let priv = WireGuardHelper.canonicalKey(map["private-key"] ?? map["private_key"]),
                  let pub = WireGuardHelper.canonicalKey(map["public-key"] ?? map["public_key"])
            else { return nil }
            let psk = WireGuardHelper.canonicalKey(map["pre-shared-key"] ?? map["preshared-key"] ?? map["pre_shared_key"])
            var localAddrs = WireGuardHelper.parseCIDRList(map["ip"] ?? map["address"] ?? map["local-address"])
            if let v6 = map["ipv6"]?.nonEmpty {
                for cidr in WireGuardHelper.parseCIDRList(v6) where !localAddrs.contains(cidr) {
                    localAddrs.append(cidr)
                }
            }
            let allowedIPs = WireGuardHelper.parseCIDRList(map["allowed-ips"] ?? map["allowed_ips"])
            let reserved = WireGuardHelper.parseReserved(map["reserved"])
            let mtu = map["mtu"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
            let keepalive = (map["persistent-keepalive"] ?? map["keepalive"]).flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
            let dns = WireGuardHelper.parseStringList(map["dns"])
            return ProxyNode(
                name: name,
                protocolType: .wireguard,
                server: server,
                port: port,
                wireguardPrivateKey: priv,
                wireguardPublicKey: pub,
                wireguardPresharedKey: psk,
                wireguardLocalAddresses: localAddrs,
                wireguardAllowedIPs: allowedIPs,
                wireguardMTU: mtu,
                wireguardReserved: reserved,
                wireguardKeepalive: keepalive,
                wireguardDNS: dns,
                subscriptionId: subscriptionId
            )
        default:
            return nil
        }
    }

    // MARK: - Helpers

    private static func splitLines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func queryMap(_ comps: URLComponents) -> [String: String] {
        var map: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            map[item.name] = item.value ?? ""
        }
        return map
    }

    private static func decodeFragment(_ fragment: String?) -> String? {
        guard let raw = fragment?.nonEmpty else { return nil }
        return raw.removingPercentEncoding?.nonEmpty ?? raw
    }

    private static func splitCSV(_ raw: String?) -> [String] {
        guard let raw = raw?.nonEmpty else { return [] }
        return raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func isTruthy(_ raw: String?) -> Bool {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return false }
        return s == "1" || s == "true" || s == "yes"
    }

    private static func splitHostPort(_ str: String) -> (String, Int)? {
        // Handle IPv6 [::1]:443
        if str.hasPrefix("["), let closeBracket = str.firstIndex(of: "]") {
            let host = String(str[str.index(after: str.startIndex)..<closeBracket])
            let after = str[str.index(after: closeBracket)...]
            guard after.hasPrefix(":"), let port = Int(after.dropFirst()), (1...65535).contains(port) else { return nil }
            return (host, port)
        }
        guard let colon = str.lastIndex(of: ":") else { return nil }
        let host = String(str[..<colon])
        let portStr = String(str[str.index(after: colon)...])
        guard !host.isEmpty, let port = Int(portStr), (1...65535).contains(port) else { return nil }
        return (host, port)
    }

    public static func decodeBase64Flexible(_ raw: String) -> String? {
        var cleaned = raw
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = cleaned.count % 4
        if remainder > 0 {
            cleaned += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func stringValue(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }
}
