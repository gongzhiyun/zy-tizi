import Foundation
import SQLite3
import XCTest
@testable import TiziCore

final class TiziCoreTests: XCTestCase {
    private func assertSingBoxCheckPasses(
        _ data: Data,
        singBoxPath: String,
        prefix: String = "tizi-test",
        context: String = "sing-box check failed",
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let tmpConfig = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString).json")
        try data.write(to: tmpConfig)
        defer { try? FileManager.default.removeItem(at: tmpConfig) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: singBoxPath)
        proc.arguments = ["check", "-c", tmpConfig.path]
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe
        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        let errOutput = String(data: errData, encoding: .utf8) ?? ""
        XCTAssertEqual(proc.terminationStatus, 0, "\(context): \(errOutput)", file: file, line: line)
    }

    func testParseVLESSRealityAndRoundTrip() {
        let uri = "vless://11111111-1111-1111-1111-111111111111@jp.example.com:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=1234abcd&type=tcp#%E6%97%A5%E6%9C%AC%20Reality"
        let node = ShareLinkParser.parseURI(uri)
        XCTAssertNotNil(node)
        XCTAssertEqual(node?.protocolType, .vless)
        XCTAssertEqual(node?.name, "日本 Reality")
        XCTAssertEqual(node?.regionEmoji, "🇯🇵")
        XCTAssertEqual(node?.server, "jp.example.com")
        XCTAssertEqual(node?.port, 443)
        XCTAssertEqual(node?.uuid, "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(node?.flow, "xtls-rprx-vision")
        XCTAssertEqual(node?.tlsMode, .reality)
        XCTAssertEqual(node?.sni, "www.microsoft.com")
        XCTAssertEqual(node?.fingerprint, "chrome")
        XCTAssertEqual(node?.realityPublicKey, "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        XCTAssertEqual(node?.realityShortId, "1234abcd")

        if let node {
            let exported = ShareLinkParser.exportURI(for: node)
            let reparsed = ShareLinkParser.parseURI(exported)
            XCTAssertEqual(reparsed?.uuid, node.uuid)
            XCTAssertEqual(reparsed?.flow, node.flow)
            XCTAssertEqual(reparsed?.realityPublicKey, node.realityPublicKey)
            XCTAssertEqual(reparsed?.realityShortId, node.realityShortId)
        }
    }

    func testParseVMessTrojanSSHy2AndBase64Sub() {
        let vmessJSON = """
        {"v":"2","ps":"HK WS","add":"hk.example.com","port":"443","id":"22222222-2222-2222-2222-222222222222","aid":"0","scy":"auto","net":"ws","type":"none","host":"cdn.example.com","path":"/ws","tls":"tls","sni":"cdn.example.com"}
        """
        let vmessURI = "vmess://" + Data(vmessJSON.utf8).base64EncodedString()
        let trojanURI = "trojan://pass123@sg.example.com:443?sni=sg.example.com&type=grpc&serviceName=grpcSvc#Singapore%2001"
        let ssCred = Data("aes-256-gcm:secretpw".utf8).base64EncodedString()
        let ssURI = "ss://\(ssCred)@us.example.com:8388#US%20SS"
        let hy2URI = "hy2://hy2pass@tw.example.com:443?sni=tw.example.com&insecure=1&obfs=salamander&obfs-password=obfspw#Taiwan%20Hy2"

        let subRaw = [vmessURI, trojanURI, ssURI, hy2URI].joined(separator: "\n")
        let subBase64 = Data(subRaw.utf8).base64EncodedString()

        let nodes = ShareLinkParser.parse(text: subBase64)
        XCTAssertEqual(nodes.count, 4)
        XCTAssertEqual(nodes[0].protocolType, .vmess)
        XCTAssertEqual(nodes[0].transport, .ws)
        XCTAssertEqual(nodes[0].wsPath, "/ws")
        XCTAssertEqual(nodes[1].protocolType, .trojan)
        XCTAssertEqual(nodes[1].transport, .grpc)
        XCTAssertEqual(nodes[1].grpcServiceName, "grpcSvc")
        XCTAssertEqual(nodes[2].protocolType, .shadowsocks)
        XCTAssertEqual(nodes[2].method, "aes-256-gcm")
        XCTAssertEqual(nodes[2].password, "secretpw")
        XCTAssertEqual(nodes[3].protocolType, .hysteria2)
        XCTAssertEqual(nodes[3].obfsType, "salamander")
        XCTAssertTrue(nodes[3].allowInsecure)
    }

    func testParseClashYAML() {
        let yaml = """
        proxies:
          - { name: "JP-01", type: ss, server: jp1.example.com, port: 8388, cipher: chacha20-ietf-poly1305, password: "abc" }
          - { name: "SG-02", type: trojan, server: sg2.example.com, port: 443, password: "xyz", sni: sg2.example.com, skip-cert-verify: true }
        proxy-groups:
          - name: Proxy
        """
        let nodes = ShareLinkParser.parse(text: yaml)
        XCTAssertEqual(nodes.count, 2)
        XCTAssertEqual(nodes[0].protocolType, .shadowsocks)
        XCTAssertEqual(nodes[0].method, "chacha20-ietf-poly1305")
        XCTAssertEqual(nodes[1].protocolType, .trojan)
        XCTAssertTrue(nodes[1].allowInsecure)
    }

    func testV2RayNV7SQLiteImporter() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbURL = tmpDir.appendingPathComponent("test_guiNDB.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let sql = """
        CREATE TABLE SubItem (Id varchar primary key, Remarks varchar, Url varchar, UserAgent varchar, Enabled integer, Sort integer, UpdateTime integer);
        CREATE TABLE ProfileItem (
            IndexId varchar primary key, ConfigType integer, Subid varchar, Remarks varchar, Address varchar, Port integer,
            Password varchar, Username varchar, Id varchar, Security varchar, AlterId integer, Flow varchar,
            Network varchar, HeaderType varchar, RequestHost varchar, Path varchar,
            StreamSecurity varchar, AllowInsecure varchar, Sni varchar, Alpn varchar, Fingerprint varchar,
            PublicKey varchar, ShortId varchar, ProtoExtra varchar, TransportExtra varchar
        );
        INSERT INTO ProfileItem (
            IndexId, ConfigType, Remarks, Address, Port, Password, Network, StreamSecurity,
            AllowInsecure, Sni, Fingerprint, PublicKey, ShortId, ProtoExtra, TransportExtra
        ) VALUES (
            'idx-1', 5, 'Tokyo Vision', '198.51.100.1', 443, '11111111-1111-1111-1111-111111111111',
            'raw', 'reality', 'false', 'www.apple.com', 'chrome',
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'abcdef01',
            '{"Flow":"xtls-rprx-vision","VlessEncryption":"none"}',
            '{"RawHeaderType":"none"}'
        );
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)

        let imported = try V2RayNImporter.importFromLocalV2RayN(databasePath: dbURL.path)
        XCTAssertEqual(imported.nodes.count, 1)
        let node = imported.nodes[0]
        XCTAssertEqual(node.protocolType, .vless)
        XCTAssertEqual(node.uuid, "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(node.flow, "xtls-rprx-vision")
        XCTAssertEqual(node.transport, .raw)
        XCTAssertEqual(node.tlsMode, .reality)
        XCTAssertEqual(node.sni, "www.apple.com")
        XCTAssertEqual(node.fingerprint, "chrome")
        XCTAssertEqual(node.realityPublicKey, "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        XCTAssertEqual(node.realityShortId, "abcdef01")
    }

    func testSingBoxConfigCheckPassesWithLocalBinary() throws {
        let sbPath = AppSettings.defaultSingBoxPath()
        guard FileManager.default.isExecutableFile(atPath: sbPath) else {
            throw XCTSkip("Local sing-box binary not found at \(sbPath)")
        }

        let nodes: [ProxyNode] = [
            ProxyNode(
                name: "Test VLESS Reality",
                protocolType: .vless,
                server: "198.51.100.1",
                port: 443,
                uuid: "11111111-1111-1111-1111-111111111111",
                flow: "xtls-rprx-vision",
                transport: .raw,
                tlsMode: .reality,
                sni: "www.microsoft.com",
                fingerprint: "chrome",
                realityPublicKey: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
                realityShortId: "12345678"
            ),
            ProxyNode(
                name: "Test VMess WS",
                protocolType: .vmess,
                server: "198.51.100.2",
                port: 443,
                uuid: "22222222-2222-2222-2222-222222222222",
                alterId: 0,
                security: "auto",
                transport: .ws,
                wsPath: "/ws",
                wsHost: "cdn.example.com",
                tlsMode: .tls,
                sni: "cdn.example.com"
            ),
            ProxyNode(
                name: "Test Trojan",
                protocolType: .trojan,
                server: "198.51.100.3",
                port: 443,
                password: "secret",
                tlsMode: .tls,
                sni: "trojan.example.com"
            ),
            ProxyNode(
                name: "Test SS",
                protocolType: .shadowsocks,
                server: "198.51.100.4",
                port: 8388,
                password: "secret",
                method: "aes-256-gcm"
            ),
            ProxyNode(
                name: "Test Hy2",
                protocolType: .hysteria2,
                server: "198.51.100.5",
                port: 443,
                password: "secret",
                tlsMode: .tls,
                sni: "hy2.example.com",
                obfsType: "salamander",
                obfsPassword: "obfs"
            )
        ]

        let settings = AppSettings()
        let data = try SingBoxConfigBuilder.buildJSONData(
            options: .init(
                nodes: nodes,
                selectedNodeId: nodes[0].id,
                settings: settings,
                clashAPIPort: 19091,
                clashAPISecret: "test-secret"
            )
        )

        try assertSingBoxCheckPasses(data, singBoxPath: sbPath, prefix: "tizi-test")
    }

    func testLocalV2RayNImportProducesValidSingBoxConfig() throws {
        let sbPath = AppSettings.defaultSingBoxPath()
        let dbPath = V2RayNImporter.defaultDatabasePath
        guard FileManager.default.isExecutableFile(atPath: sbPath),
              FileManager.default.fileExists(atPath: dbPath)
        else {
            throw XCTSkip("Local v2rayN DB or sing-box not present")
        }

        let imported = try V2RayNImporter.importFromLocalV2RayN(databasePath: dbPath)
        guard !imported.nodes.isEmpty else {
            throw XCTSkip("No nodes in local v2rayN DB")
        }

        let settings = AppSettings(mixedPort: 17891)
        let data = try SingBoxConfigBuilder.buildJSONData(
            options: .init(
                nodes: imported.nodes,
                selectedNodeId: imported.nodes[0].id,
                settings: settings,
                clashAPIPort: 19191,
                clashAPISecret: "verify-secret"
            )
        )

        try assertSingBoxCheckPasses(
            data,
            singBoxPath: sbPath,
            prefix: "tizi-local-v2rayn",
            context: "sing-box check failed for imported v2rayN config"
        )
    }

    func testLiveSingBoxLifecycleAndClashAPIHotSwitch() async throws {
        let sbPath = AppSettings.defaultSingBoxPath()
        guard FileManager.default.isExecutableFile(atPath: sbPath) else {
            throw XCTSkip("Local sing-box binary not found")
        }

        let nodeA = ProxyNode(
            name: "Synthetic Node A",
            protocolType: .shadowsocks,
            server: "198.51.100.10",
            port: 8388,
            password: "test",
            method: "aes-256-gcm"
        )
        let nodeB = ProxyNode(
            name: "Synthetic Node B",
            protocolType: .shadowsocks,
            server: "198.51.100.11",
            port: 8388,
            password: "test",
            method: "aes-256-gcm"
        )

        let mixedPort = SingBoxProcessManager.findAvailablePort(preferred: 17895)
        let apiPort = SingBoxProcessManager.findAvailablePort(preferred: 19195)
        let secret = "live-test-secret"
        let settings = AppSettings(mixedPort: mixedPort, clashAPIPort: apiPort)

        let data = try SingBoxConfigBuilder.buildJSONData(
            options: .init(
                nodes: [nodeA, nodeB],
                selectedNodeId: nodeA.id,
                settings: settings,
                clashAPIPort: apiPort,
                clashAPISecret: secret
            )
        )
        let tmpConfig = FileManager.default.temporaryDirectory.appendingPathComponent("tizi-live-\(UUID().uuidString).json")
        try data.write(to: tmpConfig)
        defer { try? FileManager.default.removeItem(at: tmpConfig) }

        let manager = SingBoxProcessManager()
        defer { manager.stop() }

        let api = try await manager.start(
            binaryPath: sbPath,
            configURL: tmpConfig,
            mixedPort: mixedPort,
            clashAPIPort: apiPort,
            clashAPISecret: secret
        )

        let healthy = await api.healthCheck()
        XCTAssertTrue(healthy)

        // A bad replacement must be rejected while the existing selector is still usable.
        var invalid = nodeB
        invalid.method = "invalid-method"
        do {
            try await SingBoxProcessManager.check(.init(
                nodes: [invalid], selectedNodeId: invalid.id, settings: settings,
                clashAPIPort: apiPort, clashAPISecret: secret))
            XCTFail("Invalid replacement passed sing-box check")
        } catch SingBoxConfigError.invalidNodeConfiguration { }
        try await SingBoxProcessManager.check(.init(
            nodes: [nodeA, nodeB], selectedNodeId: nodeA.id, settings: settings,
            clashAPIPort: apiPort, clashAPISecret: secret))

        // Verify hot node switch
        try await api.selectNode(tag: nodeB.singBoxTag)

        // Verify hot routing mode switch
        try await api.setMode(.global)
        try await api.setMode(.direct)
        try await api.setMode(.rule)

        // Verify connections summary
        let summary = await api.fetchConnectionsSummary()
        XCTAssertNotNil(summary)

        // Verify traffic stream emits at least 1 sample
        var gotSample = false
        for await _ in api.streamTraffic() {
            gotSample = true
            break
        }
        XCTAssertTrue(gotSample)

        manager.stop()
        XCTAssertFalse(manager.isRunning)
    }

    func testNodeRegionAndExitIPFormatting() {
        // Suffix region flag check
        let jpNode = ProxyNode(name: "aliyun-jp", protocolType: .vless, server: "198.51.100.1", port: 443)
        XCTAssertEqual(jpNode.regionEmoji, "🇯🇵")
        XCTAssertEqual(jpNode.maskedServer, "198.51.*.*")

        let exitInfo = ExitIPInfo(ip: "8.211.157.185", countryCode: "JP", country: "Japan", city: "Tokyo", isp: "Alibaba")
        XCTAssertEqual(exitInfo.flagEmoji, "🇯🇵")
        XCTAssertEqual(exitInfo.locationSummary, "Tokyo, Japan")
        XCTAssertEqual(exitInfo.maskedIP, "8.211.*.*")
    }

    @MainActor
    func testCustomDomainRoutingRulesPassSingBoxCheck() throws {
        let sbPath = AppSettings.defaultSingBoxPath()
        guard FileManager.default.isExecutableFile(atPath: sbPath) else {
            throw XCTSkip("Local sing-box binary not found")
        }

        let node = ProxyNode(
            name: "Rule Test Node",
            protocolType: .shadowsocks,
            server: "198.51.100.20",
            port: 8388,
            password: "pw",
            method: "aes-256-gcm"
        )
        var settings = AppSettings(
            mixedPort: 17899,
            customDirectDomains: ["company.internal", "corp.example.cn", "support.apple.com"],
            customProxyDomains: ["openai.com", "claude.ai", "graph.microsoft.com"],
            serviceRoutes: [.microsoft365: .direct, .apple: .proxy],
            smartRoutingEnabled: true,
            adBlockEnabled: true
        )
        settings.adaptiveRoutingEnabled = true
        settings.setRoute(.node(node.id), for: "API.company.internal")
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(saved.domainRoutes["api.company.internal"], .node(node.id))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let adaptive = try AdaptiveRouting(directory: directory, settings: settings)

        let data = try SingBoxConfigBuilder.buildJSONData(
            options: .init(
                nodes: [node],
                selectedNodeId: node.id,
                settings: settings,
                clashAPIPort: 19199,
                clashAPISecret: "rule-test",
                adaptiveRuleDirectory: adaptive.directory
            )
        )
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let dns = try XCTUnwrap(root["dns"] as? [String: Any])
        let dnsRules = try XCTUnwrap(dns["rules"] as? [[String: Any]])
        let evaluate = try XCTUnwrap(dnsRules.firstIndex { $0["action"] as? String == "evaluate" })
        XCTAssertEqual(dns["cache_capacity"] as? Int, 4096)
        XCTAssertEqual((dns["optimistic"] as? [String: Any])?["timeout"] as? String, "15s")
        XCTAssertEqual(dnsRules[evaluate]["timeout"] as? String, "350ms")
        XCTAssertTrue(dnsRules[..<evaluate].contains {
            ($0["domain"] as? [String])?.contains("github.com") == true && $0["server"] as? String == "remote"
        })
        XCTAssertTrue(dnsRules[..<evaluate].contains { $0["domain_suffix"] as? [String] == settings.customProxyDomains })
        XCTAssertEqual(dnsRules[evaluate]["server"] as? String, "local")
        let response = try XCTUnwrap(dnsRules.last)
        XCTAssertEqual(response["match_response"] as? Bool, true)
        XCTAssertEqual(response["rule_set"] as? [String], ["geoip-cn"])
        XCTAssertEqual(response["action"] as? String, "respond")
        XCTAssertEqual(dns["final"] as? String, "remote")

        let route = try XCTUnwrap(root["route"] as? [String: Any])
        let rules = try XCTUnwrap(route["rules"] as? [[String: Any]])
        let resolve = try XCTUnwrap(rules.firstIndex { $0["action"] as? String == "resolve" })
        XCTAssertNil(rules[resolve]["server"])
        XCTAssertTrue(rules[..<resolve].contains { $0["domain_suffix"] as? [String] == settings.customProxyDomains })
        XCTAssertTrue(rules[resolve...].contains { $0["rule_set"] as? [String] == ["geoip-cn"] && $0["outbound"] as? String == "direct" })
        XCTAssertEqual(route["final"] as? String, "proxy")

        let sets = try XCTUnwrap(route["rule_set"] as? [[String: Any]])
        let groups = sets.filter { $0["type"] as? String == "inline" }
        XCTAssertEqual(groups.compactMap { $0["tag"] as? String }, ["Microsoft 365", "Apple"])
        let office = try XCTUnwrap(groups.first?["rules"] as? [[String: Any]])
        let suffixes = try XCTUnwrap(office.first?["domain_suffix"] as? [String])
        XCTAssertTrue(suffixes.contains("word.cloud.microsoft"))
        XCTAssertTrue(suffixes.contains("storage.live.com"))
        XCTAssertFalse(suffixes.contains("live.com"))
        XCTAssertFalse(suffixes.contains("onedrive.live.com"))

        for (list, key, expected) in [(dnsRules, "server", ["local", "remote"]), (rules, "outbound", ["direct", "proxy"])] {
            let child = try XCTUnwrap(list.firstIndex { $0["domain_suffix"] as? [String] == ["api.company.internal"] })
            let parent = try XCTUnwrap(list.firstIndex { ($0["domain_suffix"] as? [String])?.contains("company.internal") == true })
            XCTAssertLessThan(child, parent)
            XCTAssertEqual(list[child][key] as? String, key == "server" ? "remote" : node.singBoxTag)
            let manual = try XCTUnwrap(list.lastIndex { $0["domain_suffix"] != nil })
            let officeIndex = try XCTUnwrap(list.firstIndex { $0["rule_set"] as? [String] == ["Microsoft 365"] })
            let appleIndex = try XCTUnwrap(list.firstIndex { $0["rule_set"] as? [String] == ["Apple"] })
            let geo = try XCTUnwrap(list.firstIndex { ($0["rule_set"] as? [String])?.contains("geosite-cn") == true })
            for route in ServiceRoute.allCases {
                let learned = try XCTUnwrap(list.firstIndex { $0["rule_set"] as? [String] == [route.adaptiveTag] })
                XCTAssertLessThan(max(officeIndex, appleIndex), learned)
                XCTAssertLessThan(learned, geo)
                XCTAssertEqual(list[learned][key] as? String, route == .direct ? expected[0] : expected[1])
            }
            XCTAssertLessThan(manual, min(officeIndex, appleIndex))
            XCTAssertLessThan(max(officeIndex, appleIndex), geo)
            XCTAssertEqual(list[officeIndex][key] as? String, expected[0])
            XCTAssertEqual(list[appleIndex][key] as? String, expected[1])
        }

        try assertSingBoxCheckPasses(
            data,
            singBoxPath: sbPath,
            prefix: "tizi-custom-rules",
            context: "sing-box check failed with custom domain rules"
        )
    }

    func testLegacyV2RayNPathsAutoMigrateToStandaloneBuiltIn() throws {
        let legacyJSON = """
        {
          "singBoxPath": "/Users/test/Library/Application Support/v2rayN/bin/sing_box/sing-box",
          "rulesDirectory": "/Users/test/Library/Application Support/v2rayN/bin/srss",
          "mixedPort": 7890
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.singBoxPath, "")
        XCTAssertEqual(decoded.rulesDirectory, "")
        XCTAssertTrue(decoded.isUsingBundledCore)
        XCTAssertTrue(decoded.serviceRoutes.isEmpty)
        XCTAssertFalse(decoded.adaptiveRoutingEnabled)
    }

    func testConfigBackupExportAndRestoreRoundTrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let store = ConfigStore(baseDirectory: tmpDir)

        let node = ProxyNode(name: "Backup JP", protocolType: .vless, server: "198.51.100.9", port: 443, uuid: "11111111-1111-1111-1111-111111111111")
        let sub = SubscriptionItem(name: "Main Sub", url: "https://example.com/sub")
        var settings = AppSettings(
            mixedPort: 7895, customProxyDomains: ["openai.com"], serviceRoutes: [.adobe: .proxy, .microsoft365: .direct],
            smartRoutingEnabled: true, adBlockEnabled: true, hideDockIconWhenClosed: true
        )
        settings.adaptiveRoutingEnabled = true

        let data = try store.exportBackupData(nodes: [node], subscriptions: [sub], settings: settings)
        let restored = try store.decodeBackupData(data)

        XCTAssertEqual(restored.version, 1)
        XCTAssertEqual(restored.nodes.count, 1)
        XCTAssertEqual(restored.nodes[0].name, "Backup JP")
        XCTAssertEqual(restored.subscriptions.count, 1)
        XCTAssertEqual(restored.settings.mixedPort, 7895)
        XCTAssertEqual(restored.settings.customProxyDomains, ["openai.com"])
        XCTAssertEqual(restored.settings.serviceRoutes, settings.serviceRoutes)
        XCTAssertTrue(restored.settings.adaptiveRoutingEnabled)
        XCTAssertTrue(restored.settings.smartRoutingEnabled)
        XCTAssertTrue(restored.settings.adBlockEnabled)
    }

    func testTrafficLedgerAndSubscriptionUserInfoParsing() {
        var ledger = TrafficLedgerData()
        let now = Date()
        ledger.add(upBytes: 1000, downBytes: 4000, on: now)
        ledger.add(upBytes: 500, downBytes: 2500, on: now)
        XCTAssertEqual(ledger.todayRecord(referenceDate: now).upBytes, 1500)
        XCTAssertEqual(ledger.todayRecord(referenceDate: now).downBytes, 6500)
        let item = ActiveConnectionItem(id: "a", host: "test.example", destinationPort: "443", network: "TCP",
                                        upload: 100, download: 900, start: nil, chains: ["proxy"], rule: "",
                                        processPath: "/Applications/Browser.app/Contents/MacOS/Browser Helper")
        let frame = ActivitySnapshot(items: [item], previous: ["a": 400], since: now.addingTimeInterval(-2), now: now)
        XCTAssertEqual(frame.apps["Browser"]?.proxyRate, 300)
        XCTAssertEqual(frame.apps["Browser"]?.proxyCount, 1)
        ledger.recordRoutes(proxy: frame.proxyBytes, direct: 500, on: now)
        XCTAssertEqual(ledger.monthRecord(referenceDate: now).observedProxy, 600)
        XCTAssertEqual(ledger.todayRecord(referenceDate: now).observedDirect, 500)
        XCTAssertEqual(ledger.monthRecord(referenceDate: now).totalBytes, 8000)

        let parsed = SubscriptionFetcher.parseUserInfoHeader("upload=1073741824; download=2147483648; total=10737418240; expire=1900000000")
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.usedBytes, 3221225472)
        XCTAssertEqual(parsed?.totalBytes, 10737418240)
        XCTAssertEqual(parsed?.usageFraction ?? 0, 0.3, accuracy: 0.001)
        XCTAssertNotNil(parsed?.expireAt)
    }

    func testTunModeConfigPassesSingBoxCheckAndAvoidsDNSLoop() throws {
        let sbPath = AppSettings.defaultSingBoxPath()
        guard FileManager.default.isExecutableFile(atPath: sbPath) else {
            throw XCTSkip("Local sing-box binary not found")
        }

        let node = ProxyNode(
            name: "TUN Test Node",
            protocolType: .shadowsocks,
            server: "198.51.100.30",
            port: 8388,
            password: "pw",
            method: "aes-256-gcm"
        )
        let settings = AppSettings(
            mixedPort: 17898,
            serviceRoutes: [.adobe: .direct],
            smartRoutingEnabled: true,
            tunEnabled: true,
            tunStack: .mixed,
            tunStrictRoute: true
        )

        let data = try SingBoxConfigBuilder.buildJSONData(
            options: .init(
                nodes: [node],
                selectedNodeId: node.id,
                settings: settings,
                clashAPIPort: 19198,
                clashAPISecret: "tun-secret"
            )
        )

        // Verify local DNS is UDP (not system local) so macOS TUN never loops DNS
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let dns = try XCTUnwrap(obj["dns"] as? [String: Any])
        let servers = try XCTUnwrap(dns["servers"] as? [[String: Any]])
        let localServer = servers.first { ($0["tag"] as? String) == "local" }
        XCTAssertEqual(localServer?["type"] as? String, "udp")

        let inbounds = try XCTUnwrap(obj["inbounds"] as? [[String: Any]])
        XCTAssertTrue(inbounds.contains { ($0["type"] as? String) == "tun" })

        // Verify shell quoting handles spaces and single quotes cleanly
        XCTAssertEqual(
            SingBoxProcessManager.shellQuote("/Users/me/Application Support/Tizi/a'b.sh"),
            "'/Users/me/Application Support/Tizi/a'\\''b.sh'"
        )

        try assertSingBoxCheckPasses(
            data,
            singBoxPath: sbPath,
            prefix: "tizi-tun",
            context: "sing-box check failed for TUN config"
        )
    }

    // MARK: - WireGuard Tests

    func testWireGuardKeyPairGenerationAndHelpers() {
        let pair = WireGuardHelper.generateKeyPair()
        XCTAssertTrue(WireGuardHelper.isValidKey(pair.privateKey))
        XCTAssertTrue(WireGuardHelper.isValidKey(pair.publicKey))
        XCTAssertEqual(WireGuardHelper.derivePublicKey(fromPrivateKey: pair.privateKey), pair.publicKey)

        // Canonical key handles URL-safe base64, space-for-+, and missing '=' padding
        let priv = "GJGbhCGHXZirPT37MVMY+H/b8ufLQgpRPlnkB/qqHmE="
        let urlSafe = priv.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let spacePlus = priv.replacingOccurrences(of: "+", with: " ")
        XCTAssertEqual(WireGuardHelper.canonicalKey(urlSafe), priv)
        XCTAssertEqual(WireGuardHelper.canonicalKey(spacePlus), priv)
        XCTAssertNil(WireGuardHelper.canonicalKey("not-a-valid-key"))

        // CIDR normalization
        XCTAssertEqual(WireGuardHelper.normalizeCIDR("172.16.0.2"), "172.16.0.2/32")
        XCTAssertEqual(WireGuardHelper.normalizeCIDR("10.8.0.2/24"), "10.8.0.2/24")
        XCTAssertEqual(WireGuardHelper.normalizeCIDR("fd00::2"), "fd00::2/128")
        XCTAssertEqual(WireGuardHelper.normalizeCIDR("2606:4700:110::2/128"), "2606:4700:110::2/128")
        XCTAssertNil(WireGuardHelper.normalizeCIDR("10.0.0.2/99"))
        XCTAssertNil(WireGuardHelper.normalizeCIDR("invalid-ip"))

        // Reserved parsing (CSV, brackets, Base64)
        XCTAssertEqual(WireGuardHelper.parseReserved("12, 34, 56"), [12, 34, 56])
        XCTAssertEqual(WireGuardHelper.parseReserved("[1,2,3]"), [1, 2, 3])
        XCTAssertEqual(WireGuardHelper.parseReserved("DCI4"), [12, 34, 56])
        XCTAssertEqual(WireGuardHelper.parseReserved("1,2"), [])
        XCTAssertEqual(WireGuardHelper.parseReserved("300,1,2"), [])
    }

    func testParseWireGuardConfAndRoundTrip() {
        let priv = "yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk="
        let pub = "xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg="
        let psk = "FpCyhws9cxwWoV4xELtfJvjJN+zQVRPISllRWgeopVE="

        let conf = """
        # Tokyo WireGuard
        [Interface]
        PrivateKey = \(priv)
        Address = 172.16.0.2/32, 2606:4700:110::2/128 # dual stack
        DNS = 1.1.1.1, 1.0.0.1
        MTU = 1280

        [Peer]
        PublicKey = \(pub)
        PresharedKey = \(psk)
        AllowedIPs = 0.0.0.0/0, ::/0
        Endpoint = engage.cloudflareclient.com:2408
        PersistentKeepalive = 25
        # Reserved = 12,34,56
        """

        let nodes = ShareLinkParser.parse(text: conf)
        XCTAssertEqual(nodes.count, 1)
        let node = nodes[0]
        XCTAssertEqual(node.protocolType, .wireguard)
        XCTAssertEqual(node.name, "Tokyo WireGuard")
        XCTAssertEqual(node.regionEmoji, "🇯🇵")
        XCTAssertEqual(node.displayBadge, "WireGuard")
        XCTAssertEqual(node.server, "engage.cloudflareclient.com")
        XCTAssertEqual(node.port, 2408)
        XCTAssertEqual(node.wireguardPrivateKey, priv)
        XCTAssertEqual(node.wireguardPublicKey, pub)
        XCTAssertEqual(node.wireguardPresharedKey, psk)
        XCTAssertEqual(node.wireguardLocalAddresses, ["172.16.0.2/32", "2606:4700:110::2/128"])
        XCTAssertEqual(node.wireguardAllowedIPs, ["0.0.0.0/0", "::/0"])
        XCTAssertEqual(node.wireguardMTU, 1280)
        XCTAssertEqual(node.wireguardKeepalive, 25)
        XCTAssertEqual(node.wireguardReserved, [12, 34, 56])
        XCTAssertEqual(node.wireguardDNS, ["1.1.1.1", "1.0.0.1"])
        XCTAssertNil(WireGuardHelper.validationError(for: node))

        // Export to .conf and re-parse
        let exportedConf = ShareLinkParser.exportWireGuardConf(for: node)
        let reparsed = ShareLinkParser.parse(text: exportedConf)
        XCTAssertEqual(reparsed.count, 1)
        XCTAssertEqual(reparsed[0].wireguardPrivateKey, priv)
        XCTAssertEqual(reparsed[0].wireguardPublicKey, pub)
        XCTAssertEqual(reparsed[0].wireguardPresharedKey, psk)
        XCTAssertEqual(reparsed[0].wireguardLocalAddresses, node.wireguardLocalAddresses)
        XCTAssertEqual(reparsed[0].wireguardReserved, [12, 34, 56])
        XCTAssertEqual(reparsed[0].wireguardMTU, 1280)
        XCTAssertEqual(reparsed[0].wireguardKeepalive, 25)

        // Base64-encoded .conf also parses cleanly with filename defaultName
        let b64Conf = Data(conf.utf8).base64EncodedString()
        let b64Nodes = ShareLinkParser.parse(text: b64Conf, defaultName: "office-wg")
        XCTAssertEqual(b64Nodes.count, 1)
        XCTAssertEqual(b64Nodes[0].name, "office-wg")
    }

    func testParseWireGuardURIAndRoundTrip() {
        // Contains '/' and '+' unencoded in private key to verify robust authority splitting
        let priv = "GJGbhCGHXZirPT37MVMY+H/b8ufLQgpRPlnkB/qqHmE="
        let pub = "PkNfVzcySZqEhcj9KkXCuNVK+/K0qck7YHgw8o1awVI="
        let psk = "FpCyhws9cxwWoV4xELtfJvjJN+zQVRPISllRWgeopVE="

        let rawURI = "wireguard://\(priv)@198.51.100.8:51820?publickey=\(pub)&presharedkey=\(psk)&address=10.8.0.2/32,fd00::2/128&reserved=1,2,3&mtu=1420&keepalive=25&allowedips=10.8.0.0/24#HK%20Office"
        let node = ShareLinkParser.parseURI(rawURI)
        XCTAssertNotNil(node)
        XCTAssertEqual(node?.protocolType, .wireguard)
        XCTAssertEqual(node?.name, "HK Office")
        XCTAssertEqual(node?.server, "198.51.100.8")
        XCTAssertEqual(node?.port, 51820)
        XCTAssertEqual(node?.wireguardPrivateKey, priv)
        XCTAssertEqual(node?.wireguardPublicKey, pub)
        XCTAssertEqual(node?.wireguardPresharedKey, psk)
        XCTAssertEqual(node?.wireguardLocalAddresses, ["10.8.0.2/32", "fd00::2/128"])
        XCTAssertEqual(node?.wireguardAllowedIPs, ["10.8.0.0/24"])
        XCTAssertEqual(node?.wireguardReserved, [1, 2, 3])
        XCTAssertEqual(node?.wireguardMTU, 1420)
        XCTAssertEqual(node?.wireguardKeepalive, 25)

        if let node {
            let exported = ShareLinkParser.exportURI(for: node)
            XCTAssertTrue(exported.hasPrefix("wireguard://"))
            let reparsed = ShareLinkParser.parseURI(exported)
            XCTAssertEqual(reparsed?.wireguardPrivateKey, node.wireguardPrivateKey)
            XCTAssertEqual(reparsed?.wireguardPublicKey, node.wireguardPublicKey)
            XCTAssertEqual(reparsed?.wireguardPresharedKey, node.wireguardPresharedKey)
            XCTAssertEqual(reparsed?.wireguardLocalAddresses, node.wireguardLocalAddresses)
            XCTAssertEqual(reparsed?.wireguardAllowedIPs, node.wireguardAllowedIPs)
            XCTAssertEqual(reparsed?.wireguardReserved, node.wireguardReserved)
            XCTAssertEqual(reparsed?.wireguardMTU, node.wireguardMTU)
            XCTAssertEqual(reparsed?.wireguardKeepalive, node.wireguardKeepalive)
        }

        // IPv6 endpoint + Shadowrocket wg:// query-based privateKey + Base64 reserved
        let srURI = "wg://[2606:4700:d0::a29f:c001]:2408?privateKey=\(priv)&publicKey=\(pub)&ip=172.16.0.2&reserved=DCI4#WARP%20v6"
        let srNode = ShareLinkParser.parseURI(srURI)
        XCTAssertNotNil(srNode)
        XCTAssertEqual(srNode?.server, "2606:4700:d0::a29f:c001")
        XCTAssertEqual(srNode?.port, 2408)
        XCTAssertEqual(srNode?.wireguardLocalAddresses, ["172.16.0.2/32"])
        XCTAssertEqual(srNode?.wireguardReserved, [12, 34, 56])
    }

    func testParseClashYAMLWireGuardFlowAndBlock() {
        let priv = "yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk="
        let pub = "xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg="

        let yaml = """
        proxies:
          - { name: "WARP-Flow", type: wireguard, server: engage.cloudflareclient.com, port: 2408, ip: 172.16.0.2, ipv6: 2606:4700:110::2, private-key: "\(priv)", public-key: "\(pub)", reserved: [1, 2, 3], mtu: 1280 }
          - name: "WG-Block"
            type: wireguard
            server: 198.51.100.40
            port: 51820
            ip: 10.0.0.2/32
            private-key: "\(priv)"
            public-key: "\(pub)"
            allowed-ips:
              - 0.0.0.0/0
              - ::/0
            reserved:
              - 12
              - 34
              - 56
            mtu: 1420
            persistent-keepalive: 25
          - name: "WG-Peers"
            type: wireguard
            ip: 10.9.0.2/32
            private-key: "\(priv)"
            peers:
              - server: 198.51.100.41
                port: 51821
                public-key: "\(pub)"
        proxy-groups:
          - name: Proxy
        """

        let nodes = ShareLinkParser.parse(text: yaml)
        XCTAssertEqual(nodes.count, 3)

        XCTAssertEqual(nodes[0].protocolType, .wireguard)
        XCTAssertEqual(nodes[0].name, "WARP-Flow")
        XCTAssertEqual(nodes[0].wireguardLocalAddresses, ["172.16.0.2/32", "2606:4700:110::2/128"])
        XCTAssertEqual(nodes[0].wireguardReserved, [1, 2, 3])
        XCTAssertEqual(nodes[0].wireguardMTU, 1280)

        XCTAssertEqual(nodes[1].protocolType, .wireguard)
        XCTAssertEqual(nodes[1].name, "WG-Block")
        XCTAssertEqual(nodes[1].wireguardAllowedIPs, ["0.0.0.0/0", "::/0"])
        XCTAssertEqual(nodes[1].wireguardReserved, [12, 34, 56])
        XCTAssertEqual(nodes[1].wireguardKeepalive, 25)

        XCTAssertEqual(nodes[2].protocolType, .wireguard)
        XCTAssertEqual(nodes[2].name, "WG-Peers")
        XCTAssertEqual(nodes[2].server, "198.51.100.41")
        XCTAssertEqual(nodes[2].port, 51821)
    }

    func testV2RayNWireGuardSQLiteImport() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbURL = tmpDir.appendingPathComponent("test_wg_guiNDB.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let priv = "yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk="
        let pub = "xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg="

        let sql = """
        CREATE TABLE SubItem (Id varchar primary key, Remarks varchar, Url varchar, UserAgent varchar, Enabled integer, Sort integer, UpdateTime integer);
        CREATE TABLE ProfileItem (
            IndexId varchar primary key, ConfigType integer, Subid varchar, Remarks varchar, Address varchar, Port integer,
            Password varchar, Username varchar, Id varchar, Security varchar, AlterId integer, Flow varchar,
            Network varchar, HeaderType varchar, RequestHost varchar, Path varchar,
            StreamSecurity varchar, AllowInsecure varchar, Sni varchar, Alpn varchar, Fingerprint varchar,
            PublicKey varchar, ShortId varchar, ProtoExtra varchar, TransportExtra varchar
        );
        INSERT INTO ProfileItem (
            IndexId, ConfigType, Remarks, Address, Port, Password, PublicKey, ProtoExtra
        ) VALUES (
            'wg-1', 9, 'v2rayN WARP', 'engage.cloudflareclient.com', 2408, '\(priv)', '\(pub)',
            '{"WgInterfaceAddress":"172.16.0.2/32","WgReserved":"12,34,56","WgMtu":1280}'
        );
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)

        let imported = try V2RayNImporter.importFromLocalV2RayN(databasePath: dbURL.path)
        XCTAssertEqual(imported.nodes.count, 1)
        let node = imported.nodes[0]
        XCTAssertEqual(node.protocolType, .wireguard)
        XCTAssertEqual(node.wireguardPrivateKey, priv)
        XCTAssertEqual(node.wireguardPublicKey, pub)
        XCTAssertEqual(node.wireguardLocalAddresses, ["172.16.0.2/32"])
        XCTAssertEqual(node.wireguardReserved, [12, 34, 56])
        XCTAssertEqual(node.wireguardMTU, 1280)
    }

    func testSingBoxConfigCheckPassesWithWireGuardEndpointsAndTun() throws {
        let sbPath = AppSettings.defaultSingBoxPath()
        guard FileManager.default.isExecutableFile(atPath: sbPath) else {
            throw XCTSkip("Local sing-box binary not found at \(sbPath)")
        }

        let pair1 = WireGuardHelper.generateKeyPair()
        let pair2 = WireGuardHelper.generateKeyPair()
        let psk = WireGuardHelper.generateKeyPair().privateKey

        let wgNode = ProxyNode(
            name: "WG Full",
            protocolType: .wireguard,
            server: "198.51.100.50",
            port: 51820,
            wireguardPrivateKey: pair1.privateKey,
            wireguardPublicKey: pair2.publicKey,
            wireguardPresharedKey: psk,
            wireguardLocalAddresses: ["172.16.0.2", "2606:4700:110::2"],
            wireguardAllowedIPs: ["0.0.0.0/0", "::/0"],
            wireguardMTU: 1408,
            wireguardReserved: [1, 2, 3],
            wireguardKeepalive: 25
        )
        let ssNode = ProxyNode(
            name: "Companion SS",
            protocolType: .shadowsocks,
            server: "198.51.100.51",
            port: 8388,
            password: "pw",
            method: "aes-256-gcm"
        )

        func runSingBoxCheck(nodes: [ProxyNode], settings: AppSettings) throws -> [String: Any] {
            let data = try SingBoxConfigBuilder.buildJSONData(
                options: .init(
                    nodes: nodes,
                    selectedNodeId: nodes[0].id,
                    settings: settings,
                    clashAPIPort: 19194,
                    clashAPISecret: "wg-check"
                )
            )
            try assertSingBoxCheckPasses(data, singBoxPath: sbPath, prefix: "tizi-wg")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }

        // 1. Mixed WireGuard + Shadowsocks
        let mixedJSON = try runSingBoxCheck(nodes: [wgNode, ssNode], settings: AppSettings(mixedPort: 17894))
        let endpoints = try XCTUnwrap(mixedJSON["endpoints"] as? [[String: Any]])
        XCTAssertEqual(endpoints.count, 1)
        XCTAssertEqual(endpoints[0]["type"] as? String, "wireguard")
        XCTAssertEqual(endpoints[0]["system"] as? Bool, false)
        XCTAssertEqual(endpoints[0]["address"] as? [String], ["172.16.0.2/32", "2606:4700:110::2/128"])
        let outbounds = try XCTUnwrap(mixedJSON["outbounds"] as? [[String: Any]])
        XCTAssertFalse(outbounds.contains { ($0["type"] as? String) == "wireguard" })

        // 2. WireGuard-only + TUN mode
        let tunJSON = try runSingBoxCheck(nodes: [wgNode], settings: AppSettings(mixedPort: 17893, tunEnabled: true))
        XCTAssertEqual((tunJSON["endpoints"] as? [[String: Any]])?.count, 1)

        // 3. Invalid selected WireGuard node throws clear error
        let brokenWG = ProxyNode(name: "Broken WG", protocolType: .wireguard, server: "198.51.100.52", port: 51820)
        XCTAssertThrowsError(
            try SingBoxConfigBuilder.buildJSONData(
                options: .init(nodes: [brokenWG], selectedNodeId: brokenWG.id, settings: AppSettings(), clashAPIPort: 19194, clashAPISecret: "x")
            )
        )
    }

    func testLiveSingBoxWireGuardEndpointAndClashAPIHotSwitch() async throws {
        let sbPath = AppSettings.defaultSingBoxPath()
        guard FileManager.default.isExecutableFile(atPath: sbPath) else {
            throw XCTSkip("Local sing-box binary not found")
        }

        let pairA = WireGuardHelper.generateKeyPair()
        let pairB = WireGuardHelper.generateKeyPair()
        let wgNode = ProxyNode(
            name: "Live WG",
            protocolType: .wireguard,
            server: "198.51.100.60",
            port: 51820,
            wireguardPrivateKey: pairA.privateKey,
            wireguardPublicKey: pairB.publicKey,
            wireguardLocalAddresses: ["10.77.0.2/32"],
            wireguardKeepalive: 25
        )
        let ssNode = ProxyNode(
            name: "Live SS",
            protocolType: .shadowsocks,
            server: "198.51.100.61",
            port: 8388,
            password: "pw",
            method: "aes-256-gcm"
        )

        let mixedPort = SingBoxProcessManager.findAvailablePort(preferred: 17892)
        let apiPort = SingBoxProcessManager.findAvailablePort(preferred: 19192)
        let secret = "wg-live-secret"
        let settings = AppSettings(mixedPort: mixedPort, clashAPIPort: apiPort)

        let data = try SingBoxConfigBuilder.buildJSONData(
            options: .init(
                nodes: [wgNode, ssNode],
                selectedNodeId: wgNode.id,
                settings: settings,
                clashAPIPort: apiPort,
                clashAPISecret: secret
            )
        )
        let tmpConfig = FileManager.default.temporaryDirectory.appendingPathComponent("tizi-wg-live-\(UUID().uuidString).json")
        try data.write(to: tmpConfig)
        defer { try? FileManager.default.removeItem(at: tmpConfig) }

        let manager = SingBoxProcessManager()
        defer { manager.stop() }

        let api = try await manager.start(
            binaryPath: sbPath,
            configURL: tmpConfig,
            mixedPort: mixedPort,
            clashAPIPort: apiPort,
            clashAPISecret: secret
        )

        let healthy = await api.healthCheck()
        XCTAssertTrue(healthy)

        // Hot-switch WireGuard -> Shadowsocks -> auto urltest -> WireGuard via Clash API
        try await api.selectNode(tag: ssNode.singBoxTag)
        try await api.selectNode(tag: SingBoxConfigBuilder.autoSelectTag)
        let autoNow = await api.fetchProxyGroupNow(tag: SingBoxConfigBuilder.autoSelectTag)
        XCTAssertNotNil(autoNow)
        XCTAssertTrue([wgNode.singBoxTag, ssNode.singBoxTag].contains(autoNow ?? ""))
        try await api.selectNode(tag: wgNode.singBoxTag)

        manager.stop()
        XCTAssertFalse(manager.isRunning)
    }

    func testAutoSelectURLTestConfigGenerationAndBackwardCompatDecode() throws {
        // Legacy settings JSON without autoSelectEnabled decodes cleanly to false
        let legacyDecoded = try JSONDecoder().decode(AppSettings.self, from: Data("{\"mixedPort\":7890}".utf8))
        XCTAssertFalse(legacyDecoded.autoSelectEnabled)
        XCTAssertFalse(legacyDecoded.smartRoutingEnabled)
        XCTAssertFalse(legacyDecoded.adaptiveRoutingEnabled)
        XCTAssertTrue(legacyDecoded.frostedGlassEnabled)

        let fresh = AppSettings()
        XCTAssertEqual(fresh.routingMode, .rule)
        XCTAssertTrue(fresh.smartRoutingEnabled)
        XCTAssertTrue(fresh.adaptiveRoutingEnabled)
        XCTAssertTrue(fresh.autoSystemProxy)
        XCTAssertFalse(fresh.autoSelectEnabled)
        XCTAssertTrue(fresh.frostedGlassEnabled)

        let solidSettings = AppSettings(frostedGlassEnabled: false)
        let roundTrippedSolid = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(solidSettings))
        XCTAssertFalse(roundTrippedSolid.frostedGlassEnabled)

        let nodeA = ProxyNode(name: "Node A", protocolType: .shadowsocks, server: "198.51.100.80", port: 8388, password: "pw", method: "aes-256-gcm")
        let nodeB = ProxyNode(name: "Node B", protocolType: .shadowsocks, server: "198.51.100.81", port: 8388, password: "pw", method: "aes-256-gcm")

        // With 2+ nodes and autoSelectEnabled = true, selector defaults to "auto" urltest group
        let autoSettings = AppSettings(autoSelectEnabled: true)
        let data = try SingBoxConfigBuilder.buildJSONData(
            options: .init(nodes: [nodeA, nodeB], selectedNodeId: nodeB.id, settings: autoSettings, clashAPIPort: 19196, clashAPISecret: "auto")
        )
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        let selector = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == "proxy" })
        XCTAssertEqual(selector["default"] as? String, SingBoxConfigBuilder.autoSelectTag)
        XCTAssertEqual(selector["outbounds"] as? [String], [SingBoxConfigBuilder.autoSelectTag, nodeA.singBoxTag, nodeB.singBoxTag])

        let urltest = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == SingBoxConfigBuilder.autoSelectTag })
        XCTAssertEqual(urltest["type"] as? String, "urltest")
        XCTAssertEqual(urltest["url"] as? String, AppSettings.defaultLatencyTestURL)
        // Selected nodeB placed first as initial fallback before first sweep
        XCTAssertEqual(urltest["outbounds"] as? [String], [nodeB.singBoxTag, nodeA.singBoxTag])

        // With only 1 node, "auto" urltest group is omitted
        let singleData = try SingBoxConfigBuilder.buildJSONData(
            options: .init(nodes: [nodeA], selectedNodeId: nodeA.id, settings: autoSettings, clashAPIPort: 19196, clashAPISecret: "auto")
        )
        let singleRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: singleData) as? [String: Any])
        let singleOutbounds = try XCTUnwrap(singleRoot["outbounds"] as? [[String: Any]])
        XCTAssertFalse(singleOutbounds.contains { ($0["tag"] as? String) == SingBoxConfigBuilder.autoSelectTag })
    }

    func testLatencyTestURLMigrationAndRemoteDNSPinning() throws {
        // Legacy gstatic URL migrates to cp.cloudflare.com so WireGuard does not detour to CN IPs
        let legacyJSON = """
        {
          "latencyTestURL": "https://www.gstatic.com/generate_204",
          "mixedPort": 7890
        }
        """
        let migrated = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(migrated.latencyTestURL, AppSettings.defaultLatencyTestURL)
        XCTAssertFalse(migrated.smartRoutingEnabled)

        // Only discard old handshake-only samples. They can distort latency ordering.
        var cached = ProxyNode(name: "Tokyo", protocolType: .vless, server: "example.org", port: 443,
                               latencyMs: 24, latencyKind: .tcpHandshake, lastTestedAt: Date())
        let migratedNode = try JSONDecoder().decode(ProxyNode.self, from: JSONEncoder().encode(cached))
        XCTAssertEqual(migratedNode.id, cached.id)
        XCTAssertNil(migratedNode.latencyMs)
        XCTAssertNil(migratedNode.lastTestedAt)
        cached.latencyKind = .realProxy
        let preserved = try JSONDecoder().decode(ProxyNode.self, from: JSONEncoder().encode(cached))
        XCTAssertEqual(preserved.latencyMs, 24)

        // Custom user URL is preserved and pinned to remote DNS before geosite-cn
        let customJSON = """
        {
          "latencyTestURL": "https://www.google.com/generate_204",
          "mixedPort": 7890
        }
        """
        let custom = try JSONDecoder().decode(AppSettings.self, from: Data(customJSON.utf8))
        XCTAssertEqual(custom.latencyTestURL, "https://www.google.com/generate_204")

        let node = ProxyNode(
            name: "DNS Pin Node",
            protocolType: .shadowsocks,
            server: "198.51.100.70",
            port: 8388,
            password: "pw",
            method: "aes-256-gcm"
        )
        let manualGstatic = AppSettings(latencyTestURL: "https://www.gstatic.com/generate_204", smartRoutingEnabled: true)
        let data = try SingBoxConfigBuilder.buildJSONData(
            options: .init(nodes: [node], selectedNodeId: node.id, settings: manualGstatic, clashAPIPort: 19193, clashAPISecret: "pin")
        )
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let dns = try XCTUnwrap(root["dns"] as? [String: Any])
        let rules = try XCTUnwrap(dns["rules"] as? [[String: Any]])
        let testRuleIndex = rules.firstIndex {
            ($0["domain"] as? [String]) == ["www.gstatic.com"] && ($0["server"] as? String) == "remote"
        }
        let cnRuleIndex = rules.firstIndex {
            ($0["rule_set"] as? [String])?.contains("geosite-cn") == true
        }
        XCTAssertNotNil(testRuleIndex)
        if let testIdx = testRuleIndex, let cnIdx = cnRuleIndex {
            XCTAssertLessThan(testIdx, cnIdx, "Latency test host must resolve via remote DNS before geosite-cn")
        }
    }

    func testSubscriptionURLExtractionAndRichShareLinkParsing() throws {
        // Standalone HTTP/HTTPS subscription URL detection
        let subURL = "https://ytsub.top/v2.php?key=eyJwb3J0IjozMzEyNywicGFzc3dvcmQiOiIzZTUxYzkwNyJ9"
        XCTAssertEqual(ShareLinkParser.extractSubscriptionURLs(from: subURL), [subURL])
        XCTAssertEqual(ShareLinkParser.extractSubscriptionURLs(from: "# comment\n\(subURL)\n\(subURL)\n"), [subURL])
        XCTAssertEqual(SubscriptionFetcher.defaultName(forURL: subURL), "ytsub.top")

        // Must NOT false-positive on WireGuard .conf or Clash YAML containing URLs
        let wgConf = """
        # https://example.com/guide
        [Interface]
        PrivateKey = yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=
        [Peer]
        PublicKey = xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=
        Endpoint = 198.51.100.1:51820
        """
        XCTAssertTrue(ShareLinkParser.extractSubscriptionURLs(from: wgConf).isEmpty)

        // Unencoded UTF-8, brackets, spaces and '%' in #fragment across URI schemes + SS-2022
        let vlessRaw = "vless://11111111-1111-1111-1111-111111111111@tw01.example.com:48408?security=tls&type=tcp&sni=tw01.example.com#【官网】50% [台湾]"
        let ss2022Cred = Data("2022-blake3-aes-128-gcm:AAAAAAAAAAAAAAAAAAAAAA==:BBBBBBBBBBBBBBBBBBBBBB==".utf8).base64EncodedString()
        let ss2022Raw = "ss://\(ss2022Cred)@us5.example.com:48606#美国5"
        // Shadowrocket Base64 VLESS format
        let srPayload = Data("auto:22222222-2222-2222-2222-222222222222@jp.example.com:443".utf8).base64EncodedString()
        let srVLESS = "vless://\(srPayload)?tls=1&remarks=%E6%97%A5%E6%9C%ACSR"

        let subB64 = Data([vlessRaw, ss2022Raw, srVLESS].joined(separator: "\n").utf8).base64EncodedString()
        let parsed = ShareLinkParser.parse(text: subB64)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed[0].name, "【官网】50% [台湾]")
        XCTAssertEqual(parsed[0].tlsMode, .tls)
        XCTAssertEqual(parsed[1].protocolType, .shadowsocks)
        XCTAssertEqual(parsed[1].method, "2022-blake3-aes-128-gcm")
        XCTAssertEqual(parsed[1].password, "AAAAAAAAAAAAAAAAAAAAAA==:BBBBBBBBBBBBBBBBBBBBBB==")
        XCTAssertEqual(parsed[2].protocolType, .vless)
        XCTAssertEqual(parsed[2].uuid, "22222222-2222-2222-2222-222222222222")
        XCTAssertEqual(parsed[2].name, "日本SR")
        XCTAssertEqual(parsed[2].tlsMode, .tls)

        // Multi-line nested Clash YAML (ws-opts -> headers -> Host)
        let nestedYAML = """
        proxies:

          - name: "Nested WS"
            type: vless
            server: ws.example.com
            port: 443
            uuid: 33333333-3333-3333-3333-333333333333
            tls: true
            network: ws
            servername: ws.example.com
            ws-opts:
              path: /vless-ws
              headers:
                Host: cdn.example.com
        proxy-groups:
          - name: Proxy
        """
        let yamlNodes = ShareLinkParser.parse(text: nestedYAML)
        XCTAssertEqual(yamlNodes.count, 1)
        XCTAssertEqual(yamlNodes[0].transport, .ws)
        XCTAssertEqual(yamlNodes[0].wsPath, "/vless-ws")
        XCTAssertEqual(yamlNodes[0].wsHost, "cdn.example.com")

        // Header-based suggested subscription name extraction
        let respTitle = HTTPURLResponse(
            url: URL(string: subURL)!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["profile-title": "base64:" + Data("主力订阅".utf8).base64EncodedString()]
        )!
        XCTAssertEqual(SubscriptionFetcher.parseSuggestedName(from: respTitle), "主力订阅")

        let respDisp = HTTPURLResponse(
            url: URL(string: subURL)!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Disposition": "attachment;filename=yuntiss.icu.yaml"]
        )!
        XCTAssertEqual(SubscriptionFetcher.parseSuggestedName(from: respDisp), "yuntiss.icu")

        // Connectivity default CN target includes fallback URL
        let cnTarget = ConnectivityTarget.defaults.first { $0.id == "cn" }
        XCTAssertNotNil(cnTarget)
        XCTAssertFalse(cnTarget?.fallbackURLs.isEmpty ?? true)
    }

    func testLatencyHistoryAdaptiveToleranceAndColdStartConfirmation() {
        var history = LatencyHistory()
        XCTAssertEqual(history.sampleCount, 0)
        XCTAssertEqual(history.score, .infinity)

        history.record(nil)
        XCTAssertEqual(history.sampleCount, 0)
        XCTAssertEqual(history.score, .infinity)

        history.record(200)
        XCTAssertEqual(history.sampleCount, 1)
        history.record(230)
        XCTAssertEqual(history.sampleCount, 2)

        // Low-latency floor: 50 ms minimum tolerance
        XCTAssertEqual(LatencyHistory.switchTolerance(forBestScore: 150), 50, accuracy: 0.001)
        XCTAssertFalse(LatencyHistory.shouldSwitch(currentScore: 195, bestScore: 150))
        XCTAssertTrue(LatencyHistory.shouldSwitch(currentScore: 205, bestScore: 150))

        // High-latency relative tolerance: 20% of best score avoids churn on US/EU nodes
        XCTAssertEqual(LatencyHistory.switchTolerance(forBestScore: 600), 120, accuracy: 0.001)
        XCTAssertFalse(LatencyHistory.shouldSwitch(currentScore: 700, bestScore: 600))
        XCTAssertTrue(LatencyHistory.shouldSwitch(currentScore: 730, bestScore: 600))

        // Boundary cases
        XCTAssertTrue(LatencyHistory.shouldSwitch(currentScore: .infinity, bestScore: 200))
        XCTAssertFalse(LatencyHistory.shouldSwitch(currentScore: 200, bestScore: .infinity))

        // Cold-start confirmation targets top 3 + active node when fewer than 2 samples exist
        let nodes = (1...5).map { idx in
            ProxyNode(name: "Node-\(idx)", protocolType: .vless, server: "198.51.100.\(idx)", port: 443)
        }
        var map: [UUID: LatencyHistory] = [:]
        for (idx, node) in nodes.enumerated() {
            var h = LatencyHistory()
            h.record(100 + idx * 50)
            map[node.id] = h
        }

        // Single reachable candidate does not need confirmation
        XCTAssertTrue(LatencyHistory.confirmationTargets(from: [nodes[0]], history: map, currentID: nodes[0].id).isEmpty)

        // With 5 cold-start candidates and active node ranked 5th, confirm top 3 + active
        let coldTargets = LatencyHistory.confirmationTargets(from: nodes, history: map, currentID: nodes[4].id)
        XCTAssertEqual(coldTargets.map(\.id), [nodes[0].id, nodes[1].id, nodes[2].id, nodes[4].id])

        // Once shortlisted nodes have >= 2 samples, no extra confirmation probes are scheduled
        for id in [nodes[0].id, nodes[1].id, nodes[2].id, nodes[4].id] {
            map[id]?.record(200)
        }
        XCTAssertTrue(LatencyHistory.confirmationTargets(from: nodes, history: map, currentID: nodes[4].id).isEmpty)

        // A newly added fast node with 1 sample triggers confirmation only for itself
        let freshNode = ProxyNode(name: "Node-Fresh", protocolType: .vless, server: "198.51.100.99", port: 443)
        var freshHistory = LatencyHistory()
        freshHistory.record(80)
        map[freshNode.id] = freshHistory
        let incremental = LatencyHistory.confirmationTargets(from: nodes + [freshNode], history: map, currentID: nodes[4].id)
        XCTAssertEqual(incremental.map(\.id), [freshNode.id])

        let now = Date()
        var candidates = nodes
        for i in candidates.indices {
            candidates[i].latencyKind = .realProxy
            candidates[i].latencyMs = 200
            candidates[i].lastTestedAt = now
        }
        candidates[0].lastTestedAt = now.addingTimeInterval(-600)
        candidates[1].latencyMs = -1
        var fast = LatencyHistory()
        fast.record(200)
        var unstable = fast
        unstable.record(nil)
        unstable.record(200)
        XCTAssertGreaterThan(unstable.score, fast.score)
        var proven = fast
        proven.recordDownload(mbps: 100)
        XCTAssertLessThan(proven.score, fast.score)
        let ranked = LatencyHistory.rankedBackups(candidates, excluding: nodes[4].id,
            history: [nodes[2].id: fast, nodes[3].id: proven], since: now.addingTimeInterval(-180))
        XCTAssertEqual(ranked.map(\.id), [nodes[3].id, nodes[2].id, nodes[0].id, nodes[1].id])
    }

    func testProbeConfigDNSAndSingBoxCheck() async throws {
        let sbPath = AppSettings.defaultSingBoxPath()
        let pair1 = WireGuardHelper.generateKeyPair()
        let pair2 = WireGuardHelper.generateKeyPair()

        let wg1 = ProxyNode(
            name: "WG-1",
            protocolType: .wireguard,
            server: "engage.cloudflareclient.com",
            port: 2408,
            wireguardPrivateKey: pair1.privateKey,
            wireguardPublicKey: pair2.publicKey,
            wireguardLocalAddresses: ["172.16.0.2/32"],
            wireguardDNS: ["2606:4700:4700::1111", "9.9.9.9"]
        )
        let wg2 = ProxyNode(
            name: "WG-2",
            protocolType: .wireguard,
            server: "198.51.100.42",
            port: 51820,
            wireguardPrivateKey: pair1.privateKey,
            wireguardPublicKey: pair2.publicKey,
            wireguardLocalAddresses: ["10.9.0.2/32"]
        )
        let ss = ProxyNode(
            name: "SS-1",
            protocolType: .shadowsocks,
            server: "198.51.100.43",
            port: 8388,
            password: "pw",
            method: "aes-256-gcm"
        )

        func verifySingBoxCheck(_ data: Data) throws -> [String: Any] {
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            if FileManager.default.isExecutableFile(atPath: sbPath) {
                try assertSingBoxCheckPasses(
                    data,
                    singBoxPath: sbPath,
                    prefix: "tizi-probe",
                    context: "sing-box probe check failed"
                )
            }
            return root
        }

        // 1. Disconnected WireGuard probe detours test-host DNS through WireGuard endpoints with local fallback
        let disconnectedData = try SingBoxConfigBuilder.buildProbeJSONData(
            nodes: [wg1, wg2, ss],
            latencyTestURL: "https://cp.cloudflare.com/generate_204",
            dnsProxyPort: nil,
            clashAPIPort: 29201,
            clashAPISecret: "probe-1"
        )
        let disconnectedRoot = try verifySingBoxCheck(disconnectedData)
        let dns1 = try XCTUnwrap(disconnectedRoot["dns"] as? [String: Any])
        let servers1 = try XCTUnwrap(dns1["servers"] as? [[String: Any]])
        XCTAssertEqual(servers1.first { ($0["tag"] as? String) == "wg-dns-0" }?["server"] as? String, "9.9.9.9")
        XCTAssertEqual(servers1.first { ($0["tag"] as? String) == "wg-dns-0" }?["detour"] as? String, wg1.singBoxTag)
        XCTAssertEqual(servers1.first { ($0["tag"] as? String) == "wg-dns-1" }?["server"] as? String, "1.1.1.1")
        XCTAssertEqual(dns1["final"] as? String, "local")
        XCTAssertEqual(dns1["strategy"] as? String, "prefer_ipv4")
        let route1 = try XCTUnwrap(disconnectedRoot["route"] as? [String: Any])
        XCTAssertEqual(route1["default_domain_resolver"] as? String, "local")

        // 2. Connected WireGuard probe resolves test host over local active proxy DoH
        let connectedData = try SingBoxConfigBuilder.buildProbeJSONData(
            nodes: [wg1],
            latencyTestURL: "https://www.google.com/generate_204",
            dnsProxyPort: 7890,
            clashAPIPort: 29202,
            clashAPISecret: "probe-2"
        )
        let connectedRoot = try verifySingBoxCheck(connectedData)
        let outbounds2 = try XCTUnwrap(connectedRoot["outbounds"] as? [[String: Any]])
        XCTAssertTrue(outbounds2.contains { ($0["tag"] as? String) == "probe-dns-proxy" && ($0["server_port"] as? Int) == 7890 })
        let dns2 = try XCTUnwrap(connectedRoot["dns"] as? [String: Any])
        let servers2 = try XCTUnwrap(dns2["servers"] as? [[String: Any]])
        XCTAssertEqual(servers2.first { ($0["tag"] as? String) == "remote" }?["detour"] as? String, "probe-dns-proxy")

        // 3. Proxy-only probe needs no extra remote DNS rules
        let proxyOnlyData = try SingBoxConfigBuilder.buildProbeJSONData(
            nodes: [ss],
            latencyTestURL: AppSettings.defaultLatencyTestURL,
            dnsProxyPort: nil,
            clashAPIPort: 29203,
            clashAPISecret: "probe-3"
        )
        let proxyOnlyRoot = try verifySingBoxCheck(proxyOnlyData)
        XCTAssertNil(proxyOnlyRoot["endpoints"])
        let dns3 = try XCTUnwrap(proxyOnlyRoot["dns"] as? [String: Any])
        XCTAssertEqual((dns3["rules"] as? [[String: Any]])?.count, 0)

        // 4. Loop guard: skip WireGuard DNS detour when test host matches peer server host
        let loopGuardData = try SingBoxConfigBuilder.buildProbeJSONData(
            nodes: [wg1],
            latencyTestURL: "https://engage.cloudflareclient.com/generate_204",
            dnsProxyPort: nil,
            clashAPIPort: 29204,
            clashAPISecret: "probe-4"
        )
        let loopGuardRoot = try verifySingBoxCheck(loopGuardData)
        let dns4 = try XCTUnwrap(loopGuardRoot["dns"] as? [String: Any])
        XCTAssertEqual((dns4["rules"] as? [[String: Any]])?.count, 0)

        // 5. Live startProbe smoke test
        guard FileManager.default.isExecutableFile(atPath: sbPath) else { return }
        let manager = SingBoxProcessManager()
        defer { manager.stop() }
        let api = try await manager.startProbe(
            binaryPath: sbPath,
            nodes: [wg1, ss],
            latencyTestURL: AppSettings.defaultLatencyTestURL,
            dnsProxyPort: nil
        )
        let healthy = await api.healthCheck()
        XCTAssertTrue(healthy)
        manager.stop()
        XCTAssertFalse(manager.isRunning)
    }

    func testNetworkInterfaceInspectorParsesPhysicalMultiNICAndTUN() {
        let hardware: [String: HardwareInterfaceRecord] = [
            "en8": HardwareInterfaceRecord(
                bsdName: "en8",
                localizedName: "VOS_5G",
                interfaceType: "Ethernet",
                macAddress: "2a:b9:26:ce:8c:02"
            ),
            "en0": HardwareInterfaceRecord(
                bsdName: "en0",
                localizedName: "Wi-Fi",
                interfaceType: "IEEE80211",
                macAddress: "34:b1:eb:f1:27:aa"
            ),
            "en4": HardwareInterfaceRecord(
                bsdName: "en4",
                localizedName: "Ethernet Adapter (en4)",
                interfaceType: "Ethernet",
                macAddress: "ee:eb:56:10:81:2e"
            )
        ]

        // 1. Multi-NIC with TUN/VPN present + hidden internal link-local adapter
        let values: [String: [String: Any]] = [
            "State:/Network/Global/IPv4": [
                "PrimaryInterface": "utun4",
                "Router": "172.19.0.1"
            ],
            "State:/Network/Global/DNS": [
                "ServerAddresses": ["172.19.0.2"]
            ],
            "Setup:/Network/Global/IPv4": [
                "ServiceOrder": ["svc-vpn", "svc-tailscale", "svc-5g", "svc-hidden", "svc-wifi"]
            ],
            "Setup:/Network/Service/svc-vpn": ["UserDefinedName": "Office WG"],
            "Setup:/Network/Service/svc-vpn/Interface": ["Type": "VPN", "SubType": "com.wireguard.macos"],
            "Setup:/Network/Service/svc-tailscale": ["UserDefinedName": "Tailscale"],
            "Setup:/Network/Service/svc-tailscale/Interface": ["DeviceName": "utun3", "Type": "Ethernet"],
            "State:/Network/Service/svc-tailscale/IPv4": ["Addresses": ["100.64.0.1"], "InterfaceName": "utun3"],
            "Setup:/Network/Service/svc-5g": ["UserDefinedName": "VOS_5G"],
            "Setup:/Network/Service/svc-5g/Interface": [
                "DeviceName": "en8",
                "Hardware": "Ethernet",
                "Type": "Ethernet",
                "UserDefinedName": "VOS_5G"
            ],
            "State:/Network/Service/svc-5g/IPv4": [
                "Addresses": ["192.168.225.27"],
                "SubnetMasks": ["255.255.255.0"],
                "Router": "192.168.225.1",
                "InterfaceName": "en8"
            ],
            "State:/Network/Service/svc-5g/DNS": [
                "ServerAddresses": ["192.168.225.1"]
            ],
            "State:/Network/Interface/en8/Link": ["Active": 1],
            "Setup:/Network/Service/svc-hidden": ["UserDefinedName": "Ethernet Adapter (en4)"],
            "Setup:/Network/Service/svc-hidden/Interface": [
                "DeviceName": "en4",
                "Hardware": "Ethernet",
                "Type": "Ethernet",
                "HiddenConfiguration": 1
            ],
            "State:/Network/Service/svc-hidden/IPv4": [
                "Addresses": ["169.254.12.34"],
                "InterfaceName": "en4"
            ],
            "Setup:/Network/Service/svc-wifi": ["UserDefinedName": "Wi-Fi"],
            "Setup:/Network/Service/svc-wifi/Interface": [
                "DeviceName": "en0",
                "Hardware": "AirPort",
                "Type": "Ethernet",
                "UserDefinedName": "Wi-Fi"
            ],
            "State:/Network/Service/svc-wifi/IPv4": [
                "Addresses": ["192.168.1.50"],
                "SubnetMasks": ["255.255.255.0"],
                "Router": "192.168.1.1",
                "InterfaceName": "en0"
            ],
            "State:/Network/Service/svc-wifi/IPv6": [
                "Addresses": ["fe80::1234", "240e:abcd::1"],
                "InterfaceName": "en0"
            ]
        ]

        let snapshot = NetworkInterfaceInspector.parseSnapshot(
            dynamicStoreValues: values,
            hardwarePorts: hardware,
            isConnected: true,
            preferredBSDNames: ["utun4", "en8"],
            fallbackKind: .wiredEthernet
        )

        XCTAssertTrue(snapshot.isConnected)
        XCTAssertEqual(snapshot.primary?.displayName, "VOS_5G")
        XCTAssertEqual(snapshot.primary?.bsdName, "en8")
        XCTAssertEqual(snapshot.primary?.kind, .wiredEthernet)
        XCTAssertEqual(snapshot.primary?.ipv4Addresses, ["192.168.225.27"])
        XCTAssertEqual(snapshot.primary?.subnetMask, "255.255.255.0")
        XCTAssertEqual(snapshot.primary?.router, "192.168.225.1")
        XCTAssertEqual(snapshot.primary?.dnsServers, ["192.168.225.1"])
        XCTAssertEqual(snapshot.primary?.macAddress, "2a:b9:26:ce:8c:02")
        XCTAssertEqual(snapshot.barTitle, "VOS_5G")
        XCTAssertEqual(snapshot.barBSDName, "en8")
        XCTAssertEqual(snapshot.symbolName, "network")
        XCTAssertTrue(snapshot.tooltip(hidden: false).contains("192.168.225.27"))
        XCTAssertFalse(snapshot.tooltip(hidden: true).contains("192.168.225.27"))

        // Hidden link-local adapter and VPNs are excluded; Wi-Fi is listed as secondary with AirPort -> .wifi
        XCTAssertEqual(snapshot.otherActiveInterfaces.count, 1)
        let secondary = snapshot.otherActiveInterfaces[0]
        XCTAssertEqual(secondary.displayName, "Wi-Fi")
        XCTAssertEqual(secondary.bsdName, "en0")
        XCTAssertEqual(secondary.kind, .wifi)
        XCTAssertEqual(secondary.ipv6Addresses, ["240e:abcd::1"])

        // 2. Primary Wi-Fi selected via PrimaryService
        var wifiPrimaryValues = values
        wifiPrimaryValues["State:/Network/Global/IPv4"] = [
            "PrimaryInterface": "en0",
            "PrimaryService": "svc-wifi",
            "Router": "192.168.1.1"
        ]
        let wifiSnapshot = NetworkInterfaceInspector.parseSnapshot(
            dynamicStoreValues: wifiPrimaryValues,
            hardwarePorts: hardware,
            isConnected: true,
            preferredBSDNames: ["en0"],
            fallbackKind: .wifi
        )
        XCTAssertEqual(wifiSnapshot.primary?.displayName, "Wi-Fi")
        XCTAssertEqual(wifiSnapshot.symbolName, "wifi")
        XCTAssertEqual(wifiSnapshot.otherActiveInterfaces.map(\.bsdName), ["en8"])

        // 3. Name containing BSD device avoids duplicate suffix
        let namedDetail = NetworkInterfaceDetail(
            serviceID: "svc-en4",
            displayName: "Ethernet Adapter (en4)",
            hardwareName: "Ethernet Adapter (en4)",
            bsdName: "en4",
            kind: .wiredEthernet
        )
        XCTAssertFalse(namedDetail.showsSeparateBSDName)
        XCTAssertNil(namedDetail.distinctHardwareName)

        // 4. Disconnected snapshot (verify both ZH and EN regardless of host OS locale)
        defer { L10n.setLanguage(.system) }
        let offline = NetworkInterfaceInspector.parseSnapshot(
            dynamicStoreValues: values,
            hardwarePorts: hardware,
            isConnected: false,
            preferredBSDNames: [],
            fallbackKind: .wifi
        )
        XCTAssertFalse(offline.isConnected)
        XCTAssertNil(offline.primary)
        L10n.setLanguage(.zhHans)
        XCTAssertEqual(offline.barTitle, "网络已断开")
        L10n.setLanguage(.english)
        XCTAssertEqual(offline.barTitle, "Offline")
        XCTAssertNil(offline.barBSDName)
        XCTAssertEqual(offline.symbolName, "wifi.slash")

        // 5. Live smoke test against current macOS dynamic store
        let live = NetworkInterfaceInspector.currentSnapshot()
        XCTAssertFalse(live.barTitle.isEmpty)
    }

    func testAppLanguageLocalizationAndEnglishTrafficAccounting() throws {
        defer { L10n.setLanguage(.system) }

        // 1. System language resolution
        XCTAssertEqual(AppLanguage.systemResolved(preferredLanguages: ["zh-Hans-CN", "en-US"]), .zhHans)
        XCTAssertEqual(AppLanguage.systemResolved(preferredLanguages: ["zh-Hant-TW"]), .zhHans)
        XCTAssertEqual(AppLanguage.systemResolved(preferredLanguages: ["en-US", "zh-Hans-CN"]), .english)
        XCTAssertEqual(AppLanguage.systemResolved(preferredLanguages: ["ja-JP"]), .english)

        // 2. AppSettings backward-compatible Codable default & round-trip
        let legacyJSON = Data("{\"mixedPort\":7890}".utf8)
        let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.language, .system)

        var englishSettings = AppSettings()
        englishSettings.language = .english
        let encoded = try JSONEncoder().encode(englishSettings)
        let decodedEnglish = try JSONDecoder().decode(AppSettings.self, from: encoded)
        XCTAssertEqual(decodedEnglish.language, .english)

        // 3. Live ZH <-> EN switching across TiziCore models
        L10n.setLanguage(.english)
        XCTAssertEqual(RoutingMode.rule.title, "Smart Routing")
        XCTAssertEqual(AppAppearance.system.title, "System")
        XCTAssertEqual(AppLanguage.system.title, "System")
        XCTAssertEqual(AppLanguage.zhHans.title, "简体中文")
        XCTAssertEqual(AppLanguage.english.title, "English")
        XCTAssertEqual(NetworkInterfaceKind.wiredEthernet.label, "Ethernet")
        XCTAssertEqual(ConnectivityTarget.defaults.first(where: { $0.id == "cn" })?.name, "Domestic Direct")

        let offline = NetworkInterfaceSnapshot(isConnected: false, primary: nil, activeInterfaces: [], fallbackKind: .wiredEthernet)
        XCTAssertEqual(offline.barTitle, "Offline")

        // 4. Proxy traffic accounting must remain accurate when UI language is English
        let proxyItem = ActiveConnectionItem(
            id: "c1",
            host: "example.com",
            destinationPort: "443",
            network: "TCP",
            upload: 100,
            download: 500,
            start: Date(),
            chains: ["proxy"],
            rule: "final",
            processPath: "/Applications/Safari.app/Contents/MacOS/Safari"
        )
        XCTAssertEqual(proxyItem.outboundLabel, "Proxy")
        XCTAssertTrue(proxyItem.isProxy)
        XCTAssertFalse(proxyItem.isDirect)
        XCTAssertFalse(proxyItem.isBlocked)
        let snap = ActivitySnapshot(items: [proxyItem], previous: [:], since: Date().addingTimeInterval(-1), now: Date())
        XCTAssertEqual(snap.proxyBytes, 600)
        XCTAssertEqual(snap.directBytes, 0)

        L10n.setLanguage(.zhHans)
        XCTAssertEqual(RoutingMode.rule.title, "智能分流")
        XCTAssertEqual(proxyItem.outboundLabel, "代理")
        XCTAssertEqual(offline.barTitle, "网络已断开")

        // 5. All English catalog values are non-empty
        XCTAssertGreaterThan(L10n.enTable.count, 400)
        for (zh, en) in L10n.enTable {
            XCTAssertFalse(en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty English translation for: \(zh)")
        }
    }

    func testSubscriptionFetcherHostileUserInfoAndRFC6266Filename() throws {
        XCTAssertNil(SubscriptionFetcher.parseUserInfoHeader("upload=inf; download=nan; total=1e30; expire=-5"))
        let mixed = try XCTUnwrap(
            SubscriptionFetcher.parseUserInfoHeader("upload=12345678901234567; download=inf; total=9007199254740993; expire=nan")
        )
        XCTAssertEqual(mixed.uploadBytes, 12_345_678_901_234_567)
        XCTAssertEqual(mixed.downloadBytes, 0)
        XCTAssertEqual(mixed.totalBytes, 9_007_199_254_740_993)
        XCTAssertNil(mixed.expireAt)

        let url = try XCTUnwrap(URL(string: "https://example.com/sub"))
        let response = try XCTUnwrap(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Disposition": "attachment; filename=\"ascii-fallback.yaml\"; filename*=UTF-8''%E4%B8%BB%E5%8A%9B%E8%AE%A2%E9%98%85.yaml"
            ]
        ))
        XCTAssertEqual(SubscriptionFetcher.parseSuggestedName(from: response), "主力订阅")
    }

    func testActivitySnapshotNearZeroElapsedAndLedgerPruning() {
        let now = Date()
        let item = ActiveConnectionItem(
            id: "fast",
            host: "example.com",
            destinationPort: "443",
            network: "TCP",
            upload: 0,
            download: 100_000,
            start: now,
            chains: ["proxy"],
            rule: "final",
            processPath: "/Applications/Safari.app/Contents/MacOS/Safari"
        )
        let subMs = ActivitySnapshot(items: [item], previous: ["fast": 0], since: now.addingTimeInterval(-0.0001), now: now)
        XCTAssertEqual(subMs.proxyBytes, 100_000)
        XCTAssertEqual(subMs.apps["Safari"]?.rate, 0)

        var ledger = TrafficLedgerData()
        for dayOffset in (0..<50).reversed() {
            let day = Calendar.current.date(byAdding: .day, value: -dayOffset, to: now)!
            ledger.recordRoutes(proxy: 100, direct: -50, on: day)
        }
        XCTAssertLessThanOrEqual(ledger.daily.count, 46)
        XCTAssertEqual(ledger.todayRecord(referenceDate: now).observedDirect, 0)
        XCTAssertEqual(ledger.todayRecord(referenceDate: now).observedProxy, 100)
    }

    func testShareLinkParserProtocolEdgeCasesAndExportRoundTrips() throws {
        let hy2 = try XCTUnwrap(ShareLinkParser.parseURI("hy2://alice:secret@hy.example.com:8443?sni=hy.example.com&alpn=h3&upmbps=100&downmbps=200&insecure=1#Hy2"))
        XCTAssertEqual(hy2.password, "alice:secret")
        XCTAssertEqual(hy2.alpn, ["h3"])
        XCTAssertEqual(hy2.upMbps, 100)
        XCTAssertEqual(hy2.downMbps, 200)
        let hy2Reparsed = try XCTUnwrap(ShareLinkParser.parseURI(ShareLinkParser.exportURI(for: hy2)))
        XCTAssertEqual(hy2Reparsed.password, "alice:secret")
        XCTAssertEqual(hy2Reparsed.alpn, ["h3"])
        XCTAssertEqual(hy2Reparsed.upMbps, 100)
        XCTAssertEqual(hy2Reparsed.downMbps, 200)
        XCTAssertTrue(hy2Reparsed.allowInsecure)

        let ss = try XCTUnwrap(ShareLinkParser.parseURI("ss://2022-blake3-aes-128-gcm:mykey123@[2001:db8::1]:8388#SS2022"))
        XCTAssertEqual(ss.method, "2022-blake3-aes-128-gcm")
        XCTAssertEqual(ss.password, "mykey123")
        XCTAssertEqual(ss.server, "2001:db8::1")
        let ssExported = ShareLinkParser.exportURI(for: ss)
        XCTAssertTrue(ssExported.contains("[2001:db8::1]:8388"))
        XCTAssertEqual(ShareLinkParser.parseURI(ssExported)?.password, "mykey123")

        let trojan = try XCTUnwrap(ShareLinkParser.parseURI("trojan://pw@t.example.com:443?security=reality&type=grpc&serviceName=svc&sni=s.example.com&pbk=PUBKEY&sid=ab12&alpn=h2&allowInsecure=1#Trojan"))
        let trojanReparsed = try XCTUnwrap(ShareLinkParser.parseURI(ShareLinkParser.exportURI(for: trojan)))
        XCTAssertEqual(trojanReparsed.grpcServiceName, "svc")
        XCTAssertEqual(trojanReparsed.realityPublicKey, "PUBKEY")
        XCTAssertEqual(trojanReparsed.realityShortId, "ab12")
        XCTAssertEqual(trojanReparsed.alpn, ["h2"])

        let tuic = try XCTUnwrap(ShareLinkParser.parseURI("tuic://11111111-1111-1111-1111-111111111111:tuicpass@tuic.example.com:443?alpn=h3&allow_insecure=1&congestion_control=bbr#TUIC"))
        let tuicReparsed = try XCTUnwrap(ShareLinkParser.parseURI(ShareLinkParser.exportURI(for: tuic)))
        XCTAssertEqual(tuicReparsed.password, "tuicpass")
        XCTAssertTrue(tuicReparsed.allowInsecure)
        XCTAssertEqual(tuicReparsed.alpn, ["h3"])

        let socks = try XCTUnwrap(ShareLinkParser.parseURI("socks5://user1:pass1@198.51.100.5:1080#Socks"))
        let socksReparsed = try XCTUnwrap(ShareLinkParser.parseURI(ShareLinkParser.exportURI(for: socks)))
        XCTAssertEqual(socksReparsed.username, "user1")
        XCTAssertEqual(socksReparsed.password, "pass1")

        XCTAssertNil(ShareLinkParser.parseURI("ss://YWVzLTI1Ni1nY206cHc=@198.51.100.1:70000#BadPort"))
        XCTAssertNil(ShareLinkParser.parseURI("trojan://pw@example.com:0#ZeroPort"))

        let yaml = """
        proxies:
          - name: InlineCommentSS
            type: ss
            server: 198.51.100.10 # primary host
            port: 8388 # port comment
            cipher: aes-256-gcm
            password: pass#notcomment
          - name: InlineTUIC
            type: tuic
            server: tuic.example.com
            port: 443
            uuid: 11111111-1111-1111-1111-111111111111
            password: secret
            alpn: [h3]
        """
        let parsedYAML = ShareLinkParser.parse(text: yaml)
        XCTAssertEqual(parsedYAML.count, 2)
        XCTAssertEqual(parsedYAML[0].server, "198.51.100.10")
        XCTAssertEqual(parsedYAML[0].port, 8388)
        XCTAssertEqual(parsedYAML[0].password, "pass#notcomment")
        XCTAssertEqual(parsedYAML[1].protocolType, .tuic)
        XCTAssertEqual(parsedYAML[1].alpn, ["h3"])
    }

    func testConfigBuilderProbeSkipsMalformedWireGuardAndNoQUICUTLS() throws {
        let goodSS = ProxyNode(name: "SS", protocolType: .shadowsocks, server: "198.51.100.1", port: 8388, password: "pw", method: "aes-256-gcm")
        let badWG = ProxyNode(name: "BrokenWG", protocolType: .wireguard, server: "198.51.100.2", port: 51820)
        let hy2WithFP = ProxyNode(name: "Hy2", protocolType: .hysteria2, server: "198.51.100.3", port: 443, password: "pw", tlsMode: .tls, fingerprint: "chrome")

        let probeData = try SingBoxConfigBuilder.buildProbeJSONData(
            nodes: [goodSS, badWG, hy2WithFP],
            clashAPIPort: 19290,
            clashAPISecret: "probe-sec"
        )
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: probeData) as? [String: Any])
        XCTAssertNil(root["endpoints"])
        let hy2Outbound = SingBoxConfigBuilder.buildOutbound(for: hy2WithFP)
        let hy2TLS = hy2Outbound["tls"] as? [String: Any]
        XCTAssertNil(hy2TLS?["utls"], "QUIC protocols must never emit uTLS")

        let sbPath = AppSettings.defaultSingBoxPath()
        if FileManager.default.isExecutableFile(atPath: sbPath) {
            try assertSingBoxCheckPasses(probeData, singBoxPath: sbPath, prefix: "tizi-probe-filter")
        }

        var renamed = goodSS
        renamed.name = "Renamed"
        renamed.latencyMs = 42
        renamed.isPinned = true
        XCTAssertTrue(goodSS.hasSameOutboundConfig(as: renamed))
        var moved = goodSS
        moved.port = 8389
        XCTAssertFalse(goodSS.hasSameOutboundConfig(as: moved))

        XCTAssertEqual(ExitIPInfo(ip: "1.1.1.1", countryCode: "--", country: "", city: "", isp: "").flagEmoji, "🌐")
        XCTAssertEqual(ExitIPInfo(ip: "1.1.1.1", countryCode: "JP", country: "Japan", city: "", isp: "").flagEmoji, "🇯🇵")
        var settings = AppSettings()
        settings.domainNodes["Example.COM"] = goodSS.id
        XCTAssertEqual(settings.domainRoutes["example.com"], .node(goodSS.id))
    }

    func testConfigStoreAsyncWriteAndReadYourOwnWrites() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("tizi-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let store = ConfigStore(baseDirectory: tmpDir)
        let node = ProxyNode(name: "Saved", protocolType: .shadowsocks, server: "198.51.100.9", port: 8388, password: "pw", method: "aes-256-gcm")
        store.saveNodesAsync([node])
        let loaded = store.loadNodes()
        XCTAssertEqual(loaded.map(\.id), [node.id])
        let attrs = try FileManager.default.attributesOfItem(atPath: tmpDir.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    @MainActor
    func testAdaptiveRoutingHostnameAndPreferredThresholds() {
        XCTAssertEqual(AdaptiveRouting.hostname("https://Example.COM/path?q=1"), "example.com")
        XCTAssertNil(AdaptiveRouting.hostname("http://example.com"))
        XCTAssertNil(AdaptiveRouting.hostname("198.51.100.1"))
        XCTAssertNil(AdaptiveRouting.hostname("printer.local"))
        XCTAssertNil(AdaptiveRouting.hostname("https://user:pass@example.com"))

        XCTAssertEqual(AdaptiveRouting.preferred(direct: [50, 60], proxy: [300, 320], affinity: nil), .direct)
        XCTAssertEqual(AdaptiveRouting.preferred(direct: [100, 100], proxy: [120, 120], affinity: .proxy), .proxy)
        XCTAssertNil(AdaptiveRouting.preferred(direct: [100], proxy: [200], affinity: nil))
    }

    func testSingBoxProcessManagerStripANSIAndPortBounds() {
        XCTAssertEqual(SingBoxProcessManager.stripANSI("\u{1B}[32mINFO\u{1B}[0m connected"), "INFO connected")
        XCTAssertEqual(SingBoxProcessManager.stripANSI("plain log line"), "plain log line")
        XCTAssertFalse(SingBoxProcessManager.isPortAvailable(0))
        XCTAssertFalse(SingBoxProcessManager.isPortAvailable(-1))
        XCTAssertFalse(SingBoxProcessManager.isPortAvailable(65536))
        let port = SingBoxProcessManager.findAvailablePort(preferred: 65535)
        XCTAssertTrue((1...65535).contains(port))
    }

    func testProxyHelperBundleFingerprintDetectsChanges() throws {
        let tmpBundle = FileManager.default.temporaryDirectory
            .appendingPathComponent("tizi-helper-fp-\(UUID().uuidString).app", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpBundle) }

        let execURL = tmpBundle.appendingPathComponent(ProxyHelper.executableRelativePath)
        let plistURL = tmpBundle.appendingPathComponent(ProxyHelper.plistRelativePath)
        try FileManager.default.createDirectory(at: execURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        XCTAssertNil(ProxyHelper.bundleFingerprint(appBundleURL: tmpBundle))

        try Data("helper-binary-v1".utf8).write(to: execURL)
        XCTAssertNil(ProxyHelper.bundleFingerprint(appBundleURL: tmpBundle))

        try Data("plist-v1".utf8).write(to: plistURL)
        let fp1 = try XCTUnwrap(ProxyHelper.bundleFingerprint(appBundleURL: tmpBundle))
        XCTAssertEqual(fp1.count, 64)
        XCTAssertEqual(ProxyHelper.bundleFingerprint(appBundleURL: tmpBundle), fp1)

        try Data("helper-binary-v2".utf8).write(to: execURL)
        let fp2 = try XCTUnwrap(ProxyHelper.bundleFingerprint(appBundleURL: tmpBundle))
        XCTAssertNotEqual(fp1, fp2)

        try Data("plist-v2".utf8).write(to: plistURL)
        let fp3 = try XCTUnwrap(ProxyHelper.bundleFingerprint(appBundleURL: tmpBundle))
        XCTAssertNotEqual(fp2, fp3)
    }

    func testAppResourcesBundledResourceURLSupportsNativeAndSwiftBuildLayouts() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tizi-res-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        func makeAppBundle(named name: String) throws -> (bundle: Bundle, resourcesDir: URL) {
            let appURL = root.appendingPathComponent("\(name).app", isDirectory: true)
            let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
            let resources = contents.appendingPathComponent("Resources", isDirectory: true)
            try fm.createDirectory(at: resources, withIntermediateDirectories: true)
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
            <key>CFBundleIdentifier</key><string>com.tizi.test.\(name)</string>
            <key>CFBundlePackageType</key><string>APPL</string>
            </dict></plist>
            """
            try Data(plist.utf8).write(to: contents.appendingPathComponent("Info.plist"))
            let bundle = try XCTUnwrap(Bundle(url: appURL))
            return (bundle, resources)
        }

        // 1. Native SwiftPM flat bundle inside Contents/Resources/Tizi_Tizi.bundle/Tizi.svg
        let (nativeApp, nativeResources) = try makeAppBundle(named: "NativeApp")
        let flatSVG = nativeResources.appendingPathComponent("Tizi_Tizi.bundle/Tizi.svg")
        try fm.createDirectory(at: flatSVG.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("<svg/>".utf8).write(to: flatSVG)
        let resolvedFlat = AppResources.bundledResourceURL(
            named: "Tizi",
            withExtension: "svg",
            mainBundle: nativeApp,
            currentDirectoryPath: root.path
        )
        XCTAssertEqual(resolvedFlat?.standardizedFileURL, flatSVG.standardizedFileURL)

        // 2. SwiftBuild structured bundle inside Contents/Resources/Tizi_Tizi.bundle/Contents/Resources/Tizi.svg
        let (swiftBuildApp, swiftBuildResources) = try makeAppBundle(named: "SwiftBuildApp")
        let nestedSVG = swiftBuildResources.appendingPathComponent("Tizi_Tizi.bundle/Contents/Resources/Tizi.svg")
        try fm.createDirectory(at: nestedSVG.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("<svg/>".utf8).write(to: nestedSVG)
        let resolvedNested = AppResources.bundledResourceURL(
            named: "Tizi",
            withExtension: "svg",
            mainBundle: swiftBuildApp,
            currentDirectoryPath: root.path
        )
        XCTAssertEqual(resolvedNested?.standardizedFileURL, nestedSVG.standardizedFileURL)

        // 3. Direct resource in Contents/Resources/Tizi.svg
        let (directApp, directResources) = try makeAppBundle(named: "DirectApp")
        let directSVG = directResources.appendingPathComponent("Tizi.svg")
        try Data("<svg/>".utf8).write(to: directSVG)
        let resolvedDirect = AppResources.bundledResourceURL(
            named: "Tizi",
            withExtension: "svg",
            mainBundle: directApp,
            currentDirectoryPath: root.path
        )
        XCTAssertEqual(resolvedDirect?.standardizedFileURL, directSVG.standardizedFileURL)

        // 4. CLI build directory layout (<binDir>/Tizi_Tizi.bundle/Tizi.svg)
        let cliDir = root.appendingPathComponent("cli-bin", isDirectory: true)
        let cliSVG = cliDir.appendingPathComponent("Tizi_Tizi.bundle/Tizi.svg")
        try fm.createDirectory(at: cliSVG.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("<svg/>".utf8).write(to: cliSVG)
        let cliBundle = try XCTUnwrap(Bundle(url: cliDir))
        let resolvedCLI = AppResources.bundledResourceURL(
            named: "Tizi",
            withExtension: "svg",
            mainBundle: cliBundle,
            currentDirectoryPath: root.path
        )
        XCTAssertEqual(resolvedCLI?.standardizedFileURL, cliSVG.standardizedFileURL)

        // 5. Missing resource returns nil instead of trapping
        let (emptyApp, _) = try makeAppBundle(named: "EmptyApp")
        XCTAssertNil(AppResources.bundledResourceURL(
            named: "Tizi",
            withExtension: "svg",
            mainBundle: emptyApp,
            currentDirectoryPath: root.path
        ))

        // 6. Workspace fallback resolves when bundle has no copy
        let fallbackSVG = root.appendingPathComponent("Sources/Tizi/AppIcon.icon/Assets/Tizi.svg")
        try fm.createDirectory(at: fallbackSVG.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("<svg/>".utf8).write(to: fallbackSVG)
        let resolvedWorkspace = AppResources.bundledResourceURL(
            named: "Tizi",
            withExtension: "svg",
            mainBundle: emptyApp,
            workspaceRelativePath: "Sources/Tizi/AppIcon.icon/Assets/Tizi.svg",
            currentDirectoryPath: root.path
        )
        XCTAssertEqual(resolvedWorkspace?.standardizedFileURL, fallbackSVG.standardizedFileURL)
    }
}
