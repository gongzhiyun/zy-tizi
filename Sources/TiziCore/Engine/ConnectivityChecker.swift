import Foundation

/// Only exact HTTPS hosts are learned. The two local rule sets belong to one running core.
@MainActor
public final class AdaptiveRouting {
    private struct Choice {
        let route: ServiceRoute
        let expires: Date
    }

    public let directory: URL
    private let fixedSuffixes: [String]
    private let testHost: String?
    private var choices: [String: Choice] = [:]
    private var failures: [String: Date] = [:]
    private var cooldown: [String: Date] = [:]
    private var nextAutomaticCheck = Date.distantPast
    private var checks: [String: Task<String, Never>] = [:]
    private var stalledIDs: Set<String> = []
    private var respondedIDs: Set<String> = []
    private var started = Date()

    public init(directory: URL, settings: AppSettings) throws {
        self.directory = directory
        let custom = Array(settings.domainRoutes.keys)
        fixedSuffixes = custom.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
            + settings.serviceRoutes.keys.flatMap(\.domainSuffixes)
        testHost = URL(string: settings.latencyTestURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try publish()
    }

    private func publish() throws {
        for route in ServiceRoute.allCases {
            let hosts = choices.keys.filter { choices[$0]?.route == route }.sorted()
            let rules = hosts.isEmpty ? [] : [["domain": hosts]]
            let data = try JSONSerialization.data(withJSONObject: ["version": 3, "rules": rules])
            try data.write(to: route.adaptiveFile(in: directory), options: .atomic)
        }
    }

    public func reset() {
        checks.values.forEach { $0.cancel() }
        checks.removeAll()
        stalledIDs.removeAll()
        respondedIDs.removeAll()
        failures.removeAll()
        cooldown.removeAll()
        started = Date()
        nextAutomaticCheck = .distantPast
        if !choices.isEmpty {
            choices.removeAll()
            try? publish()
        }
    }

    static func hostname(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = value.contains("://") ? value : "https://" + value
        guard let url = URL(string: address), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let raw = url.host?.lowercased() else { return nil }
        let host = raw.hasSuffix(".") ? String(raw.dropLast()) : raw
        let parts = host.components(separatedBy: ".")
        guard host.count <= 253, parts.count > 1, let suffix = parts.last,
              suffix.first?.isLetter == true,
              !["local", "localhost", "localdomain", "lan", "home", "internal", "arpa", "test", "invalid"].contains(suffix),
              parts.allSatisfy({ part in
                  (1...63).contains(part.count) && !part.hasPrefix("-") && !part.hasSuffix("-")
                      && part.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }) else { return nil }
        return host
    }

    private func fixed(_ host: String) -> Bool {
        host == testHost || fixedSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    public func observeError(_ line: String, api: ClashAPIClient) {
        // Ignore node health checks, DNS lookups without a port and deliberately rejected traffic.
        guard let start = line.range(of: "connection: open connection to "),
              let end = line.range(of: ":443 using outbound/", range: start.upperBound..<line.endIndex),
              let host = Self.hostname(String(line[start.upperBound..<end.lowerBound])),
              !fixed(host) else { return }
        recordFailure(host, api: api, now: Date())
    }

    private func recordFailure(_ host: String, api: ClashAPIClient, now: Date) {
        guard cooldown[host].map({ $0 <= now }) ?? true else { return }
        cooldown[host] = nil
        if let previous = failures[host], now.timeIntervalSince(previous) < 90 {
            schedule(host, api: api, now: now)
        } else {
            if failures.count >= 256 {
                failures = failures.filter { now.timeIntervalSince($0.value) < 90 }
            }
            if failures.count < 256 {
                failures[host] = now
            }
        }
    }

    public func observe(_ connections: [ActiveConnectionItem], api: ClashAPIClient, now: Date = Date()) {
        cooldown = cooldown.filter { $0.value > now }
        failures = failures.filter { now.timeIntervalSince($0.value) < 90 }
        var stalled: [String] = []
        var responded: Set<String> = []
        var active: Set<String> = []
        let ids = Set(connections.map(\.id))
        stalledIDs.formIntersection(ids)
        respondedIDs.formIntersection(ids)
        for item in connections where item.network == "TCP" && item.destinationPort == "443" {
            guard let start = item.start, start >= started else { continue }
            let host = item.host.lowercased()
            active.insert(host)
            if item.download > 0 {
                if respondedIDs.insert(item.id).inserted {
                    failures[host] = nil
                    responded.insert(host)
                }
            } else if item.upload > 0, now.timeIntervalSince(start) >= 6, stalledIDs.insert(item.id).inserted {
                stalled.append(host)
            }
        }
        let expired = choices.compactMap { $0.value.expires <= now ? $0.key : nil }
        if !expired.isEmpty {
            for host in expired { choices[host] = nil }
            try? publish()
            for host in expired where active.contains(host) { schedule(host, api: api, now: now) }
        }
        for host in stalled where !responded.contains(host) {
            guard Self.hostname(host) == host, !fixed(host) else { continue }
            recordFailure(host, api: api, now: now)
        }
    }

    private func schedule(_ host: String, api: ClashAPIClient, now: Date) {
        guard now >= nextAutomaticCheck, checks.isEmpty, cooldown[host].map({ $0 <= now }) ?? true else { return }
        nextAutomaticCheck = now.addingTimeInterval(10)
        _ = begin(host, api: api)
    }

    public func diagnose(_ input: String, api: ClashAPIClient) async -> String {
        guard let host = Self.hostname(input) else { return L10n.tr("请输入公网域名或 HTTPS 网址。") }
        guard !fixed(host) else { return L10n.tr("该域名已指定线路或用于测速，保留原规则，不发起探测。") }
        let check = checks[host] ?? begin(host, api: api)
        return await check.value
    }

    private func begin(_ host: String, api: ClashAPIClient) -> Task<String, Never> {
        failures[host] = nil
        cooldown[host] = Date().addingTimeInterval(120)
        let task = Task {
            let url = "https://\(host)/"
            var direct: [Int] = []
            var proxy: [Int] = []
            for _ in 0..<2 {
                async let d = api.testDelay(tag: "direct", url: url, timeoutMs: 4000)
                async let p = api.testDelay(tag: "proxy", url: url, timeoutMs: 4000)
                let pair = await (d, p)
                guard !Task.isCancelled else { return L10n.tr("网络或节点已变化，诊断已取消。") }
                if let ms = pair.0 { direct.append(ms) }
                if let ms = pair.1 { proxy.append(ms) }
            }
            checks[host] = nil
            return finish(host, direct: direct, proxy: proxy)
        }
        checks[host] = task
        return task
    }

    // Require two successes. Keep the current path when the latency advantage is small.
    static func preferred(direct: [Int], proxy: [Int], affinity: ServiceRoute?) -> ServiceRoute? {
        guard direct.count == 2 || proxy.count == 2 else { return nil }
        if direct.count != proxy.count { return direct.count > proxy.count ? .direct : .proxy }
        let d = direct.reduce(0, +) / 2
        let p = proxy.reduce(0, +) / 2
        guard abs(d - p) >= max(80, max(d, p) / 4) else { return affinity }
        return d < p ? .direct : .proxy
    }

    private func finish(_ host: String, direct: [Int], proxy: [Int]) -> String {
        func summary(_ samples: [Int]) -> String {
            samples.isEmpty
                ? L10n.tr("未连通")
                : L10n.tr("\(samples.reduce(0, +) / samples.count) ms（\(samples.count)/2）", "\(samples.reduce(0, +) / samples.count) ms (\(samples.count)/2)")
        }
        let report = L10n.tr(
            "直连 \(summary(direct))   ·   代理 \(summary(proxy))\n",
            "Direct \(summary(direct))   ·   Proxy \(summary(proxy))\n"
        )
        var affinity = choices[host]?.route
        if affinity == nil, let service = RoutingService.allCases.first(where: { group in
            group.domainSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
        }) {
            affinity = choices.filter { entry in
                service.domainSuffixes.contains { entry.key == $0 || entry.key.hasSuffix("." + $0) }
            }.values.max(by: { $0.expires < $1.expires })?.route
        }
        guard let route = Self.preferred(direct: direct, proxy: proxy, affinity: affinity) else {
            return report + L10n.tr("没有稳定优势，保持原线路。")
        }
        let previous = choices
        if choices.count >= 128, choices[host] == nil,
           let oldest = choices.min(by: { $0.value.expires < $1.value.expires }) {
            choices[oldest.key] = nil
        }
        choices[host] = Choice(route: route, expires: Date().addingTimeInterval(1800))
        do {
            try publish()
        } catch {
            choices = previous
            return report + L10n.tr("写入临时分流规则失败。")
        }
        let label = route == .direct ? L10n.tr("直连") : L10n.tr("代理")
        return report + L10n.tr(
            "新连接将走\(label)，有效期 30 分钟。请刷新网页重试。",
            "New connections will use \(label) for 30 minutes. Refresh the page to retry."
        )
    }
}

public struct ConnectivityTarget: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let url: String
    public let fallbackURLs: [String]
    public let expectsDirect: Bool

    public init(
        id: String,
        name: String,
        url: String,
        fallbackURLs: [String] = [],
        expectsDirect: Bool = false
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.fallbackURLs = fallbackURLs
        self.expectsDirect = expectsDirect
    }

    public static var defaults: [ConnectivityTarget] {
        [
            ConnectivityTarget(id: "google", name: "Google", url: "https://www.google.com/generate_204"),
            ConnectivityTarget(id: "github", name: "GitHub", url: "https://github.com/favicon.ico"),
            ConnectivityTarget(id: "openai", name: "ChatGPT", url: "https://chatgpt.com/favicon.ico"),
            ConnectivityTarget(
                id: "cn",
                name: L10n.tr("国内直连"),
                url: "https://www.baidu.com/favicon.ico",
                fallbackURLs: ["https://www.aliyun.com/favicon.ico"],
                expectsDirect: true
            )
        ]
    }
}

public struct ConnectivityResult: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let latencyMs: Int? // nil = unreachable/failed
    public let expectsDirect: Bool

