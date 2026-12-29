import Foundation

public final class ClashAPIClient: Sendable {
    public let baseURL: URL
    public let secret: String
    private let session: URLSession
    private let measurementSession: URLSession
    private let streamSession: URLSession

    private static let dateLock = NSLock()
    private nonisolated(unsafe) static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private nonisolated(unsafe) static let isoStandard = ISO8601DateFormatter()

    private static func parseISO8601(_ string: String) -> Date? {
        guard !string.isEmpty else { return nil }
        return dateLock.withLock {
            isoFractional.date(from: string) ?? isoStandard.date(from: string)
        }
    }

    public init(port: Int, secret: String) {
        self.baseURL = URL(string: "http://127.0.0.1:\(port)")!
        self.secret = secret

        // Always bypass system proxy for localhost Clash API calls
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 30
        // A full latency sweep must not queue health checks or selector updates.
        self.measurementSession = URLSession(configuration: config)
        config.httpMaximumConnectionsPerHost = 10
        self.session = URLSession(configuration: config)

        let streamConfig = URLSessionConfiguration.ephemeral
        streamConfig.connectionProxyDictionary = [:]
        streamConfig.timeoutIntervalForRequest = 60
        streamConfig.timeoutIntervalForResource = 0
        self.streamSession = URLSession(configuration: streamConfig)
    }

    deinit {
        session.invalidateAndCancel()
        measurementSession.invalidateAndCancel()
        streamSession.invalidateAndCancel()
    }

    private func makeRequest(pathComponents: [String], method: String = "GET", queryItems: [URLQueryItem]? = nil, body: Data? = nil) -> URLRequest {
        var url = baseURL
        for component in pathComponents {
            url.appendPathComponent(component)
        }
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        comps.queryItems = queryItems
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        if !secret.isEmpty {
            req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    public func healthCheck() async -> Bool {
        var req = makeRequest(pathComponents: ["version"])
        req.timeoutInterval = 0.8
        do {
            let (_, response) = try await session.data(for: req)
            if let http = response as? HTTPURLResponse {
                return (200...299).contains(http.statusCode)
            }
            return false
        } catch {
            return false
        }
    }

    public func selectNode(tag: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["name": tag])
        let req = makeRequest(pathComponents: ["proxies", "proxy"], method: "PUT", body: body)
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    public func fetchProxyGroupNow(tag: String) async -> String? {
        let req = makeRequest(pathComponents: ["proxies", tag])
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return nil }
            return (json["now"] as? String)?.nonEmpty
        } catch {
            return nil
        }
    }

