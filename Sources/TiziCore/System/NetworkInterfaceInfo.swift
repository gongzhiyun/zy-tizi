import Foundation
import SystemConfiguration

public enum NetworkInterfaceKind: String, Sendable, Equatable {
    case wifi
    case wiredEthernet
    case cellular
    case other

    public var label: String {
        switch self {
        case .wifi: return "Wi-Fi"
        case .wiredEthernet: return L10n.tr("以太网")
        case .cellular: return L10n.tr("蜂窝网络")
        case .other: return L10n.tr("网络")
        }
    }

    public var symbolName: String {
        switch self {
        case .wifi: return "wifi"
        case .wiredEthernet: return "network"
        case .cellular: return "antenna.radiowaves.left.and.right"
        case .other: return "network"
        }
    }
}

public struct NetworkInterfaceDetail: Sendable, Equatable, Identifiable {
    public var id: String { "\(serviceID ?? "iface"):\(bsdName)" }
    public let serviceID: String?
    public let displayName: String
    public let hardwareName: String?
    public let bsdName: String
    public let kind: NetworkInterfaceKind
    public let ipv4Addresses: [String]
    public let subnetMask: String?
    public let ipv6Addresses: [String]
    public let router: String?
    public let dnsServers: [String]
    public let macAddress: String?
    public let isPrimary: Bool

    public init(
        serviceID: String?,
        displayName: String,
        hardwareName: String? = nil,
        bsdName: String,
        kind: NetworkInterfaceKind,
        ipv4Addresses: [String] = [],
        subnetMask: String? = nil,
        ipv6Addresses: [String] = [],
        router: String? = nil,
        dnsServers: [String] = [],
        macAddress: String? = nil,
        isPrimary: Bool = false
    ) {
        self.serviceID = serviceID
        self.displayName = displayName
        self.hardwareName = hardwareName
        self.bsdName = bsdName
        self.kind = kind
        self.ipv4Addresses = ipv4Addresses
        self.subnetMask = subnetMask
        self.ipv6Addresses = ipv6Addresses
        self.router = router
        self.dnsServers = dnsServers
        self.macAddress = macAddress
        self.isPrimary = isPrimary
    }

    public var primaryIP: String? {
        ipv4Addresses.first ?? ipv6Addresses.first
    }

    public var showsSeparateBSDName: Bool {
        !bsdName.isEmpty && !displayName.localizedCaseInsensitiveContains(bsdName)
    }

    public var distinctHardwareName: String? {
        guard let hardwareName = hardwareName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !hardwareName.isEmpty,
              hardwareName.caseInsensitiveCompare(displayName) != .orderedSame else {
            return nil
        }
        return hardwareName
    }
}

public struct NetworkInterfaceSnapshot: Sendable, Equatable {
    public let isConnected: Bool
    public let primary: NetworkInterfaceDetail?
    public let activeInterfaces: [NetworkInterfaceDetail]
    public let fallbackKind: NetworkInterfaceKind

    public init(
        isConnected: Bool,
        primary: NetworkInterfaceDetail?,
        activeInterfaces: [NetworkInterfaceDetail],
        fallbackKind: NetworkInterfaceKind
    ) {
        self.isConnected = isConnected
        self.primary = primary
        self.activeInterfaces = activeInterfaces
        self.fallbackKind = fallbackKind
    }

    public static let initial = NetworkInterfaceSnapshot(
        isConnected: true,
        primary: nil,
        activeInterfaces: [],
        fallbackKind: .other
    )

    public var otherActiveInterfaces: [NetworkInterfaceDetail] {
        guard let primaryID = primary?.id else { return activeInterfaces }
        return activeInterfaces.filter { $0.id != primaryID }
    }

    public var barTitle: String {
        guard isConnected else { return L10n.tr("网络已断开") }
        return primary?.displayName ?? fallbackKind.label
    }

    public var barBSDName: String? {
        guard isConnected, let primary, primary.showsSeparateBSDName else { return nil }
        return primary.bsdName
    }

    public var symbolName: String {
        guard isConnected else {
            return fallbackKind == .wifi ? "wifi.slash" : "network.slash"
        }
        return primary?.kind.symbolName ?? fallbackKind.symbolName
    }

