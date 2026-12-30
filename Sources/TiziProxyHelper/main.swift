import Foundation
import Security
import SystemConfiguration
import TiziCore

private final class ProxyService: NSObject, NSXPCListenerDelegate, ProxyHelperProtocol, @unchecked Sendable {
    // Never load proxy settings or recovery data from a user-writable directory as root.
    private let proxy = SystemProxyManager(
        recoveryURL: URL(fileURLWithPath: "/var/db/com.tizi.client.proxy.plist")
    )
    private let lock = NSLock()
    private var owner: ObjectIdentifier?
    private var tun: (owner: ObjectIdentifier, process: Process)?

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let id = ObjectIdentifier(connection)
        connection.exportedInterface = NSXPCInterface(with: ProxyHelperProtocol.self)
        connection.exportedObject = self
        connection.invalidationHandler = { [weak self] in
            _ = self?.restore(for: id, releaseOnFailure: true)
            _ = self?.stopTun(for: id)
        }
        connection.resume()
        return true
    }

    private var consoleConnection: NSXPCConnection? {
        var uid: uid_t = 0
        guard let connection = NSXPCConnection.current(),
              SCDynamicStoreCopyConsoleUser(nil, &uid, nil) != nil,
              uid == connection.effectiveUserIdentifier else { return nil }
        return connection
    }

    func enable(port: Int, services: [String], bypassDomains: [String], reply: @escaping ([String]) -> Void) {
        guard let connection = consoleConnection,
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

    func startTun(config: Data, output: FileHandle, reply: @escaping (Bool) -> Void) {
        // Close our copy after spawning so the app sees EOF when the core exits.
        defer { try? output.close() }
        guard let connection = consoleConnection else { return reply(false) }
        let started = lock.withLock {
            guard tun?.process.isRunning != true else { return false }
            let child = Process()
            do {
                let executable = try tunExecutable()
                defer {
                    if executable.path != AdHocProxyHelper.core {
                        try? FileManager.default.removeItem(at: executable)
                    }
                }
                let input = Pipe()
                child.executableURL = executable
                child.arguments = ["run", "--disable-color", "-c", "stdin"]
                child.standardInput = input
                child.standardOutput = output
                child.standardError = output
                try child.run()
                let writer = input.fileHandleForWriting
                defer { try? writer.close() }
                _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
                try writer.write(contentsOf: config)
                tun = (ObjectIdentifier(connection), child)
                return true
            } catch {
                SingBoxProcessManager.terminate(child)
                return false
            }
        }
        reply(started)
    }

    // The ad-hoc installer already made a protected copy. For SMAppService the
    // bundle is writable, so check and execute the same root-owned copy.
    private func tunExecutable() throws -> URL {
        if CommandLine.arguments[0] == AdHocProxyHelper.executable {
            return URL(fileURLWithPath: AdHocProxyHelper.core)
        }
        let source = Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/bin/sing-box")
        let copy = URL(fileURLWithPath: "/var/db/\(ProxyHelper.serviceID).sing-box")
        try Data(contentsOf: source).write(to: copy, options: .atomic)
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard chmod(copy.path, 0o700) == 0,
              let rule = ProxyHelper.requirement(for: ProxyHelper.appID + ".sing-box"),
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCreateWithPath(copy as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else {
            try? FileManager.default.removeItem(at: copy)
            throw CocoaError(.executableNotLoadable)
        }
        return copy
    }

    func stopTun(reply: @escaping (Bool) -> Void) {
        guard let connection = NSXPCConnection.current() else { return reply(false) }
        reply(stopTun(for: ObjectIdentifier(connection)))
    }

    func stopTun(for id: ObjectIdentifier? = nil) -> Bool {
        lock.withLock {
            guard let tun else { return true }
            if let id, id != tun.owner { return false }
            SingBoxProcessManager.terminate(tun.process)
            self.tun = nil
            return true
        }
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

guard geteuid() == 0 else { exit(EXIT_FAILURE) }
let serviceID: String
let requirement: String
if CommandLine.arguments[0] == AdHocProxyHelper.executable {
    guard CommandLine.arguments.count == 2 else { exit(EXIT_FAILURE) }
    serviceID = AdHocProxyHelper.serviceID
    requirement = CommandLine.arguments[1]
} else {
    guard let rule = ProxyHelper.requirement(for: ProxyHelper.appID) else { exit(EXIT_FAILURE) }
    serviceID = ProxyHelper.serviceID
    requirement = rule
}
umask(0o077)
private let service = ProxyService()
_ = service.restore()
signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler {
    _ = service.restore()
    _ = service.stopTun()
    exit(EXIT_SUCCESS)
}
termination.resume()

let listener = NSXPCListener(machServiceName: serviceID)
listener.setConnectionCodeSigningRequirement(requirement)
listener.delegate = service
listener.resume()
dispatchMain()