    public func setMode(_ mode: RoutingMode) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["mode": mode.clashModeValue])
        let req = makeRequest(pathComponents: ["configs"], method: "PATCH", body: body)
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    public func testDelay(tag: String, url: String, timeoutMs: Int = 5000) async -> Int? {
        await delay(tag: tag, url: url, timeoutMs: timeoutMs, client: measurementSession,
                    requestTimeout: max(10, Double(timeoutMs) / 1000 + 3))
    }

    public func quickDelay(tag: String, url: String) async -> Int? {
        await delay(tag: tag, url: url, timeoutMs: 1500, client: session, requestTimeout: 1.85)
    }

    private func delay(tag: String, url: String, timeoutMs: Int, client: URLSession,
                       requestTimeout: TimeInterval) async -> Int? {
        var req = makeRequest(
            pathComponents: ["proxies", tag, "delay"],
            queryItems: [
                URLQueryItem(name: "timeout", value: String(timeoutMs)),
                URLQueryItem(name: "url", value: url)
            ]
        )
        req.timeoutInterval = requestTimeout
        do {
            let (data, response) = try await client.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let delay = json["delay"] as? Int, delay > 0 {
                return delay
            }
            return nil
        } catch {
            return nil
        }
    }

    /// Try the three preferred standbys first. Fill a freed slot only after a failure.
    public func firstReachable(_ candidates: [ProxyNode], url: String) async -> (node: ProxyNode, ms: Int)? {
        await withTaskGroup(of: (ProxyNode, Int?).self) { group in
            var remaining = candidates.makeIterator()
            func enqueue() {
                guard !Task.isCancelled, let node = remaining.next() else { return }
                group.addTask {
                    let ms = await self.quickDelay(tag: node.singBoxTag, url: url)
                    return (node, ms)
                }
            }
            for _ in 0..<3 { enqueue() }
            for await (node, ms) in group {
                if let ms {
                    group.cancelAll()
                    return (node, ms)
                }
                enqueue()
            }
            return nil
        }
    }

    public func fetchConnectionsSummary() async -> ConnectionSummary? {
        await fetchConnectionsSnapshot(includeDetails: false)?.summary
    }

    public func fetchConnectionsSnapshot(includeDetails: Bool = true) async -> ConnectionSnapshot? {
        let req = makeRequest(pathComponents: ["connections"])
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return nil }

            let totalUp = (json["uploadTotal"] as? NSNumber)?.int64Value ?? 0
            let totalDown = (json["downloadTotal"] as? NSNumber)?.int64Value ?? 0
            let rawConns = json["connections"] as? [[String: Any]] ?? []

            let summary = ConnectionSummary(activeCount: rawConns.count, totalUp: totalUp, totalDown: totalDown)
            guard includeDetails else { return ConnectionSnapshot(summary: summary, connections: []) }

            let items: [ActiveConnectionItem] = rawConns.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                let meta = item["metadata"] as? [String: Any] ?? [:]
                let host = (meta["host"] as? String)?.nonEmpty
                    ?? (meta["destinationIP"] as? String)?.nonEmpty
                    ?? "unknown"
                let destPort: String = {
                    if let p = meta["destinationPort"] as? String { return p }
                    if let p = meta["destinationPort"] as? NSNumber { return p.stringValue }
                    return ""
                }()
                let network = (meta["network"] as? String)?.uppercased() ?? "TCP"
                let upload = (item["upload"] as? NSNumber)?.int64Value ?? 0
                let download = (item["download"] as? NSNumber)?.int64Value ?? 0
                let startStr = item["start"] as? String ?? ""
                let startDate = Self.parseISO8601(startStr)
                let chains = item["chains"] as? [String] ?? []
                let rule = (item["rule"] as? String)?.nonEmpty ?? ""

                return ActiveConnectionItem(
                    id: id,
                    host: host,
                    destinationIP: (meta["destinationIP"] as? String)?.nonEmpty,
                    destinationPort: destPort,
                    network: network,
                    upload: upload,
                    download: download,
                    start: startDate,
                    chains: chains,
                    rule: rule,
                    sourcePort: meta["sourceIP"] as? String == "127.0.0.1"
                        ? Int(meta["sourcePort"] as? String ?? "") : nil,
                    processPath: meta["processPath"] as? String ?? ""
                )
            }
            .sorted { ($0.download + $0.upload) > ($1.download + $1.upload) }

            return ConnectionSnapshot(summary: summary, connections: items)
        } catch {
            return nil
        }
    }

    public func closeConnection(id: String) async {
        let req = makeRequest(pathComponents: ["connections", id], method: "DELETE")
        _ = try? await session.data(for: req)
    }

    public func closeAllConnections() async {
        let req = makeRequest(pathComponents: ["connections"], method: "DELETE")
        _ = try? await session.data(for: req)
    }

    public func streamTraffic() -> AsyncStream<TrafficSample> {
        let req = makeRequest(pathComponents: ["traffic"])
        let session = self.streamSession
        return AsyncStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: req)
                    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                        continuation.finish()
                        return
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard let data = line.data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                        else { continue }
                        let up = (json["up"] as? NSNumber)?.int64Value ?? 0
                        let down = (json["down"] as? NSNumber)?.int64Value ?? 0
                        continuation.yield(TrafficSample(upBytesPerSec: up, downBytesPerSec: down))
                    }
                } catch {
                    // Stream closed on disconnect
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
