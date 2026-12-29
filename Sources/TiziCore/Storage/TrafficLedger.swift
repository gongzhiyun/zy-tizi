import Foundation

public struct DailyTrafficRecord: Codable, Equatable, Sendable {
    public var upBytes: Int64
    public var downBytes: Int64
    // Older ledgers contain only totals. Never infer a route for those bytes.
    public var observedProxy: Int64?
    public var observedDirect: Int64?

    public init(upBytes: Int64 = 0, downBytes: Int64 = 0) {
        self.upBytes = upBytes
        self.downBytes = downBytes
    }

    public var totalBytes: Int64 { upBytes + downBytes }
}

public struct TrafficLedgerData: Codable, Equatable, Sendable {
    /// Keyed by "yyyy-MM-dd" in local timezone
    public var daily: [String: DailyTrafficRecord]

    public init(daily: [String: DailyTrafficRecord] = [:]) {
        self.daily = daily
    }

    public func todayRecord(referenceDate: Date = Date()) -> DailyTrafficRecord {
        daily[Self.dayKey(for: referenceDate)] ?? DailyTrafficRecord()
    }

    public func monthRecord(referenceDate: Date = Date()) -> DailyTrafficRecord {
        let prefix = Self.monthPrefix(for: referenceDate)
        var result = DailyTrafficRecord()
        for (key, rec) in daily where key.hasPrefix(prefix) {
            result.upBytes += rec.upBytes
            result.downBytes += rec.downBytes
            if let proxy = rec.observedProxy { result.observedProxy = (result.observedProxy ?? 0) + proxy }
            if let direct = rec.observedDirect { result.observedDirect = (result.observedDirect ?? 0) + direct }
        }
        return result
    }

    public mutating func add(upBytes: Int64, downBytes: Int64, on date: Date = Date()) {
        guard upBytes > 0 || downBytes > 0 else { return }
        let key = Self.dayKey(for: date)
        var rec = daily[key] ?? DailyTrafficRecord()
        rec.upBytes += max(0, upBytes)
        rec.downBytes += max(0, downBytes)
        daily[key] = rec
        pruneOldEntries(referenceDate: date)
    }

    public mutating func recordRoutes(proxy: Int64, direct: Int64, on date: Date) {
        let safeProxy = max(0, proxy)
        let safeDirect = max(0, direct)
        guard safeProxy + safeDirect > 0 else { return }
        let key = Self.dayKey(for: date)
        var rec = daily[key] ?? DailyTrafficRecord()
        rec.observedProxy = (rec.observedProxy ?? 0) + safeProxy
        rec.observedDirect = (rec.observedDirect ?? 0) + safeDirect
        daily[key] = rec
        pruneOldEntries(referenceDate: date)
    }

    private mutating func pruneOldEntries(referenceDate: Date) {
        guard daily.count > 45 else { return }
        let cutoff = Calendar.current.date(byAdding: .day, value: -45, to: referenceDate) ?? referenceDate
        let cutoffKey = Self.dayKey(for: cutoff)
        daily = daily.filter { $0.key >= cutoffKey }
    }

    public static func dayKey(for date: Date) -> String {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    public static func monthPrefix(for date: Date) -> String {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d-", c.year ?? 2026, c.month ?? 1)
    }
}

public struct ApplicationTraffic: Identifiable, Sendable {
    public let id: String
    public let bundlePath: String?
    public var count = 0
    public var proxyCount = 0
    public var rate: Int64 = 0
    public var proxyRate: Int64 = 0
}

public struct ActivitySnapshot: Sendable {
    public let timestamp: Date
    public var apps: [String: ApplicationTraffic] = [:]
    public var directBytes: Int64 = 0
    public var proxyBytes: Int64 = 0

    public init(items: [ActiveConnectionItem], previous: [String: Int64], since: Date?, now: Date) {
        timestamp = now
        let elapsed = since.map { now.timeIntervalSince($0) } ?? 0
        for item in items {
            let name = item.application
            let total = item.upload + item.download
            let delta: Int64
            if let last = previous[item.id] {
                delta = max(0, total - last)
            } else if let since, let start = item.start, start >= since {
                delta = total
            } else {
                delta = 0
            }
            let rate: Int64
            if elapsed >= 0.25 && delta > 0 {
                let rawRate = Double(delta) / elapsed
                rate = rawRate.isFinite ? Int64(min(rawRate, Double(Int64.max / 2))) : 0
            } else {
                rate = 0
            }
            var app = apps[name] ?? ApplicationTraffic(id: name, bundlePath: item.appBundlePath)
            app.count += 1
            app.rate += rate
            if item.isDirect {
                directBytes += delta
            } else if item.isProxy {
                proxyBytes += delta
                app.proxyCount += 1
                app.proxyRate += rate
            }
            apps[name] = app
        }
    }
}