    public var accessibilitySummary: String {
        guard isConnected else { return L10n.tr("网络已断开") }
        if let primary {
            return primary.showsSeparateBSDName
                ? "\(primary.displayName) (\(primary.bsdName))"
                : primary.displayName
        }
        return fallbackKind.label
    }

    public func tooltip(hidden: Bool) -> String {
        guard isConnected else { return L10n.tr("当前网络已断开，点击查看详情") }
        guard let primary else {
            return L10n.tr("\(fallbackKind.label)\n点击查看网卡详情", "\(fallbackKind.label)\nClick to inspect interface details")
        }
        let title = primary.showsSeparateBSDName
            ? "\(primary.displayName) (\(primary.bsdName))"
            : primary.displayName
        if !hidden, let ip = primary.primaryIP {
            return L10n.tr("\(title) · \(ip)\n点击查看完整网卡信息", "\(title) · \(ip)\nClick to view full interface details")
        }
        return L10n.tr("\(title)\n点击查看完整网卡信息", "\(title)\nClick to view full interface details")
    }
}

package struct HardwareInterfaceRecord: Sendable, Equatable {
    let bsdName: String
    let localizedName: String?
    let interfaceType: String?
    let macAddress: String?
}

public enum NetworkInterfaceInspector {
    private static let ignoredServicePrefixes = ["wg-", "utun", "tailscale", "clash", "vpn", "sing-box", "v2ray"]
    private static let ignoredServiceTypes: Set<String> = ["vpn", "ppp", "ipsec", "l2tp", "pptp"]
    private static let virtualBSDPrefixes = [
        "utun", "lo", "awdl", "llw", "anpi", "ap", "gif", "stf", "ipsec", "ppp", "pktap", "xhc", "vmenet", "feth"
    ]

    public static func currentSnapshot(
        isConnected: Bool = true,
        preferredBSDNames: [String] = [],
        fallbackKind: NetworkInterfaceKind = .other
    ) -> NetworkInterfaceSnapshot {
        let keys = [
            "State:/Network/Global/IPv4",
            "State:/Network/Global/IPv6",
            "State:/Network/Global/DNS",
            "Setup:/Network/Global/IPv4"
        ]
        let patterns = [
            "Setup:/Network/Service/[^/]+(/Interface)?$",
            "State:/Network/Service/[^/]+/(IPv4|IPv6|DNS)$",
            "State:/Network/Interface/[^/]+/(IPv4|IPv6|Link)$"
        ]
        let dynamicValues: [String: [String: Any]]
        if let store = SCDynamicStoreCreate(nil, "Tizi" as CFString, nil, nil),
           let raw = SCDynamicStoreCopyMultiple(store, keys as CFArray, patterns as CFArray) as? [String: [String: Any]] {
            dynamicValues = raw
        } else {
            dynamicValues = [:]
        }

        let hardware = readHardwareInterfaces()
        return parseSnapshot(
            dynamicStoreValues: dynamicValues,
            hardwarePorts: hardware,
            isConnected: isConnected,
            preferredBSDNames: preferredBSDNames,
            fallbackKind: fallbackKind
        )
    }

