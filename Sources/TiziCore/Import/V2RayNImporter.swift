import Foundation
import SQLite3

public struct V2RayNImportResult: Sendable {
    public let nodes: [ProxyNode]
    public let subscriptions: [SubscriptionItem]
    public let skippedCount: Int
}

public struct LocalEnvironmentInfo: Sendable {
    public let singBoxPath: String?
    public let singBoxVersion: String?
    public let rulesDirectory: String?
    public let v2rayNDatabasePath: String?
    public let v2rayNNodeCount: Int
    public let v2rayNSubCount: Int

    public init(
        singBoxPath: String?,
        singBoxVersion: String?,
        rulesDirectory: String?,
        v2rayNDatabasePath: String?,
        v2rayNNodeCount: Int,
        v2rayNSubCount: Int
    ) {
        self.singBoxPath = singBoxPath
        self.singBoxVersion = singBoxVersion
        self.rulesDirectory = rulesDirectory
        self.v2rayNDatabasePath = v2rayNDatabasePath
        self.v2rayNNodeCount = v2rayNNodeCount
        self.v2rayNSubCount = v2rayNSubCount
    }
}

public enum V2RayNImportError: LocalizedError, Sendable {
    case databaseNotFound(String)
    case openFailed(String)

    public var errorDescription: String? {
        switch self {
        case .databaseNotFound(let path):
            return L10n.tr("未找到本机 v2rayN 数据库：\(path)", "Local v2rayN database not found: \(path)")
        case .openFailed(let message):
            return L10n.tr("无法读取 v2rayN 数据库：\(message)", "Failed to read v2rayN database: \(message)")
        }
    }
}

