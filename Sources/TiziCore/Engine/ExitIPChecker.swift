import Foundation

public enum ExitIPChecker {
    /// Queries exit IP & geo info explicitly through the local mixed proxy port.
    public static func fetchViaProxy(mixedPort: Int) async -> ExitIPInfo? {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 8
        config.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: mixedPort,
            kCFNetworkProxiesHTTPSEnable as String: true,
            kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPSPort as String: mixedPort
        ]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        if let info = await fetchFromIPSB(session: session) {
            return info
        }
        return await fetchFromIPAPI(session: session)
    }

    private static func fetchFromIPSB(session: URLSession) async -> ExitIPInfo? {
        guard let url = URL(string: "https://api.ip.sb/geoip") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Tizi/1.0", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ip = (json["ip"] as? String)?.nonEmpty
            else { return nil }

            return ExitIPInfo(
                ip: ip,
                countryCode: (json["country_code"] as? String) ?? "",
                country: (json["country"] as? String) ?? "",
                city: (json["city"] as? String) ?? "",
                isp: (json["isp"] as? String) ?? (json["organization"] as? String) ?? ""
            )
        } catch {
            return nil
        }
    }

    private static func fetchFromIPAPI(session: URLSession) async -> ExitIPInfo? {
        guard let url = URL(string: "http://ip-api.com/json/?fields=status,country,countryCode,city,isp,query") else {
            return nil
        }
        do {
            let (data, resp) = try await session.data(for: req(url))
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (json["status"] as? String) == "success",
                  let ip = (json["query"] as? String)?.nonEmpty
            else { return nil }

            return ExitIPInfo(
                ip: ip,
                countryCode: (json["countryCode"] as? String) ?? "",
                country: (json["country"] as? String) ?? "",
                city: (json["city"] as? String) ?? "",
                isp: (json["isp"] as? String) ?? ""
            )
        } catch {
            return nil
        }
    }

    private static func req(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue("Tizi/1.0", forHTTPHeaderField: "User-Agent")
        return r
    }
}
