import Foundation
import SystemConfiguration
import TiziCore

private final class ProxyService: NSObject, NSXPCListenerDelegate, ProxyHelperProtocol, @unchecked Sendable {
    // Never load proxy settings or recovery data from a user-writable directory as root.
    private let proxy = SystemProxyManager(
        recoveryURL: URL(fileURLWithPath: "/var/db/com.tizi.client.proxy.plist")
    )
    private let lock = NSLock()
    private var owner: ObjectIdentifier?

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let id = ObjectIdentifier(connection)
        connection.exportedInterface = NSXPCInterface(with: ProxyHelperProtocol.self)
        connection.exportedObject = self
        connection.invalidationHandler = { [weak self] in
            _ = self?.restore(for: id, releaseOnFailure: true)
        }
        connection.resume()
        return true
    }

    func enable(port: Int, services: [String], bypassDomains: [String], reply: @escaping ([String]) -> Void) {
        var uid: uid_t = 0
        guard let connection = NSXPCConnection.current(),
              SCDynamicStoreCopyConsoleUser(nil, &uid, nil) != nil, uid == connection.effectiveUserIdentifier,
              (1024...65535).contains(port), !services.isEmpty else {
            reply([])
            return
        }
        let id = ObjectIdentifier(connection)
        let applied: [String] = lock.withLock {
            if let owner {
                guard owner == id else { return [] }
            } else {
                guard proxy.recoverIfNeeded() else { return [] }
            }
            let result = proxy.enable(port: port, services: services, bypassDomains: bypassDomains)
            if !result.isEmpty {
                owner = id
            } else if owner == nil {
                _ = proxy.recoverIfNeeded()
            }
            return result
        }
        reply(applied)
    }

    func disable(reply: @escaping (Bool) -> Void) {
        guard let connection = NSXPCConnection.current() else { return reply(false) }
        reply(restore(for: ObjectIdentifier(connection)))
    }

    // An old connection's invalidation must never undo a newer session.
    // Keep ownership on an in-session disable() failure so the live session stays protected.
    func restore(for id: ObjectIdentifier? = nil, releaseOnFailure: Bool = false) -> Bool {
        lock.withLock {
            guard let owner else { return proxy.recoverIfNeeded() }
            if let id, id != owner { return false }
            let ok = proxy.disable()
            if ok || releaseOnFailure || id == nil {
                self.owner = nil
            }
            return ok
        }
    }
}

guard geteuid() == 0, let requirement = ProxyHelper.requirement(for: ProxyHelper.appID) else {
    exit(EXIT_FAILURE)
}
umask(0o077)
private let service = ProxyService()
_ = service.restore()
signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler {
    _ = service.restore()
    exit(EXIT_SUCCESS)
}
termination.resume()

let listener = NSXPCListener(machServiceName: ProxyHelper.serviceID)
listener.setConnectionCodeSigningRequirement(requirement)
listener.delegate = service
listener.resume()
dispatchMain()
