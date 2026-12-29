import CryptoKit
import Foundation
import Security
import SystemConfiguration
import os

@objc(TiziProxyHelperProtocol)
package protocol ProxyHelperProtocol {
    func enable(port: Int, services: [String], bypassDomains: [String], reply: @escaping ([String]) -> Void)
    func disable(reply: @escaping (Bool) -> Void)
}

package enum ProxyHelper {
    package static let appID = "com.tizi.client"
    package static let serviceID = appID + ".proxy"
    package static let plistRelativePath = "Contents/Library/LaunchDaemons/\(serviceID).plist"
    package static let executableRelativePath = "Contents/MacOS/TiziProxyHelper"

    package static func bundleFingerprint(appBundleURL: URL = Bundle.main.bundleURL) -> String? {
        let executableURL = appBundleURL.appendingPathComponent(executableRelativePath)
        let plistURL = appBundleURL.appendingPathComponent(plistRelativePath)
        guard let executableData = try? Data(contentsOf: executableURL),
              let plistData = try? Data(contentsOf: plistURL),
              !executableData.isEmpty, !plistData.isEmpty else {
            return nil
        }
        var hasher = SHA256()
        hasher.update(data: executableData)
        hasher.update(data: Data([0]))
        hasher.update(data: plistData)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // Only trust the matching executable signed by our own Apple developer team.
    package static func requirement(for identifier: String) -> String? {
        var code: SecCode?
        var executable: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &executable) == errSecSuccess, let executable,
              SecCodeCopySigningInformation(executable, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String else { return nil }
        return "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
}

/// Keep the connection open while the system proxy is active. The daemon restores
/// its own snapshot if the app disappears without a chance to call disable().
package final class ProxyHelperClient {
    private let connection: NSXPCConnection

    package init?() {
        guard let requirement = ProxyHelper.requirement(for: ProxyHelper.serviceID) else { return nil }
        connection = NSXPCConnection(machServiceName: ProxyHelper.serviceID, options: .privileged)
        connection.setCodeSigningRequirement(requirement)
        connection.remoteObjectInterface = NSXPCInterface(with: ProxyHelperProtocol.self)
        connection.resume()
    }

    deinit { connection.invalidate() }

    package func enable(port: Int, services: [String], bypassDomains: [String]) -> [String]? {
        request { $0.enable(port: port, services: services, bypassDomains: bypassDomains, reply: $1) }
    }

    package func disable() -> Bool {
        request { $0.disable(reply: $1) } ?? false
    }

    // Quit must wait for the reply, but a broken service must not hang the app.
    private func request<Value: Sendable>(
        _ send: (ProxyHelperProtocol, @escaping @Sendable (Value) -> Void) -> Void
    ) -> Value? {
        let result = OSAllocatedUnfairLock<Value?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in done.signal() }) as? ProxyHelperProtocol else {
            return nil
        }
        send(proxy) { value in
            result.withLock { $0 = value }
            done.signal()
        }
        guard done.wait(timeout: .now() + 3) == .success else { return nil }
        return result.withLock { $0 }
    }
}

public struct NetworkServiceProxyStatus: Sendable, Equatable {
    public let serviceName: String
    public let enabled: Bool
    public let host: String?
    public let port: Int?
}

public final class SystemProxyManager: @unchecked Sendable {
    private let lock = NSLock()
    private struct Snapshot {
        let original: [String: Any]
        var applied: [String: Any]
    }
    private var snapshots: [String: Snapshot] = [:]

    private let recoveryURL: URL

    public init(directory: URL = AppResources.userDataDirectory) {
        recoveryURL = directory.appendingPathComponent("system-proxy-recovery.plist")
    }

    package init(recoveryURL: URL) {
        self.recoveryURL = recoveryURL
    }

    /// Called after the single-instance check, before any new connection is started.
    public func recoverIfNeeded() -> Bool {
        guard FileManager.default.fileExists(atPath: recoveryURL.path) else { return true }
        do {
            let data = try Data(contentsOf: recoveryURL)
            guard let records = try PropertyListSerialization.propertyList(from: data, format: nil)
                    as? [String: [String: [String: Any]]] else { return false }
            var restored: [String: Snapshot] = [:]
            for (service, value) in records {
                guard let original = value["original"], let applied = value["applied"] else { return false }
                restored[service] = Snapshot(original: original, applied: applied)
            }
            lock.withLock { snapshots = restored }
            return disable()
        } catch {
            return false
        }
    }

    private func saveRecovery(_ records: [String: Snapshot]) throws {
        if records.isEmpty {
            if FileManager.default.fileExists(atPath: recoveryURL.path) {
                try FileManager.default.removeItem(at: recoveryURL)
            }
            return
        }
        let value = records.mapValues { ["original": $0.original, "applied": $0.applied] }
        let data = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        try data.write(to: recoveryURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recoveryURL.path)
    }

    public func discoverTargetServices() -> [String] {
        targetServices().map(\.serviceName)
    }