    private static func readHardwareInterfaces() -> [String: HardwareInterfaceRecord] {
        guard let rawInterfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var map: [String: HardwareInterfaceRecord] = [:]
        for iface in rawInterfaces {
            guard let bsd = SCNetworkInterfaceGetBSDName(iface) as String?, !bsd.isEmpty else { continue }
            let localized = (SCNetworkInterfaceGetLocalizedDisplayName(iface) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let type = SCNetworkInterfaceGetInterfaceType(iface) as String?
            let mac = (SCNetworkInterfaceGetHardwareAddressString(iface) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines)
            map[bsd] = HardwareInterfaceRecord(
                bsdName: bsd,
                localizedName: localized?.isEmpty == true ? nil : localized,
                interfaceType: type,
                macAddress: mac?.isEmpty == true ? nil : mac
            )
        }
        return map
    }

    package static func parseSnapshot(
        dynamicStoreValues values: [String: [String: Any]],
        hardwarePorts: [String: HardwareInterfaceRecord],
        isConnected: Bool,
        preferredBSDNames: [String] = [],
        fallbackKind: NetworkInterfaceKind = .other
    ) -> NetworkInterfaceSnapshot {
        guard isConnected else {
            return NetworkInterfaceSnapshot(
                isConnected: false,
                primary: nil,
                activeInterfaces: [],
                fallbackKind: fallbackKind
            )
        }

        let globalIPv4 = values["State:/Network/Global/IPv4"]
        let globalIPv6 = values["State:/Network/Global/IPv6"]
        let globalDNS = (values["State:/Network/Global/DNS"]?["ServerAddresses"] as? [String] ?? [])
            .filter { !$0.isEmpty }
        let serviceOrder = values["Setup:/Network/Global/IPv4"]?["ServiceOrder"] as? [String] ?? []

        let primaryServiceID = (globalIPv4?["PrimaryService"] as? String)
            ?? (globalIPv6?["PrimaryService"] as? String)
        let primaryGlobalInterface = [
            globalIPv4?["PrimaryInterface"] as? String,
            globalIPv6?["PrimaryInterface"] as? String
        ].compactMap { $0 }.first { !isVirtualBSD($0) }

        var candidates: [NetworkInterfaceDetail] = []
        var seenBSDs = Set<String>()

        for id in serviceOrder {
            guard let service = values["Setup:/Network/Service/\(id)"],
                  service["__INACTIVE__"] == nil else { continue }
            let ifaceSetup = values["Setup:/Network/Service/\(id)/Interface"]
            if isIgnoredService(service: service, ifaceSetup: ifaceSetup) { continue }

            let stateIPv4 = values["State:/Network/Service/\(id)/IPv4"]
            let stateIPv6 = values["State:/Network/Service/\(id)/IPv6"]
            let stateDNS = values["State:/Network/Service/\(id)/DNS"]

            guard let bsdName = nonEmpty(stateIPv4?["InterfaceName"] as? String)
                ?? nonEmpty(stateIPv6?["InterfaceName"] as? String)
                ?? nonEmpty(ifaceSetup?["DeviceName"] as? String),
                !isVirtualBSD(bsdName) else { continue }

            if isLinkExplicitlyDown(bsdName: bsdName, values: values) { continue }

            let rawIPv4 = (stateIPv4?["Addresses"] as? [String] ?? [])
                .filter { !$0.isEmpty }
            let routableIPv4 = rawIPv4.filter { !isLinkLocalIPv4($0) }
            let rawIPv6 = (stateIPv6?["Addresses"] as? [String] ?? [])
                .filter { !$0.isEmpty }
            let globalIPv6List = rawIPv6.filter { !isLinkLocalIPv6($0) }

            let hiddenConfig = isTruthy(ifaceSetup?["HiddenConfiguration"])
            let hasRoutableAddress = !routableIPv4.isEmpty || !globalIPv6List.isEmpty
            if !hasRoutableAddress {
                // Skip inactive or internal hidden adapters that only hold link-local addresses.
                if hiddenConfig || (rawIPv4.isEmpty && rawIPv6.isEmpty) { continue }
                let explicitlyPreferred = id == primaryServiceID
                    || bsdName == primaryGlobalInterface
                    || preferredBSDNames.contains(bsdName)
                guard explicitlyPreferred else { continue }
            }

            let hw = hardwarePorts[bsdName]
            let displayName = nonEmpty(service["UserDefinedName"] as? String)
                ?? nonEmpty(ifaceSetup?["UserDefinedName"] as? String)
                ?? hw?.localizedName
                ?? bsdName
            let hardwareName = hw?.localizedName ?? nonEmpty(ifaceSetup?["UserDefinedName"] as? String)
            let kind = resolveKind(
                hardwareType: hw?.interfaceType,
                setupHardware: ifaceSetup?["Hardware"] as? String,
                setupType: ifaceSetup?["Type"] as? String,
                displayName: displayName,
                fallbackKind: preferredBSDNames.contains(bsdName) ? fallbackKind : .other
            )
            let ipv4 = routableIPv4.isEmpty ? rawIPv4 : routableIPv4
            let ipv6 = globalIPv6List
            let subnetMask = (stateIPv4?["SubnetMasks"] as? [String])?.first(where: { !$0.isEmpty })
                ?? (values["State:/Network/Interface/\(bsdName)/IPv4"]?["SubnetMasks"] as? [String])?.first(where: { !$0.isEmpty })
            let router = nonEmpty(stateIPv4?["Router"] as? String)
                ?? nonEmpty(stateIPv6?["Router"] as? String)
            let dns = (stateDNS?["ServerAddresses"] as? [String] ?? []).filter { !$0.isEmpty }

            seenBSDs.insert(bsdName)
            candidates.append(NetworkInterfaceDetail(
                serviceID: id,
                displayName: displayName,
                hardwareName: hardwareName,
                bsdName: bsdName,
                kind: kind,
                ipv4Addresses: ipv4,
                subnetMask: subnetMask,
                ipv6Addresses: ipv6,
                router: router,
                dnsServers: dns,
                macAddress: hw?.macAddress,
                isPrimary: false
            ))
        }

        // Also inspect unmanaged physical interfaces reported by NWPathMonitor or Global state.
        let fallbackBSDs = ([primaryGlobalInterface].compactMap { $0 } + preferredBSDNames)
            .filter { !isVirtualBSD($0) && !seenBSDs.contains($0) }
        for bsd in fallbackBSDs {
            guard !seenBSDs.contains(bsd) else { continue }
            guard !isLinkExplicitlyDown(bsdName: bsd, values: values) else { continue }
            let ifaceIPv4 = values["State:/Network/Interface/\(bsd)/IPv4"]
            let ifaceIPv6 = values["State:/Network/Interface/\(bsd)/IPv6"]
            let rawIPv4 = (ifaceIPv4?["Addresses"] as? [String] ?? []).filter { !$0.isEmpty }
            let routableIPv4 = rawIPv4.filter { !isLinkLocalIPv4($0) }
            let globalIPv6List = (ifaceIPv6?["Addresses"] as? [String] ?? [])
                .filter { !$0.isEmpty && !isLinkLocalIPv6($0) }
            let hw = hardwarePorts[bsd]
            guard !routableIPv4.isEmpty || !globalIPv6List.isEmpty || hw != nil else { continue }

            let displayName = hw?.localizedName ?? bsd
            let kind = resolveKind(
                hardwareType: hw?.interfaceType,
                setupHardware: nil,
                setupType: nil,
                displayName: displayName,
                fallbackKind: preferredBSDNames.contains(bsd) ? fallbackKind : .other
            )
            let router = (bsd == primaryGlobalInterface)
                ? (nonEmpty(globalIPv4?["Router"] as? String) ?? nonEmpty(globalIPv6?["Router"] as? String))
                : nil
            seenBSDs.insert(bsd)
            candidates.append(NetworkInterfaceDetail(
                serviceID: nil,
                displayName: displayName,
                hardwareName: hw?.localizedName,
                bsdName: bsd,
                kind: kind,
                ipv4Addresses: routableIPv4.isEmpty ? rawIPv4 : routableIPv4,
                subnetMask: (ifaceIPv4?["SubnetMasks"] as? [String])?.first(where: { !$0.isEmpty }),
                ipv6Addresses: globalIPv6List,
                router: router,
                dnsServers: [],
                macAddress: hw?.macAddress,
                isPrimary: false
            ))
        }

        guard !candidates.isEmpty else {
            return NetworkInterfaceSnapshot(
                isConnected: true,
                primary: nil,
                activeInterfaces: [],
                fallbackKind: fallbackKind
            )
        }

        let primaryIndex = selectPrimaryIndex(
            in: candidates,
            primaryServiceID: primaryServiceID,
            primaryGlobalInterface: primaryGlobalInterface,
            preferredBSDNames: preferredBSDNames
        )

        var ordered: [NetworkInterfaceDetail] = []
        ordered.reserveCapacity(candidates.count)
        let rawPrimary = candidates[primaryIndex]
        let enrichedPrimary = NetworkInterfaceDetail(
            serviceID: rawPrimary.serviceID,
            displayName: rawPrimary.displayName,
            hardwareName: rawPrimary.hardwareName,
            bsdName: rawPrimary.bsdName,
            kind: rawPrimary.kind,
            ipv4Addresses: rawPrimary.ipv4Addresses,
            subnetMask: rawPrimary.subnetMask,
            ipv6Addresses: rawPrimary.ipv6Addresses,
            router: rawPrimary.router ?? ((rawPrimary.bsdName == primaryGlobalInterface) ? nonEmpty(globalIPv4?["Router"] as? String) : nil),
            dnsServers: rawPrimary.dnsServers.isEmpty ? globalDNS : rawPrimary.dnsServers,
            macAddress: rawPrimary.macAddress,
            isPrimary: true
        )
        ordered.append(enrichedPrimary)
        for (idx, item) in candidates.enumerated() where idx != primaryIndex {
            ordered.append(item)
        }

        return NetworkInterfaceSnapshot(
            isConnected: true,
            primary: enrichedPrimary,
            activeInterfaces: ordered,
            fallbackKind: enrichedPrimary.kind
        )
    }

    private static func selectPrimaryIndex(
        in candidates: [NetworkInterfaceDetail],
        primaryServiceID: String?,
        primaryGlobalInterface: String?,
        preferredBSDNames: [String]
    ) -> Int {
        if let primaryServiceID,
           let idx = candidates.firstIndex(where: { $0.serviceID == primaryServiceID }) {
            return idx
        }
        if let primaryGlobalInterface,
           let idx = candidates.firstIndex(where: { $0.bsdName == primaryGlobalInterface }) {
            return idx
        }
        for bsd in preferredBSDNames where !isVirtualBSD(bsd) {
            if let idx = candidates.firstIndex(where: { $0.bsdName == bsd }) {
                return idx
            }
        }
        return 0
    }

    private static func isIgnoredService(service: [String: Any], ifaceSetup: [String: Any]?) -> Bool {
        if let name = service["UserDefinedName"] as? String {
            let lower = name.lowercased()
            if ignoredServicePrefixes.contains(where: lower.hasPrefix) {
                return true
            }
        }
        if let type = (ifaceSetup?["Type"] as? String)?.lowercased(),
           ignoredServiceTypes.contains(type) {
            return true
        }
        return false
    }

    private static func isVirtualBSD(_ name: String) -> Bool {
        let lower = name.lowercased()
        return virtualBSDPrefixes.contains(where: lower.hasPrefix)
    }

    private static func isLinkExplicitlyDown(bsdName: String, values: [String: [String: Any]]) -> Bool {
        guard let link = values["State:/Network/Interface/\(bsdName)/Link"],
              let active = link["Active"] else { return false }
        if let boolValue = active as? Bool { return !boolValue }
        if let intValue = active as? Int { return intValue == 0 }
        return false
    }

    private static func isTruthy(_ value: Any?) -> Bool {
        if let boolValue = value as? Bool { return boolValue }
        if let intValue = value as? Int { return intValue != 0 }
        return false
    }

    private static func isLinkLocalIPv4(_ address: String) -> Bool {
        address.hasPrefix("169.254.")
    }

    private static func isLinkLocalIPv6(_ address: String) -> Bool {
        address.lowercased().hasPrefix("fe80:")
    }

    private static func resolveKind(
        hardwareType: String?,
        setupHardware: String?,
        setupType: String?,
        displayName: String,
        fallbackKind: NetworkInterfaceKind
    ) -> NetworkInterfaceKind {
        let tokens = [hardwareType, setupHardware, setupType, displayName]
            .compactMap { $0?.lowercased() }
        if tokens.contains(where: {
            $0.contains("ieee80211") || $0.contains("airport") || $0.contains("wi-fi") || $0 == "wifi"
        }) {
            return .wifi
        }
        if tokens.contains(where: {
            $0.contains("wwan") || $0.contains("cellular") || $0.contains("modem")
        }) {
            return .cellular
        }
        if tokens.contains(where: {
            $0.contains("ethernet") || $0.contains("thunderbolt") || $0.contains("bridge")
                || $0.contains("firewire") || $0.contains("bond") || $0.contains("vlan")
        }) {
            return .wiredEthernet
        }
        return fallbackKind
    }

    private static func nonEmpty(_ string: String?) -> String? {
        guard let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
