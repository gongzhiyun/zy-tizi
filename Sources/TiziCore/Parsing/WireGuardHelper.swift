import CryptoKit
import Darwin
import Foundation

public struct WireGuardKeyPair: Sendable, Equatable {
    public let privateKey: String
    public let publicKey: String

    public init(privateKey: String, publicKey: String) {
        self.privateKey = privateKey
        self.publicKey = publicKey
    }
}

public enum WireGuardHelper {
    public static let defaultAllowedIPs: [String] = ["0.0.0.0/0", "::/0"]
    public static let defaultPort: Int = 51820

    /// Generates a Curve25519 WireGuard key pair (RFC 7748 clamped) compatible with wg / sing-box.
    public static func generateKeyPair() -> WireGuardKeyPair {
        var raw = Data(Curve25519.KeyAgreement.PrivateKey().rawRepresentation)
        if raw.count == 32 {
            raw[0] &= 248
            raw[31] = (raw[31] & 127) | 64
        }
        let key = (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw))
            ?? Curve25519.KeyAgreement.PrivateKey()
        return WireGuardKeyPair(
            privateKey: key.rawRepresentation.base64EncodedString(),
            publicKey: key.publicKey.rawRepresentation.base64EncodedString()
        )
    }

    /// Derives the Base64 Curve25519 public key from a Base64 WireGuard private key.
    public static func derivePublicKey(fromPrivateKey raw: String?) -> String? {
        guard let canonical = canonicalKey(raw),
              let data = Data(base64Encoded: canonical),
              data.count == 32,
              let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
        else { return nil }
        return key.publicKey.rawRepresentation.base64EncodedString()
    }

    /// Validates that the given string decodes to a 32-byte WireGuard Curve25519 key.
    public static func isValidKey(_ raw: String?) -> Bool {
        canonicalKey(raw) != nil
    }

    /// Normalizes a WireGuard Base64 key (tolerating URL-safe Base64, missing '=' padding, or space-for-'+')
    /// into canonical 44-character standard Base64. Returns nil if not a valid 32-byte key.
    public static func canonicalKey(_ raw: String?) -> String? {
        guard var cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty else {
            return nil
        }
        // Query decoders sometimes turn '+' into space in Base64 values
        cleaned = cleaned
            .replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = cleaned.count % 4
        if remainder > 0 {
            cleaned += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: cleaned), data.count == 32 else {
            return nil
        }
        return data.base64EncodedString()
    }

    /// Normalizes a single IPv4 or IPv6 address/CIDR into a valid CIDR prefix string (e.g. "10.0.0.2" -> "10.0.0.2/32").
    public static func normalizeCIDR(_ raw: String) -> String? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'[]"))
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        var ipPart = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
        if ipPart.hasPrefix("[") && ipPart.hasSuffix("]") {
            ipPart = String(ipPart.dropFirst().dropLast())
        }

        if isValidIPv4(ipPart) {
            if parts.count == 1 {
                return "\(ipPart)/32"
            }
            guard let prefix = Int(parts[1].trimmingCharacters(in: .whitespaces)), (0...32).contains(prefix) else {
                return nil
            }
            return "\(ipPart)/\(prefix)"
        }

        if isValidIPv6(ipPart) {
            if parts.count == 1 {
                return "\(ipPart)/128"
            }
            guard let prefix = Int(parts[1].trimmingCharacters(in: .whitespaces)), (0...128).contains(prefix) else {
                return nil
            }
            return "\(ipPart)/\(prefix)"
        }

        return nil
    }

    /// Parses comma/semicolon/whitespace-separated CIDR or IP tokens into deduplicated canonical CIDR strings.
    public static func parseCIDRList(_ raw: String?) -> [String] {
        guard let raw = raw?.nonEmpty else { return [] }
        let stripped = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        let tokens = stripped.components(separatedBy: CharacterSet(charactersIn: ",;\n\r\t "))
        var result: [String] = []
        var seen: Set<String> = []
        for token in tokens {
            guard let cidr = normalizeCIDR(token), !seen.contains(cidr) else { continue }
            seen.insert(cidr)
            result.append(cidr)
        }
        return result
    }

    /// Parses plain DNS/IP tokens (comma/whitespace-separated) without forcing CIDR suffixes.
    public static func parseStringList(_ raw: String?) -> [String] {
        guard let raw = raw?.nonEmpty else { return [] }
        let stripped = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        var result: [String] = []
        var seen: Set<String> = []
        for token in stripped.components(separatedBy: CharacterSet(charactersIn: ",;\n\r\t ")) {
            let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            guard !cleaned.isEmpty, !seen.contains(cleaned) else { continue }
            seen.insert(cleaned)
            result.append(cleaned)
        }
        return result
    }

    /// Parses WireGuard reserved 3-byte field from CSV ("1, 2, 3"), bracket list ("[1,2,3]"), or Base64 ("DCI4").
    public static func parseReserved(_ raw: String?) -> [Int] {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return []
        }
        let stripped = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]\"' "))
        let parts = stripped
            .components(separatedBy: CharacterSet(charactersIn: ",; "))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if parts.count == 3 {
            let ints = parts.compactMap(Int.init)
            if ints.count == 3 && ints.allSatisfy({ (0...255).contains($0) }) {
                return ints
            }
        }

        // Try Base64 3-byte representation (e.g. Cloudflare WARP client_id)
        var b64 = stripped
            .replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        if let data = Data(base64Encoded: b64), data.count == 3 {
            return data.map { Int($0) }
        }

        return []
    }

    public static func formatReserved(_ bytes: [Int]) -> String {
        guard bytes.count == 3 else { return "" }
        return bytes.map(String.init).joined(separator: ",")
    }

    /// Strips optional IPv6 brackets from an endpoint host for sing-box JSON.
    public static func stripBrackets(_ host: String) -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }

    /// Formats host:port, wrapping bare IPv6 literals in brackets.
    public static func formatEndpoint(host: String, port: Int) -> String {
        let clean = stripBrackets(host)
        if clean.contains(":") {
            return "[\(clean)]:\(port)"
        }
        return "\(clean):\(port)"
    }

    /// Validates a WireGuard ProxyNode before generating sing-box config or saving.
    /// Returns nil if valid, or a localized human-readable error message if invalid.
    public static func validationError(for node: ProxyNode) -> String? {
        guard node.protocolType == .wireguard else { return nil }
        let name = node.displayName

        if stripBrackets(node.server).isEmpty {
            return L10n.tr("WireGuard 节点「\(name)」缺少服务器地址", "WireGuard node “\(name)” is missing a server endpoint")
        }
        if node.port <= 0 || node.port > 65535 {
            return L10n.tr("WireGuard 节点「\(name)」端口无效（需在 1–65535 之间）", "WireGuard node “\(name)” has an invalid port (must be 1–65535)")
        }
        if !isValidKey(node.wireguardPrivateKey) {
            return L10n.tr("WireGuard 节点「\(name)」客户端私钥无效（需为 32 字节 Base64）", "WireGuard node “\(name)” has an invalid client private key (32-byte Base64)")
        }
        if !isValidKey(node.wireguardPublicKey) {
            return L10n.tr("WireGuard 节点「\(name)」服务端公钥无效（需为 32 字节 Base64）", "WireGuard node “\(name)” has an invalid peer public key (32-byte Base64)")
        }
        if let psk = node.wireguardPresharedKey?.nonEmpty, !isValidKey(psk) {
            return L10n.tr("WireGuard 节点「\(name)」预共享密钥 (PresharedKey) 格式无效", "WireGuard node “\(name)” has an invalid PresharedKey")
        }
        let validAddrs = node.wireguardLocalAddresses.compactMap { normalizeCIDR($0) }
        if validAddrs.isEmpty {
            return L10n.tr("WireGuard 节点「\(name)」缺少有效的本地隧道地址（如 10.0.0.2/32）", "WireGuard node “\(name)” is missing a valid local tunnel address (e.g. 10.0.0.2/32)")
        }
        if !node.wireguardReserved.isEmpty {
            let validReserved = node.wireguardReserved.count == 3
                && node.wireguardReserved.allSatisfy { (0...255).contains($0) }
            if !validReserved {
                return L10n.tr("WireGuard 节点「\(name)」Reserved 需为 3 个 0–255 的字节", "WireGuard node “\(name)” Reserved must be 3 bytes (0–255)")
            }
        }
        if let mtu = node.wireguardMTU, !(576...65535).contains(mtu) {
            return L10n.tr("WireGuard 节点「\(name)」MTU 需在 576–65535 之间", "WireGuard node “\(name)” MTU must be between 576 and 65535")
        }
        if let ka = node.wireguardKeepalive, !(0...65535).contains(ka) {
            return L10n.tr("WireGuard 节点「\(name)」Keepalive 间隔无效", "WireGuard node “\(name)” has an invalid Keepalive interval")
        }
        return nil
    }

    public static func isIPAddress(_ host: String) -> Bool {
        let clean = stripBrackets(host)
        return isValidIPv4(clean) || isValidIPv6(clean)
    }

    /// Picks a usable DNS server IP for a WireGuard endpoint (preferring IPv4, defaulting to 1.1.1.1).
    public static func preferredDNSServerIP(for node: ProxyNode) -> String {
        let cleaned = node.wireguardDNS.map { stripBrackets($0) }
        if let v4 = cleaned.first(where: { isValidIPv4($0) }) {
            return v4
        }
        let hasIPv6Local = node.wireguardLocalAddresses.contains { addr in
            let ip = stripBrackets(String(addr.split(separator: "/").first ?? ""))
            return isValidIPv6(ip)
        }
        if hasIPv6Local, let v6 = cleaned.first(where: { isValidIPv6($0) }) {
            return v6
        }
        return "1.1.1.1"
    }

    private static func isValidIPv4(_ ip: String) -> Bool {
        var addr = in_addr()
        return ip.withCString { inet_pton(AF_INET, $0, &addr) == 1 }
    }

    private static func isValidIPv6(_ ip: String) -> Bool {
        var addr = in6_addr()
        return ip.withCString { inet_pton(AF_INET6, $0, &addr) == 1 }
    }
}