    public init(
        id: String,
        name: String,
        latencyMs: Int?,
        expectsDirect: Bool
    ) {
        self.id = id
        self.name = name
        self.latencyMs = latencyMs
        self.expectsDirect = expectsDirect
    }

    public var isReachable: Bool {
        (latencyMs ?? -1) > 0
    }
}

public struct BandwidthMeasurement: Sendable {
    public fileprivate(set) var downloadMbps: Double?
    public fileprivate(set) var uploadMbps: Double?
    public fileprivate(set) var isUploading = false

    public init() {}
}

extension URLSessionConfiguration {
    static func tiziEphemeral(
        proxyPort: Int?,
        directWhenNil: Bool = false,
        requestTimeout: TimeInterval,
        resourceTimeout: TimeInterval
    ) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        if let port = proxyPort {
            config.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: true,
                kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPPort as String: port,
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: port
            ]
        } else if directWhenNil {
            config.connectionProxyDictionary = [:]
        }
        return config
    }
}

public enum ConnectivityChecker {
    private static func proxySession(mixedPort: Int, timeoutSeconds: Double) -> URLSession {
        let config = URLSessionConfiguration.tiziEphemeral(
            proxyPort: mixedPort,
            requestTimeout: timeoutSeconds,
            resourceTimeout: timeoutSeconds + 4
        )
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: config)
    }

    private static let downloadSizes = [100_000, 400_000, 2_000_000, 16_000_000]
    private static let uploadSizes = [100_000, 400_000, 1_000_000, 5_000_000]
    public static let bandwidthLimitMB = (downloadSizes + uploadSizes).reduce(0, +) / 1_000_000

    /// Estimate single-connection throughput with progressively larger transfers on a warm connection.
    public static func measureBandwidth(
        mixedPort: Int,
        progress: @MainActor @Sendable (BandwidthMeasurement) -> Void
    ) async throws {
        let session = proxySession(mixedPort: mixedPort, timeoutSeconds: 8)
        defer { session.invalidateAndCancel() }

        func transfer(bytes: Int, upload: Bool) async throws -> Double {
            try Task.checkCancellation()
            let path = upload ? "__up" : "__down?bytes=\(bytes)"
            var request = URLRequest(url: URL(string: "https://speed.cloudflare.com/\(path)")!)
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            let payload = upload ? Data(repeating: 0, count: bytes) : nil
            if upload {
                request.httpMethod = "POST"
                request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            }
            let start = DispatchTime.now().uptimeNanoseconds
            let (data, response) = if let payload {
                try await session.upload(for: request, from: payload)
            } else {
                try await session.data(for: request)
            }
            let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == request.url, upload || data.count == bytes else {
                throw URLError(.badServerResponse)
            }
            return seconds
        }

        // Exclude proxy negotiation and TLS from the timed samples.
        _ = try await transfer(bytes: 0, upload: false)
        var result = BandwidthMeasurement()
        for upload in [false, true] {
            result.isUploading = upload
            await progress(result)
            let sizes = upload ? uploadSizes : downloadSizes
            let maxSize = sizes.last ?? sizes[0]
            var nextSize = sizes[0]
            for limit in sizes {
                let bytes = min(nextSize, limit)
                let seconds = max(0.001, try await transfer(bytes: bytes, upload: upload))
                let bytesPerSecond = Double(bytes) / seconds
                let mbps = bytesPerSecond * 8 / 1_000_000
                if upload { result.uploadMbps = mbps }
                else { result.downloadMbps = mbps }
                await progress(result)
                if seconds >= 1 { break }
                // Aim for a two-second sample on slower links.
                nextSize = max(sizes[0], Int(min(bytesPerSecond * 2, Double(maxSize))))
            }
        }
    }

    /// Probes multiple real-world endpoints in parallel through Tizi's local HTTP/HTTPS mixed proxy.
    public static func checkAll(
        targets: [ConnectivityTarget] = ConnectivityTarget.defaults,
        mixedPort: Int,
        timeoutSeconds: Double = 6.0,
        onReachable: (@MainActor @Sendable (ConnectivityResult) -> Void)? = nil
    ) async -> [ConnectivityResult] {
        let session = proxySession(mixedPort: mixedPort, timeoutSeconds: timeoutSeconds)
        defer { session.invalidateAndCancel() }

        return await withTaskGroup(of: (Int, ConnectivityResult).self) { group in
            for (idx, target) in targets.enumerated() {
                group.addTask {
                    let ms = await probe(target: target, session: session)
                    return (
                        idx,
                        ConnectivityResult(
                            id: target.id,
                            name: target.name,
                            latencyMs: ms,
                            expectsDirect: target.expectsDirect
                        )
                    )
                }
            }

            var indexed: [(Int, ConnectivityResult)] = []
            for await pair in group {
                if pair.1.isReachable { await onReachable?(pair.1) }
                indexed.append(pair)
            }
            return indexed.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private static func probe(target: ConnectivityTarget, session: URLSession) async -> Int? {
        let candidateURLs = [target.url] + target.fallbackURLs
        for candidate in candidateURLs {
            if let ms = await probeSingleURL(candidate, session: session) {
                return ms
            }
        }
        return nil
    }

    private static func probeSingleURL(_ urlString: String, session: URLSession) async -> Int? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X) Tizi/1.0", forHTTPHeaderField: "User-Agent")

        let start = DispatchTime.now().uptimeNanoseconds
        guard let (_, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...499).contains(http.statusCode) else { return nil }
        return max(1, Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000))
    }
}
