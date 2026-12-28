import Foundation

public struct TiziBackupBundle: Codable, Sendable {
    public let version: Int
    public let exportedAt: Date
    public let nodes: [ProxyNode]
    public let subscriptions: [SubscriptionItem]
    public let settings: AppSettings

    public init(
        version: Int = 1,
        exportedAt: Date = Date(),
        nodes: [ProxyNode],
        subscriptions: [SubscriptionItem],
        settings: AppSettings
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.nodes = nodes
        self.subscriptions = subscriptions
        self.settings = settings
    }
}

public final class ConfigStore: Sendable {
    public let baseDirectory: URL

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.baseDirectory = appSupport.appendingPathComponent("Tizi", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.baseDirectory, withIntermediateDirectories: true)
    }

    public var nodesURL: URL { baseDirectory.appendingPathComponent("nodes.json") }
    public var subscriptionsURL: URL { baseDirectory.appendingPathComponent("subscriptions.json") }
    public var settingsURL: URL { baseDirectory.appendingPathComponent("settings.json") }
    public var trafficLedgerURL: URL { baseDirectory.appendingPathComponent("traffic-stats.json") }
    public var runtimeConfigURL: URL { baseDirectory.appendingPathComponent("sing-box-runtime.json") }
    public var cacheDBURL: URL { baseDirectory.appendingPathComponent("cache.db") }
    public var tunCacheDBURL: URL { baseDirectory.appendingPathComponent("cache-tun.db") }

    public func loadTrafficLedger() -> TrafficLedgerData {
        load(TrafficLedgerData.self, from: trafficLedgerURL) ?? TrafficLedgerData()
    }

    public func saveTrafficLedger(_ ledger: TrafficLedgerData) {
        save(ledger, to: trafficLedgerURL)
    }

    public func loadNodes() -> [ProxyNode] {
        load([ProxyNode].self, from: nodesURL) ?? []
    }

    public func saveNodes(_ nodes: [ProxyNode]) {
        save(nodes, to: nodesURL)
    }

    public func loadSubscriptions() -> [SubscriptionItem] {
        load([SubscriptionItem].self, from: subscriptionsURL) ?? []
    }

    public func saveSubscriptions(_ subs: [SubscriptionItem]) {
        save(subs, to: subscriptionsURL)
    }

    public func loadSettings() -> AppSettings {
        load(AppSettings.self, from: settingsURL) ?? AppSettings()
    }

    public func saveSettings(_ settings: AppSettings) {
        save(settings, to: settingsURL)
    }

    public func exportBackupData(nodes: [ProxyNode], subscriptions: [SubscriptionItem], settings: AppSettings) throws -> Data {
        let bundle = TiziBackupBundle(nodes: nodes, subscriptions: subscriptions, settings: settings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    public func decodeBackupData(_ data: Data) throws -> TiziBackupBundle {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(TiziBackupBundle.self, from: data)
    }

    public func writeRuntimeConfig(_ data: Data) throws -> URL {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try data.write(to: runtimeConfigURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: runtimeConfigURL.path)
        return runtimeConfigURL
    }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
