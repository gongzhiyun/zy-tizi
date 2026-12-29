import Foundation
import OSLog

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
    private let ioQueue = DispatchQueue(label: "com.tizi.configstore", qos: .utility)
    private static let logger = Logger(subsystem: "com.tizi.client", category: "ConfigStore")

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.baseDirectory = appSupport.appendingPathComponent("Tizi", isDirectory: true)
        }
        Self.ensureBaseDirectory(self.baseDirectory)
    }

    private static func ensureBaseDirectory(_ url: URL) {
        do {
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch {
            logger.error("Failed to create config directory \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func makeEncoder(pretty: Bool) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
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
        saveSync(ledger, to: trafficLedgerURL, pretty: false)
    }

    public func saveTrafficLedgerAsync(_ ledger: TrafficLedgerData) {
        saveAsync(ledger, to: trafficLedgerURL, pretty: false)
    }

    public func loadNodes() -> [ProxyNode] {
        load([ProxyNode].self, from: nodesURL) ?? []
    }

    public func saveNodes(_ nodes: [ProxyNode]) {
        saveSync(nodes, to: nodesURL, pretty: true)
    }

    public func saveNodesAsync(_ nodes: [ProxyNode]) {
        saveAsync(nodes, to: nodesURL, pretty: true)
    }

    public func loadSubscriptions() -> [SubscriptionItem] {
        load([SubscriptionItem].self, from: subscriptionsURL) ?? []
    }

    public func saveSubscriptions(_ subs: [SubscriptionItem]) {
        saveSync(subs, to: subscriptionsURL, pretty: true)
    }

    public func saveSubscriptionsAsync(_ subs: [SubscriptionItem]) {
        saveAsync(subs, to: subscriptionsURL, pretty: true)
    }

    public func loadSettings() -> AppSettings {
        load(AppSettings.self, from: settingsURL) ?? AppSettings()
    }

    public func saveSettings(_ settings: AppSettings) {
        saveSync(settings, to: settingsURL, pretty: true)
    }

    public func saveSettingsAsync(_ settings: AppSettings) {
        saveAsync(settings, to: settingsURL, pretty: true)
    }

    public func flush() {
        ioQueue.sync {}
    }

    public func exportBackupData(nodes: [ProxyNode], subscriptions: [SubscriptionItem], settings: AppSettings) throws -> Data {
        let bundle = TiziBackupBundle(nodes: nodes, subscriptions: subscriptions, settings: settings)
        return try Self.makeEncoder(pretty: true).encode(bundle)
    }

    public func decodeBackupData(_ data: Data) throws -> TiziBackupBundle {
        try Self.makeDecoder().decode(TiziBackupBundle.self, from: data)
    }

    public func writeRuntimeConfig(_ data: Data) throws -> URL {
        try ioQueue.sync {
            Self.ensureBaseDirectory(baseDirectory)
            try data.write(to: runtimeConfigURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: runtimeConfigURL.path)
            return runtimeConfigURL
        }
    }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        ioQueue.sync {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? Self.makeDecoder().decode(type, from: data)
        }
    }

    private func saveSync<T: Encodable>(_ value: T, to url: URL, pretty: Bool) {
        ioQueue.sync {
            Self.writeEncoded(value, to: url, baseDirectory: baseDirectory, pretty: pretty)
        }
    }

    private func saveAsync<T: Encodable & Sendable>(_ value: T, to url: URL, pretty: Bool) {
        let baseDir = baseDirectory
        ioQueue.async {
            Self.writeEncoded(value, to: url, baseDirectory: baseDir, pretty: pretty)
        }
    }

    private static func writeEncoded<T: Encodable>(_ value: T, to url: URL, baseDirectory: URL, pretty: Bool) {
        ensureBaseDirectory(baseDirectory)
        do {
            let data = try makeEncoder(pretty: pretty).encode(value)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            logger.error("Failed to save \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
