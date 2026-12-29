import Foundation

public enum SubscriptionFetchError: LocalizedError, Sendable {
    case invalidURL
    case httpError(Int)
    case emptyNodes

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L10n.tr("订阅链接格式无效")
        case .httpError(let code):
            return L10n.tr("订阅请求失败（HTTP \(code)）", "Subscription request failed (HTTP \(code))")
        case .emptyNodes:
            return L10n.tr("订阅内容中未解析到有效节点")
        }
    }
}

public struct SubscriptionFetchResult: Sendable {
    public let nodes: [ProxyNode]
    public let usageInfo: SubscriptionUsageInfo?
    public let suggestedName: String?

    public init(nodes: [ProxyNode], usageInfo: SubscriptionUsageInfo?, suggestedName: String? = nil) {
        self.nodes = nodes
        self.usageInfo = usageInfo
        self.suggestedName = suggestedName
    }
}

public enum SubscriptionFetcher {
    public static func defaultName(forURL rawURL: String) -> String {
        if let url = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
           let host = url.host?.nonEmpty {
            return host
        }
        return L10n.tr("新订阅")
    }

    public static func fetch(subscription: SubscriptionItem, useLocalProxyPort: Int? = nil) async throws -> SubscriptionFetchResult {
        guard let url = URL(string: subscription.url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw SubscriptionFetchError.invalidURL
        }

        let userAgents: [String]
        if let customUA = subscription.userAgent?.nonEmpty {
            userAgents = [customUA]
        } else {
            userAgents = ["Tizi/1.0 clash-verge/v2.0", "clash-verge/v2.0", "v2rayN/7.13.8"]
        }

        // Try via active local proxy first when connected; fall back to direct connection if proxy fetch fails.
        let proxyCandidates: [Int?] = useLocalProxyPort != nil ? [useLocalProxyPort, nil] : [nil]
        var lastError: Error = SubscriptionFetchError.emptyNodes

        for proxyPort in proxyCandidates {
            let config = URLSessionConfiguration.tiziEphemeral(
                proxyPort: proxyPort,
                directWhenNil: true,
                requestTimeout: 15,
                resourceTimeout: 30
            )
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }

            var transportFailed = false
            for ua in userAgents {
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                request.setValue(ua, forHTTPHeaderField: "User-Agent")
                request.setValue("*/*", forHTTPHeaderField: "Accept")

                do {
                    let (data, response) = try await session.data(for: request)
                    var usageInfo: SubscriptionUsageInfo?
                    var suggestedName: String?
                    if let http = response as? HTTPURLResponse {
                        if !(200...299).contains(http.statusCode) {
                            lastError = SubscriptionFetchError.httpError(http.statusCode)
                            continue
                        }
                        if let header = http.value(forHTTPHeaderField: "subscription-userinfo") {
                            usageInfo = parseUserInfoHeader(header)
                        }
                        suggestedName = parseSuggestedName(from: http)
                    }

                    guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
                        lastError = SubscriptionFetchError.emptyNodes
                        continue
                    }

                    let nodes = ShareLinkParser.parse(text: text, subscriptionId: subscription.id)
                    if !nodes.isEmpty {
                        return SubscriptionFetchResult(nodes: nodes, usageInfo: usageInfo, suggestedName: suggestedName)
                    }
                    lastError = SubscriptionFetchError.emptyNodes
                } catch {
                    if Task.isCancelled || error is CancellationError {
                        throw error
                    }
                    lastError = error
                    transportFailed = true
                    break
                }
            }
            if !transportFailed {
                // Reached the server over this path, no need to retry transport on another path if HTTP 200 gave empty nodes
                if case SubscriptionFetchError.emptyNodes = lastError {
                    break
                }
            }
        }

        throw lastError
    }

    public static func parseSuggestedName(from response: HTTPURLResponse) -> String? {
        if let rawTitle = response.value(forHTTPHeaderField: "profile-title")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTitle.isEmpty {
            if rawTitle.lowercased().hasPrefix("base64:") {
                let encoded = String(rawTitle.dropFirst("base64:".count))
                if let decoded = ShareLinkParser.decodeBase64Flexible(encoded)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !decoded.isEmpty {
                    return decoded
                }
            }
            return rawTitle
        }

        if let disposition = response.value(forHTTPHeaderField: "content-disposition") {
            var starName: String?
            var plainName: String?
            for part in disposition.split(separator: ";") {
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = trimmed.lowercased()
                if lower.hasPrefix("filename*=") {
                    var value = String(trimmed.dropFirst("filename*=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    if let range = value.range(of: "''") {
                        value = String(value[range.upperBound...])
                    }
                    let decoded = value.removingPercentEncoding ?? value
                    if let cleaned = cleanFilenameTitle(decoded) { starName = cleaned }
                } else if lower.hasPrefix("filename="), plainName == nil {
                    let value = String(trimmed.dropFirst("filename=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    let decoded = value.removingPercentEncoding ?? value
                    if let cleaned = cleanFilenameTitle(decoded) { plainName = cleaned }
                }
            }
            if let resolved = starName ?? plainName {
                return resolved
            }
        }
        return nil
    }

    private static func cleanFilenameTitle(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for ext in [".yaml", ".yml", ".txt", ".conf", ".json"] {
            if name.lowercased().hasSuffix(ext) {
                name = String(name.dropLast(ext.count))
                break
            }
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
    }

    public static func parseUserInfoHeader(_ header: String) -> SubscriptionUsageInfo? {
        var upload: Int64 = 0
        var download: Int64 = 0
        var total: Int64 = 0
        var expireAt: Date?
        var matchedAny = false

        for part in header.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard kv.count == 2 else { continue }
            let key = kv[0].lowercased()
            let val: Int64
            if let exact = Int64(kv[1]) {
                val = exact
            } else if let dbl = Double(kv[1]), dbl.isFinite, dbl >= 0, dbl < Double(Int64.max) {
                val = Int64(dbl)
            } else {
                continue
            }
            guard val >= 0 else { continue }
            matchedAny = true
            switch key {
            case "upload": upload = val
            case "download": download = val
            case "total": total = val
            case "expire":
                if val > 0 { expireAt = Date(timeIntervalSince1970: TimeInterval(val)) }
            default: break
            }
        }
        guard matchedAny else { return nil }
        return SubscriptionUsageInfo(uploadBytes: upload, downloadBytes: download, totalBytes: total, expireAt: expireAt)
    }
}