    private func targetServices() -> [NetworkServiceProxyStatus] {
        // Read names and live addresses in the same snapshot, including during a handoff.
        let global = "Setup:/Network/Global/IPv4"
        let patterns = ["Setup:/Network/Service/[^/]+(/Proxies|/Interface)?$", "State:/Network/Service/[^/]+/IPv4$"]
        guard let store = SCDynamicStoreCreate(nil, "Tizi" as CFString, nil, nil),
              let values = SCDynamicStoreCopyMultiple(store, [global] as CFArray, patterns as CFArray) as? [String: [String: Any]],
              let order = values[global]?["ServiceOrder"] as? [String] else { return [] }

        let ignored = ["wg-", "utun", "tailscale", "clash", "vpn", "sing-box", "v2ray"]
        let ignoredTypes: Set<String> = ["vpn", "ppp", "ipsec"]
        let ignoredDevices = ["utun", "ppp", "ipsec", "wg"]
        var candidates: [NetworkServiceProxyStatus] = []
        var active: [NetworkServiceProxyStatus] = []
        for id in order {
            guard let service = values["Setup:/Network/Service/\(id)"], service["__INACTIVE__"] == nil,
                  let name = service["UserDefinedName"] as? String,
                  !ignored.contains(where: name.lowercased().hasPrefix) else { continue }
            if let iface = values["Setup:/Network/Service/\(id)/Interface"] {
                if let type = (iface["Type"] as? String)?.lowercased(), ignoredTypes.contains(type) { continue }
                if let device = (iface["DeviceName"] as? String)?.lowercased(),
                   ignoredDevices.contains(where: device.hasPrefix) { continue }
            }
            let proxies = values["Setup:/Network/Service/\(id)/Proxies"]
            let status = NetworkServiceProxyStatus(serviceName: name, enabled: proxies?["HTTPEnable"] as? Int == 1,
                                                   host: proxies?["HTTPProxy"] as? String, port: proxies?["HTTPPort"] as? Int)
            candidates.append(status)
            if let addresses = values["State:/Network/Service/\(id)/IPv4"]?["Addresses"] as? [String],
               !addresses.isEmpty {
                active.append(status)
            }
        }
        if !active.isEmpty { return active }

        // Fallback to standard Wi-Fi / Ethernet services
        let physical = candidates.filter { service in
            let lower = service.serviceName.lowercased()
            return lower.contains("wi-fi") || lower.contains("ethernet") || lower.contains("lan")
        }
        return physical.isEmpty ? Array(candidates.prefix(1)) : physical
    }

    public func enable(port: Int, services: [String], bypassDomains: [String]) -> [String] {
        var applied: [String] = []
        let success = updatePreferences { name, config, saved in
            guard services.contains(name) else { return }
            var original = saved?.original ?? config
            for prefix in ["HTTP", "HTTPS", "SOCKS"] {
                // Tizi exclusively bound this port. Restoring an already-enabled
                // proxy to the same endpoint would route traffic to a dead listener.
                if original[prefix + "Enable"] as? Int == 1,
                   original[prefix + "Proxy"] as? String == "127.0.0.1",
                   original[prefix + "Port"] as? Int == port {
                    original[prefix + "Enable"] = 0
                }
                config[prefix + "Enable"] = 1
                config[prefix + "Proxy"] = "127.0.0.1"
                config[prefix + "Port"] = port
                config[prefix + "User"] = nil
            }
            config["ExceptionsList"] = bypassDomains
            saved = Snapshot(original: original, applied: config)
            applied.append(name)
        }
        return success ? applied : []
    }

    @discardableResult
    public func disable() -> Bool {
        guard lock.withLock({ !snapshots.isEmpty }) else { return true }
        return updatePreferences(restoring: true) { _, config, saved in
            guard let snapshot = saved else { return }
            // Respect changes another app or the user made after Tizi took over.
            for prefix in ["HTTP", "HTTPS", "SOCKS"] {
                let keys = ["Enable", "Proxy", "Port", "User"].map { prefix + $0 }
                let current = config.filter { keys.contains($0.key) }
                let applied = snapshot.applied.filter { keys.contains($0.key) }
                if (current as NSDictionary).isEqual(to: applied) {
                    for key in keys { config[key] = snapshot.original[key] }
                }
            }
            if config["ExceptionsList"] as? [String] == snapshot.applied["ExceptionsList"] as? [String] {
                config["ExceptionsList"] = snapshot.original["ExceptionsList"]
            }
            saved = nil
        }
    }

    // Commit the three protocols and bypass list together, once per set of services.
    private func updatePreferences(
        restoring: Bool = false,
        _ change: (String, inout [String: Any], inout Snapshot?) -> Void
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var authorization: AuthorizationRef?
        defer { if let authorization { AuthorizationFree(authorization, []) } }
        let preferences: SCPreferences?
        if geteuid() == 0 {
            preferences = SCPreferencesCreate(nil, "Tizi" as CFString, nil)
        } else {
            guard AuthorizationCreate(nil, nil, [], &authorization) == errAuthorizationSuccess,
                  let authorization else { return false }
            preferences = SCPreferencesCreateWithAuthorization(nil, "Tizi" as CFString, nil, authorization)
        }
        guard let prefs = preferences, let location = SCNetworkSetCopyCurrent(prefs) else { return false }
        let available = restoring ? SCNetworkServiceCopyAll(prefs) : SCNetworkSetCopyServices(location)
        guard let services = available as? [SCNetworkService] else { return false }

        var updated = snapshots
        var modified = false
        for service in services {
            guard let serviceID = SCNetworkServiceGetServiceID(service) as String?,
                  let name = SCNetworkServiceGetName(service) as String?,
                  let proxy = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else { continue }
            let current = SCNetworkProtocolGetConfiguration(proxy) as? [String: Any] ?? [:]
            var config = current
            change(name, &config, &updated[serviceID])
            if !(config as NSDictionary).isEqual(to: current) {
                guard SCNetworkProtocolSetConfiguration(proxy, config as CFDictionary) else { return false }
                modified = true
            }
        }
        // Journal before committing. Only discard it after macOS has applied the restoration.
        do {
            if !restoring { try saveRecovery(updated) }
            if modified && !SCPreferencesCommitChanges(prefs) { return false }
            if !restoring { snapshots = updated }
            if (modified || restoring) && !SCPreferencesApplyChanges(prefs) { return false }
            if restoring {
                try saveRecovery(updated)
                snapshots = updated
            }
            return true
        } catch {
            return false
        }
    }
}
