import Foundation

public struct RuleUpdateResult: Sendable {
    public let updatedFiles: [String]
    public let updatedAt: Date
}

public enum RuleSetUpdateError: LocalizedError, Sendable {
    case downloadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .downloadFailed(let detail):
            return L10n.tr("规则更新失败：\(detail)", "Rule update failed: \(detail)")
        }
    }
}

public enum RuleSetUpdater {
    // Private IPs use sing-box's ip_is_private matcher. Only private domains need a rule set.
    private static let sources: [(filename: String, url: String)] = [
        ("geosite-cn.srs", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs"),
        ("geosite-private.srs", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-private.srs"),
        ("geosite-category-ads-all.srs", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs"),
        ("geoip-cn.srs", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs")
    ]

    public static func updateAll(useLocalProxyPort: Int? = nil) async throws -> RuleUpdateResult {
        let destDir = AppResources.userRulesDirectory
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.tiziEphemeral(
            proxyPort: useLocalProxyPort,
            requestTimeout: 20,
            resourceTimeout: 45
        )
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let downloaded: [(filename: String, data: Data)] = try await withThrowingTaskGroup(
            of: (Int, String, Data).self
        ) { group in
            for (index, item) in sources.enumerated() {
                group.addTask {
                    guard let url = URL(string: item.url) else {
                        throw RuleSetUpdateError.downloadFailed(L10n.tr("\(item.filename) 下载地址无效", "\(item.filename) invalid download URL"))
                    }
                    var req = URLRequest(url: url)
                    req.setValue("Tizi/1.0", forHTTPHeaderField: "User-Agent")

                    let (data, response) = try await session.data(for: req)
                    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                        let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                        throw RuleSetUpdateError.downloadFailed("\(item.filename) (HTTP \(code))")
                    }
                    guard data.count > 64, data.starts(with: "SRS".utf8) else {
                        throw RuleSetUpdateError.downloadFailed(L10n.tr("\(item.filename) 文件异常", "\(item.filename) is invalid or corrupted"))
                    }
                    return (index, item.filename, data)
                }
            }

            var results: [(Int, String, Data)] = []
            for try await entry in group {
                results.append(entry)
            }
            return results.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
        }

        // A failed download must leave the entire previous set in place.
        for item in downloaded {
            try item.data.write(to: destDir.appendingPathComponent(item.filename), options: .atomic)
        }
        return RuleUpdateResult(updatedFiles: downloaded.map(\.filename), updatedAt: Date())
    }
}
