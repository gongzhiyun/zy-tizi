import CryptoKit
import Foundation
import Security
import ServiceManagement
import SystemConfiguration
import os

@objc(TiziProxyHelperProtocol)
package protocol ProxyHelperProtocol {
    func enable(port: Int, services: [String], bypassDomains: [String], reply: @escaping ([String]) -> Void)
    func disable(reply: @escaping (Bool) -> Void)
    func startTun(config: Data, output: FileHandle, reply: @escaping (Bool) -> Void)
    func stopTun(reply: @escaping (Bool) -> Void)
}

package enum ProxyHelper {
    package static let appID = "com.tizi.client"
    package static let serviceID = appID + ".proxy"
    package static let plistRelativePath = "Contents/Library/LaunchDaemons/\(serviceID).plist"
    package static let executableRelativePath = "Contents/MacOS/TiziProxyHelper"
    package static let coreRelativePath = "Contents/Resources/bin/sing-box"
    package static let usesAdHocInstallation = Bundle.main.bundleIdentifier == appID
        && FileManager.default.isExecutableFile(atPath: Bundle.main.bundleURL.appendingPathComponent(executableRelativePath).path)
        && !FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent(plistRelativePath).path)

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

// Ad-hoc signatures have no team identity. Pin both ends of XPC to the designated
// requirements of the actual build approved by the administrator.
package enum AdHocProxyHelper {
    package static let serviceID = ProxyHelper.serviceID + ".adhoc"
    package static let executable = "/Library/PrivilegedHelperTools/" + serviceID
    package static let core = executable + ".sing-box"
    private static let plist = URL(fileURLWithPath: "/Library/LaunchDaemons/\(serviceID).plist")
    private static let bundle = Bundle.main.bundleURL
    private static let helperURL = bundle.appendingPathComponent(ProxyHelper.executableRelativePath)
    private static let coreURL = bundle.appendingPathComponent(ProxyHelper.coreRelativePath)
    private static let appRequirement = designatedRequirement(at: bundle)
    static let helperRequirement = designatedRequirement(at: helperURL)

    static func designatedRequirement(at url: URL) -> String? {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        var text: CFString?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text,
              (text as String).wholeMatch(of: /cdhash H"[0-9a-fA-F]{40}"/) != nil else { return nil }
        return text as String
    }

    package static var status: SMAppService.Status {
        guard let appRequirement,
              let data = try? Data(contentsOf: plist),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              dict["ProgramArguments"] as? [String] == [executable, appRequirement],
              FileManager.default.isExecutableFile(atPath: executable),
              FileManager.default.isExecutableFile(atPath: core) else { return .notRegistered }
        return SMAppService.statusForLegacyPlist(at: plist) == .requiresApproval ? .requiresApproval : .enabled
    }

    package static func install() async throws {
        var app: SecCode?
        var signedBundle: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard let appRequirement, let helperRequirement, let coreRequirement = designatedRequirement(at: coreURL),
              SecRequirementCreateWithString(appRequirement as CFString, [], &requirement) == errSecSuccess,
              SecCodeCopySelf([], &app) == errSecSuccess, let app,
              SecCodeCheckValidity(app, [], requirement) == errSecSuccess,
              SecCodeCopyStaticCode(app, [], &signedBundle) == errSecSuccess, let signedBundle,
              SecStaticCodeCheckValidity(signedBundle, flags, requirement) == errSecSuccess else {
            throw SingBoxProcessError.authorizationFailed(L10n.tr("无法验证辅助服务的签名"))
        }

        let definition: [String: Any] = [
            "Label": serviceID,
            "ProgramArguments": [executable, appRequirement],
            "MachServices": [serviceID: true],
            "AssociatedBundleIdentifiers": [ProxyHelper.appID],
            "RunAtLoad": true
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: definition, format: .xml, options: 0)
        let quote = SingBoxProcessManager.shellQuote
        // Verify the protected copies before replacing a running service. Never run
        // a script, helper or core from the user's writable app bundle as root.
        let command = """
        set -eu
        /bin/mkdir -p /Library/PrivilegedHelperTools
        stage=$(/usr/bin/mktemp -d /Library/PrivilegedHelperTools/\(serviceID).XXXXXX)
        trap '/bin/rm -rf "$stage"' EXIT
        /usr/bin/install -o root -g wheel -m 755 \(quote(helperURL.path)) "$stage/helper"
        /usr/bin/install -o root -g wheel -m 755 \(quote(coreURL.path)) "$stage/core"
        /usr/bin/codesign --verify --strict -R=\(quote(helperRequirement)) "$stage/helper"
        /usr/bin/codesign --verify --strict -R=\(quote(coreRequirement)) "$stage/core"
        /usr/bin/printf '%s' \(quote(String(decoding: data, as: UTF8.self))) > "$stage/service.plist"
        /bin/chmod 644 "$stage/service.plist"
        /bin/launchctl bootout system/\(serviceID) 2>/dev/null || true
        /bin/mv -f "$stage/helper" \(executable)
        /bin/mv -f "$stage/core" \(core)
        /bin/mv -f "$stage/service.plist" \(plist.path)
        if ! /bin/launchctl bootstrap system \(plist.path); then
            /bin/mv -f \(plist.path) "$stage/service.plist"
            exit 1
        fi
        """
        try await SingBoxProcessManager.runAsAdministrator(command, prompt: L10n.tr(
            "安装 Tizi 辅助服务，以后连接系统代理和内置 TUN 无需重复授权。",
            "Install the Tizi helper to use System Proxy and the built-in TUN core without repeated prompts."
        ))
    }
}

/// Keep the connection open while the system proxy is active. The daemon restores
/// its own snapshot if the app disappears without a chance to call disable().
package final class ProxyHelperClient {
    private let connection: NSXPCConnection

    package init?() {
        let adHoc = ProxyHelper.usesAdHocInstallation
        let service = adHoc ? AdHocProxyHelper.serviceID : ProxyHelper.serviceID
        guard let requirement = adHoc ? AdHocProxyHelper.helperRequirement : ProxyHelper.requirement(for: service) else {
            return nil
        }
        connection = NSXPCConnection(machServiceName: service, options: .privileged)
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

    func startTun(config: Data, output: FileHandle) -> Bool {
        request { $0.startTun(config: config, output: output, reply: $1) } ?? false
    }

    func stopTun() {
        _ = request { $0.stopTun(reply: $1) }
        connection.invalidate()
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