public enum V2RayNImporter {
    public static var defaultDatabasePath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/Application Support/v2rayN/guiConfigs/guiNDB.db"
    }

    public static func detectEnvironment(singBoxPath: String? = nil, rulesDirectory: String? = nil) -> LocalEnvironmentInfo {
        let sbPath = AppResources.resolveSingBoxPath(customOverride: singBoxPath ?? "")
        let sbExists = !sbPath.isEmpty && FileManager.default.isExecutableFile(atPath: sbPath)
        let sbVersion = sbExists ? querySingBoxVersion(at: sbPath) : nil

        let rulesInfo = AppResources.activeRulesSourceDescription(customDirectory: rulesDirectory ?? "")

        let dbPath = defaultDatabasePath
        var nodeCount = 0
        var subCount = 0
        let dbExists = FileManager.default.fileExists(atPath: dbPath)
        if dbExists, let counts = readCounts(at: dbPath) {
            nodeCount = counts.nodes
            subCount = counts.subs
        }

        return LocalEnvironmentInfo(
            singBoxPath: sbExists ? sbPath : nil,
            singBoxVersion: sbVersion,
            rulesDirectory: rulesInfo.ready ? (rulesDirectory?.nonEmpty ?? AppResources.bundledRulesDirectory ?? AppResources.userRulesDirectory.path) : nil,
            v2rayNDatabasePath: dbExists ? dbPath : nil,
            v2rayNNodeCount: nodeCount,
            v2rayNSubCount: subCount
        )
    }

    public static func detectEnvironmentAsync(singBoxPath: String? = nil, rulesDirectory: String? = nil) async -> LocalEnvironmentInfo {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: detectEnvironment(singBoxPath: singBoxPath, rulesDirectory: rulesDirectory))
            }
        }
    }

    public static func querySingBoxVersion(at path: String) -> String? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = ["version"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if let text = String(data: data, encoding: .utf8),
               let firstLine = text.components(separatedBy: .newlines).first?.nonEmpty {
                return firstLine.replacingOccurrences(of: "sing-box version ", with: "")
            }
        } catch {
            return nil
        }
        return nil
    }

    public static func importFromLocalV2RayN(databasePath: String = defaultDatabasePath) throws -> V2RayNImportResult {
        guard FileManager.default.fileExists(atPath: databasePath) else {
            throw V2RayNImportError.databaseNotFound(databasePath)
        }

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(databasePath, &db, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error \(rc)"
            if let db { sqlite3_close(db) }
            throw V2RayNImportError.openFailed(msg)
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)

        // 1. Read subscriptions
        var subscriptions: [SubscriptionItem] = []
        var subIdMap: [String: UUID] = [:]

        let subSQL = "SELECT Id, Remarks, Url, UserAgent, Enabled, UpdateTime FROM SubItem ORDER BY Sort ASC"
        var subStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, subSQL, -1, &subStmt, nil) == SQLITE_OK, let subStmt {
            defer { sqlite3_finalize(subStmt) }
            while sqlite3_step(subStmt) == SQLITE_ROW {
                guard let extId = columnString(subStmt, 0)?.nonEmpty,
                      let url = columnString(subStmt, 2)?.nonEmpty
                else { continue }
                let remarks = columnString(subStmt, 1)?.nonEmpty ?? L10n.tr("v2rayN 订阅")
                let userAgent = columnString(subStmt, 3)?.nonEmpty
                let enabled = sqlite3_column_int(subStmt, 4) != 0
                let updateTime = sqlite3_column_int64(subStmt, 5)
                let updatedDate: Date? = updateTime > 0 ? Date(timeIntervalSince1970: TimeInterval(updateTime)) : nil

                let subUUID = UUID()
                subIdMap[extId] = subUUID
                subscriptions.append(
                    SubscriptionItem(
                        id: subUUID,
                        name: remarks,
                        url: url,
                        userAgent: userAgent,
                        lastUpdated: updatedDate,
                        nodeCount: 0,
                        isEnabled: enabled,
                        externalId: extId
                    )
                )
            }
        }

        // 2. Read nodes (ProfileItem)
        var nodes: [ProxyNode] = []
        var skipped = 0
        var subNodeCounts: [UUID: Int] = [:]

        let profileSQL = """
        SELECT
            IndexId, ConfigType, Subid, Remarks, Address, Port,
            Password, Username, Id, Security, AlterId, Flow,
            Network, HeaderType, RequestHost, Path,
            StreamSecurity, AllowInsecure, Sni, Alpn, Fingerprint,
            PublicKey, ShortId, ProtoExtra, TransportExtra
        FROM ProfileItem
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, profileSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw V2RayNImportError.openFailed(msg)
        }
        do {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                let indexId = columnString(stmt, 0)
                let configType = Int(sqlite3_column_int(stmt, 1))
                let subExtId = columnString(stmt, 2)?.nonEmpty
                let remarks = columnString(stmt, 3)?.nonEmpty
                guard let address = columnString(stmt, 4)?.nonEmpty else {
                    skipped += 1
                    continue
                }
                let port = Int(sqlite3_column_int(stmt, 5))
                guard port > 0 else {
                    skipped += 1
                    continue
                }

                guard let proto = mapConfigType(configType) else {
                    skipped += 1
                    continue
                }

                let passwordCol = columnString(stmt, 6)?.nonEmpty
                let usernameCol = columnString(stmt, 7)?.nonEmpty
                let idCol = columnString(stmt, 8)?.nonEmpty
                let securityCol = columnString(stmt, 9)?.nonEmpty
                let alterIdCol = sqlite3_column_type(stmt, 10) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 10))
                let flowCol = columnString(stmt, 11)?.nonEmpty
                let networkCol = columnString(stmt, 12)?.nonEmpty
                let requestHostCol = columnString(stmt, 14)?.nonEmpty
                let pathCol = columnString(stmt, 15)?.nonEmpty
                let streamSecurityCol = columnString(stmt, 16)?.nonEmpty
                let allowInsecureCol = columnString(stmt, 17)?.nonEmpty
                let sniCol = columnString(stmt, 18)?.nonEmpty
                let alpnCol = columnString(stmt, 19)?.nonEmpty
                let fingerprintCol = columnString(stmt, 20)?.nonEmpty
                let publicKeyCol = columnString(stmt, 21)?.nonEmpty
                let shortIdCol = columnString(stmt, 22)?.nonEmpty
                let protoExtra = parseJSONDict(columnString(stmt, 23))
                let transportExtra = parseJSONDict(columnString(stmt, 24))

                // v2rayN v7+ stores UUIDs in Password and protocol fields in ProtoExtra
                let resolvedUUID = passwordCol ?? idCol
                let resolvedFlow = flowCol ?? jsonString(protoExtra, "Flow")
                let resolvedSecurity: String? = {
                    switch proto {
                    case .vmess:
                        return securityCol ?? jsonString(protoExtra, "VmessSecurity") ?? "auto"
                    case .vless:
                        return securityCol ?? jsonString(protoExtra, "VlessEncryption")
                    default:
                        return securityCol
                    }
                }()
                let resolvedMethod: String? = {
                    if proto == .shadowsocks {
                        return securityCol ?? jsonString(protoExtra, "SsMethod") ?? jsonString(protoExtra, "Method") ?? usernameCol
                    }
                    return nil
                }()
                let resolvedAlterId = alterIdCol ?? jsonInt(protoExtra, "AlterId")

                let transport = TransportType.from(networkCol)
                let host = requestHostCol ?? jsonString(transportExtra, "Host")
                let path = pathCol ?? jsonString(transportExtra, "Path")
                let grpcService = jsonString(transportExtra, "ServiceName") ?? path

                let tlsMode: TLSMode = {
                    let parsed = TLSMode.from(streamSecurityCol)
                    if parsed != .none { return parsed }
                    if proto == .hysteria2 || proto == .tuic { return .tls }
                    return .none
                }()

                let allowInsecure = ["true", "1", "yes"].contains((allowInsecureCol ?? "").lowercased())
                let alpn = (alpnCol ?? "")
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }

                let mappedSubId = subExtId.flatMap { subIdMap[$0] }
                if let mappedSubId {
                    subNodeCounts[mappedSubId, default: 0] += 1
                }

                if proto == .wireguard {
                    let wgPrivate = WireGuardHelper.canonicalKey(passwordCol ?? idCol)
                    let wgPublic = WireGuardHelper.canonicalKey(
                        publicKeyCol
                            ?? jsonString(protoExtra, "WgPublicKey")
                            ?? jsonString(protoExtra, "PublicKey")
                    )
                    let wgPsk = WireGuardHelper.canonicalKey(
                        jsonString(protoExtra, "WgPresharedKey")
                            ?? jsonString(protoExtra, "PresharedKey")
                    )
                    let wgAddrs = WireGuardHelper.parseCIDRList(
                        jsonString(protoExtra, "WgInterfaceAddress")
                            ?? jsonString(protoExtra, "LocalAddress")
                            ?? requestHostCol
                    )
                    let wgAllowed = WireGuardHelper.parseCIDRList(
                        jsonString(protoExtra, "WgAllowedIPs")
                            ?? jsonString(protoExtra, "AllowedIPs")
                    )
                    let wgReserved = WireGuardHelper.parseReserved(
                        jsonString(protoExtra, "WgReserved")
                            ?? jsonString(protoExtra, "Reserved")
                            ?? shortIdCol
                    )
                    let wgMTU = jsonInt(protoExtra, "WgMtu") ?? jsonInt(protoExtra, "Mtu")
                    let wgKeepalive = jsonInt(protoExtra, "WgKeepalive") ?? jsonInt(protoExtra, "PersistentKeepalive")

                    let wgNode = ProxyNode(
                        name: remarks ?? "WireGuard (\(address))",
                        protocolType: .wireguard,
                        server: address,
                        port: port,
                        wireguardPrivateKey: wgPrivate,
                        wireguardPublicKey: wgPublic,
                        wireguardPresharedKey: wgPsk,
                        wireguardLocalAddresses: wgAddrs,
                        wireguardAllowedIPs: wgAllowed,
                        wireguardMTU: wgMTU,
                        wireguardReserved: wgReserved,
                        wireguardKeepalive: wgKeepalive,
                        subscriptionId: mappedSubId,
                        externalId: indexId
                    )
                    nodes.append(wgNode)
                    continue
                }

                let node = ProxyNode(
                    name: remarks ?? "\(address):\(port)",
                    protocolType: proto,
                    server: address,
                    port: port,
                    uuid: (proto == .vless || proto == .vmess || proto == .tuic) ? resolvedUUID : nil,
                    password: (proto == .trojan || proto == .shadowsocks || proto == .hysteria2 || proto == .tuic || proto == .socks || proto == .http)
                        ? (proto == .tuic ? (jsonString(protoExtra, "Password") ?? usernameCol) : passwordCol)
                        : nil,
                    username: (proto == .socks || proto == .http) ? usernameCol : nil,
                    method: resolvedMethod,
                    alterId: proto == .vmess ? (resolvedAlterId ?? 0) : nil,
                    security: resolvedSecurity,
                    flow: resolvedFlow,
                    transport: transport,
                    wsPath: (transport == .ws || transport == .httpupgrade) ? path : nil,
                    wsHost: (transport == .ws || transport == .httpupgrade) ? host : nil,
                    grpcServiceName: transport == .grpc ? grpcService : nil,
                    httpPath: transport == .http ? path : nil,
                    httpHost: transport == .http ? host : nil,
                    tlsMode: tlsMode,
                    sni: sniCol ?? (tlsMode != .none ? host : nil),
                    alpn: alpn,
                    fingerprint: fingerprintCol,
                    allowInsecure: allowInsecure,
                    realityPublicKey: publicKeyCol,
                    realityShortId: shortIdCol,
                    obfsType: jsonString(protoExtra, "Hy2Obfs") ?? jsonString(protoExtra, "Obfs"),
                    obfsPassword: jsonString(protoExtra, "Hy2ObfsPassword") ?? jsonString(protoExtra, "ObfsPassword"),
                    upMbps: jsonInt(protoExtra, "Hy2UpMbps") ?? jsonInt(protoExtra, "UpMbps"),
                    downMbps: jsonInt(protoExtra, "Hy2DownMbps") ?? jsonInt(protoExtra, "DownMbps"),
                    congestionControl: jsonString(protoExtra, "CongestionControl"),
                    subscriptionId: mappedSubId,
                    externalId: indexId
                )
                nodes.append(node)
            }
        }

        // Update subscription node counts
        for idx in subscriptions.indices {
            subscriptions[idx].nodeCount = subNodeCounts[subscriptions[idx].id, default: 0]
        }

        return V2RayNImportResult(nodes: nodes, subscriptions: subscriptions, skippedCount: skipped)
    }

    // MARK: - Helpers

    private static func mapConfigType(_ value: Int) -> ProxyProtocol? {
        switch value {
        case 1: return .vmess
        case 3: return .shadowsocks
        case 4: return .socks
        case 5: return .vless
        case 6: return .trojan
        case 7: return .hysteria2
        case 8: return .tuic
        case 9: return .wireguard
        case 10: return .http
        default: return nil
        }
    }

    private static func readCounts(at path: String) -> (nodes: Int, subs: Int)? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)

        func scalarCount(_ sql: String) -> Int {
            var stmt: OpaquePointer?
            defer { if let stmt { sqlite3_finalize(stmt) } }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
                  let stmt,
                  sqlite3_step(stmt) == SQLITE_ROW
            else { return 0 }
            return Int(sqlite3_column_int(stmt, 0))
        }

        return (
            nodes: scalarCount("SELECT COUNT(*) FROM ProfileItem"),
            subs: scalarCount("SELECT COUNT(*) FROM SubItem")
        )
    }

    private static func columnString(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, index)
        else { return nil }
        return String(cString: cStr)
    }

    private static func parseJSONDict(_ raw: String?) -> [String: Any] {
        guard let raw = raw?.nonEmpty,
              let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return dict
    }

    private static func jsonString(_ dict: [String: Any], _ key: String) -> String? {
        if let v = dict[key] as? String { return v.nonEmpty }
        return nil
    }

    private static func jsonInt(_ dict: [String: Any], _ key: String) -> Int? {
        if let v = dict[key] as? Int { return v }
        if let v = dict[key] as? NSNumber { return v.intValue }
        if let s = dict[key] as? String { return Int(s) }
        return nil
    }
}
