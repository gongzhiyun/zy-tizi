import Foundation
import Darwin

public enum SingBoxProcessError: LocalizedError, Sendable {
    case binaryNotFound(String)
    case portInUse(Int)
    case authorizationCancelled
    case authorizationFailed(String)
    case startTimeout(String)
    case processExited(Int32, String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound(let path):
            return L10n.tr("未找到 sing-box 可执行文件：\(path)", "sing-box executable not found: \(path)")
        case .portInUse(let port):
            return L10n.tr(
                "本地端口 \(port) 已被其他程序占用。请在设置中更换端口，或先关闭占用该端口的程序。",
                "Local port \(port) is already in use. Choose another port in Settings or stop the app using it."
            )
        case .authorizationCancelled:
            return L10n.tr("已取消授权")
        case .authorizationFailed(let detail):
            return L10n.tr("管理员授权失败：\(detail)", "Administrator authorization failed: \(detail)")
        case .startTimeout(let detail):
            return L10n.tr("sing-box 启动超时：\(detail)", "sing-box startup timed out: \(detail)")
        case .processExited(let code, let detail):
            return L10n.tr("sing-box 启动失败 (退出码 \(code))：\(detail)", "sing-box failed to start (exit code \(code)): \(detail)")
        }
    }
}

public final class SingBoxProcessManager: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var outputPipe: Pipe?
    private var tunHelper: ProxyHelperClient?
    private var elevatedLockURL: URL?
    private var elevatedPidURL: URL?
    private var elevatedLogURL: URL?
    private var elevatedMonitorTask: Task<Void, Never>?
    private var logLines: [String] = []
    private var logByteBuffer = Data()
    private let maxLogLines = 300
    private var _onLogLine: (@Sendable (String) -> Void)?
    private var _onLogLines: (@Sendable ([String]) -> Void)?
    private var _onUnexpectedExit: (@Sendable (Int32) -> Void)?

    private static let ansiRegex = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;]*[a-zA-Z]")

    public var onLogLine: (@Sendable (String) -> Void)? {
        get { lock.withLock { _onLogLine } }
        set { lock.withLock { _onLogLine = newValue } }
    }

    public var onLogLines: (@Sendable ([String]) -> Void)? {
        get { lock.withLock { _onLogLines } }
        set { lock.withLock { _onLogLines = newValue } }
    }

    public var onUnexpectedExit: (@Sendable (Int32) -> Void)? {
        get { lock.withLock { _onUnexpectedExit } }
        set { lock.withLock { _onUnexpectedExit = newValue } }
    }

    public init() {}

    public var isRunning: Bool {
        lock.withLock {
            if tunHelper != nil || process?.isRunning == true {
                return true
            }
            if let pidURL = elevatedPidURL, let pid = Self.readPidFile(pidURL) {
                return Self.isProcessAlive(pid: pid)
            }
            return false
        }
    }

    public func recentLogs() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return logLines
    }

    public func clearLogs() {
        lock.lock()
        logLines.removeAll()
        logByteBuffer.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    public static func isPortAvailable(_ port: Int) -> Bool {
        guard (1...65535).contains(port) else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port)).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    public static func findAvailablePort(preferred: Int) -> Int {
        let clamped = min(max(preferred, 1024), 65535)
        if isPortAvailable(clamped) {
            return clamped
        }
        let upper = min(clamped + 50, 65535)
        if clamped < upper {
            for candidate in (clamped + 1)...upper where isPortAvailable(candidate) {
                return candidate
            }
        }
        if let ephemeral = allocateEphemeralPort() {
            return ephemeral
        }
        return clamped
    }

    private static func allocateEphemeralPort() -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return nil }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let got = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        guard got == 0 else { return nil }
        let port = Int(UInt16(bigEndian: addr.sin_port))
        return (1...65535).contains(port) ? port : nil
    }

    private final class CancellableProcessBox: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        func set(_ proc: Process?) -> Bool {
            lock.withLock {
                if cancelled {
                    proc?.terminate()
                    return false
                }
                process = proc
                return true
            }
        }

        func clear() {
            lock.withLock { process = nil }
        }

        func cancel() {
            let proc = lock.withLock { () -> Process? in
                cancelled = true
                return process
            }
            if let proc, proc.isRunning {
                proc.terminate()
            }
        }
    }

    /// Validate a replacement without overwriting the running config or binding its ports.
    public static func check(_ options: SingBoxConfigBuilder.BuildOptions) async throws {
        let data = try SingBoxConfigBuilder.buildJSONData(options: options, appManagedSelection: true)
        let binaryPath = options.settings.effectiveSingBoxPath
        let processBox = CancellableProcessBox()

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: binaryPath)
                    proc.arguments = ["check", "--disable-color", "-c", "stdin"]
                    let input = Pipe()
                    let errors = Pipe()
                    proc.standardInput = input
                    proc.standardOutput = FileHandle.nullDevice
                    proc.standardError = errors

                    guard processBox.set(proc) else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    defer {
                        processBox.clear()
                        if proc.isRunning { proc.terminate() }
                    }

                    do {
                        try proc.run()
                        let writeGroup = DispatchGroup()
                        writeGroup.enter()
                        DispatchQueue.global(qos: .userInitiated).async {
                            defer {
                                try? input.fileHandleForWriting.close()
                                writeGroup.leave()
                            }
                            try? input.fileHandleForWriting.write(contentsOf: data)
                        }
                        let output = errors.fileHandleForReading.readDataToEndOfFile()
                        writeGroup.wait()
                        proc.waitUntilExit()
                        if Task.isCancelled {
                            continuation.resume(throwing: CancellationError())
                            return
                        }
                        guard proc.terminationStatus == 0 else {
                            let detail = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                            continuation.resume(throwing: SingBoxConfigError.invalidNodeConfiguration(detail.nonEmpty ?? L10n.tr("代理配置校验失败")))
                            return
                        }
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            processBox.cancel()
        }
    }

    public func start(
        binaryPath: String,
        configURL: URL,
        mixedPort: Int,
        clashAPIPort: Int,
        clashAPISecret: String
    ) async throws -> ClashAPIClient {
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw SingBoxProcessError.binaryNotFound(binaryPath)
        }

        await stopAsync()

        guard Self.isPortAvailable(mixedPort) else {
            throw SingBoxProcessError.portInUse(mixedPort)
        }

        return try await launch(binaryPath: binaryPath, config: configURL.path, input: nil,
                                clashAPIPort: clashAPIPort, clashAPISecret: clashAPISecret)
    }

    /// A separate outbound-only core. No system proxy, TUN, shared cache or config file.
    public func startProbe(
        binaryPath: String,
        nodes: [ProxyNode],
        latencyTestURL: String = AppSettings.defaultLatencyTestURL,
        dnsProxyPort: Int? = nil
    ) async throws -> ClashAPIClient {
        let port = Self.findAvailablePort(preferred: Int.random(in: 20000...48000))
        let secret = UUID().uuidString
        let data = try SingBoxConfigBuilder.buildProbeJSONData(
            nodes: nodes,
            latencyTestURL: latencyTestURL,
            dnsProxyPort: dnsProxyPort,
            clashAPIPort: port,
            clashAPISecret: secret
        )
        return try await launch(binaryPath: binaryPath, config: "stdin", input: data,
                                clashAPIPort: port, clashAPISecret: secret)
    }

    private func launch(binaryPath: String, config: String, input: Data?,
                        clashAPIPort: Int, clashAPISecret: String) async throws -> ClashAPIClient {
        try Task.checkCancellation()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["run", "--disable-color", "-c", config]
        let stdin = input.map { _ in Pipe() }
        if let stdin { proc.standardInput = stdin }

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                self?.flushLogBuffer()
                return
            }
            self?.ingestLogData(data)
        }

        proc.terminationHandler = { [weak self] terminated in
            pipe.fileHandleForReading.readabilityHandler = nil
            guard let self else { return }
            self.flushLogBuffer()
            let unexpectedCallback: (@Sendable (Int32) -> Void)? = self.lock.withLock {
                if self.process === terminated {
                    self.process = nil
                    self.outputPipe = nil
                    return self._onUnexpectedExit
                }
                return nil
            }
            unexpectedCallback?(terminated.terminationStatus)
        }

        lock.withLock {
            self.process = proc
            self.outputPipe = pipe
            self.logByteBuffer.removeAll(keepingCapacity: false)
        }

        do {
            try proc.run()
            if let input, let stdin {
                defer { try? stdin.fileHandleForWriting.close() }
                try stdin.fileHandleForWriting.write(contentsOf: input)
            }
        } catch {
            await stopAsync()
            throw error
        }

        return try await waitForStart(clashAPIPort: clashAPIPort, clashAPISecret: clashAPISecret, process: proc)
    }

    package func startTun(config: Data, mixedPort: Int, clashAPIPort: Int, clashAPISecret: String) async throws -> ClashAPIClient {
        await stopAsync()
        try Task.checkCancellation()
        guard Self.isPortAvailable(mixedPort) else { throw SingBoxProcessError.portInUse(mixedPort) }
        guard let helper = ProxyHelperClient() else {
            throw SingBoxProcessError.authorizationFailed(L10n.tr("无法验证辅助服务的签名"))
        }
        let pipe = Pipe()
        lock.withLock {
            tunHelper = helper
            outputPipe = pipe
            logByteBuffer.removeAll(keepingCapacity: false)
        }
        // Only sing-box keeps the write end after startup. EOF also reports a
        // crash without polling a user-editable PID file.
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if !data.isEmpty {
                self.ingestLogData(data)
                return
            }
            handle.readabilityHandler = nil
            self.flushLogBuffer()
            let callback = self.lock.withLock { () -> (@Sendable (Int32) -> Void)? in
                guard self.outputPipe?.fileHandleForReading === handle else { return nil }
                self.outputPipe = nil
                self.tunHelper = nil
                return self._onUnexpectedExit
            }
            callback?(1)
        }
        let started = helper.startTun(config: config, output: pipe.fileHandleForWriting)
        try? pipe.fileHandleForWriting.close()
        guard started else {
            await stopAsync()
            throw SingBoxProcessError.authorizationFailed(L10n.tr("辅助服务未能启动 TUN，请检查后台运行权限"))
        }
        return try await waitForStart(clashAPIPort: clashAPIPort, clashAPISecret: clashAPISecret, process: nil)
    }

    private func waitForStart(clashAPIPort: Int, clashAPISecret: String, process: Process?) async throws -> ClashAPIClient {
        let api = ClashAPIClient(port: clashAPIPort, secret: clashAPISecret)
        do {
            for _ in 0..<(process == nil ? 45 : 35) {
                try Task.checkCancellation()
                if !(process?.isRunning ?? isRunning) {
                    let tail = recentLogs().suffix(4).joined(separator: " | ")
                    throw SingBoxProcessError.processExited(process?.terminationStatus ?? 1, tail.isEmpty ? L10n.tr("请检查节点配置") : tail)
                }
                if await api.healthCheck() {
                    return api
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        } catch {
            await stopAsync()
            throw error
        }

        await stopAsync()
        let tail = recentLogs().suffix(4).joined(separator: " | ")
        throw SingBoxProcessError.startTimeout(tail.isEmpty ? L10n.tr("Clash API 未响应") : tail)
    }

    /// Custom binaries and development builds require explicit approval on each launch.
    public func startElevated(
        binaryPath: String,
        configURL: URL,
        mixedPort: Int,
        clashAPIPort: Int,
        clashAPISecret: String,
        workingDirectory: URL
    ) async throws -> ClashAPIClient {
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw SingBoxProcessError.binaryNotFound(binaryPath)
        }

        await stopAsync()

        guard Self.isPortAvailable(mixedPort) else {
            throw SingBoxProcessError.portInUse(mixedPort)
        }

        let fm = FileManager.default
        try fm.createDirectory(at: workingDirectory, withIntermediateDirectories: true)

        let lockURL = workingDirectory.appendingPathComponent("tun-session.lock")
        let pidURL = workingDirectory.appendingPathComponent("tun-singbox.pid")
        let logURL = workingDirectory.appendingPathComponent("tun-core.log")
        let scriptURL = workingDirectory.appendingPathComponent("tun-supervisor.sh")

        // Prepare user-owned control & log files before elevation
        try? fm.removeItem(at: pidURL)
        try Data("active\n".utf8).write(to: lockURL, options: .atomic)
        try Data().write(to: logURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: logURL.path)

        let parentPID = ProcessInfo.processInfo.processIdentifier
        let scriptContent = """
        #!/bin/sh
        BINARY=\(Self.shellQuote(binaryPath))
        CONFIG=\(Self.shellQuote(configURL.path))
        LOCK_FILE=\(Self.shellQuote(lockURL.path))
        PID_FILE=\(Self.shellQuote(pidURL.path))
        LOG_FILE=\(Self.shellQuote(logURL.path))
        PARENT_PID=\(parentPID)

        "$BINARY" run --disable-color -c "$CONFIG" >> "$LOG_FILE" 2>&1 &
        SB_PID=$!
        echo "$SB_PID" > "$PID_FILE"
        chmod 644 "$PID_FILE" 2>/dev/null || true

        while kill -0 "$SB_PID" 2>/dev/null; do
          if [ ! -f "$LOCK_FILE" ] || ! kill -0 "$PARENT_PID" 2>/dev/null; then
            kill -TERM "$SB_PID" 2>/dev/null || true
            i=0
            while [ "$i" -lt 20 ] && kill -0 "$SB_PID" 2>/dev/null; do
              sleep 0.15
              i=$((i + 1))
            done
            kill -KILL "$SB_PID" 2>/dev/null || true
            break
          fi
          sleep 0.25
        done

        rm -f "$PID_FILE"
        """
        try Data(scriptContent.utf8).write(to: scriptURL, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        // Trigger standard macOS administrator authorization dialog (Touch ID / password)
        let shellCmd = "\(Self.shellQuote(scriptURL.path)) </dev/null >/dev/null 2>&1 &"
        let authPrompt = L10n.tr(
            "Tizi 需要管理员权限以创建 TUN 虚拟网卡，接管终端及全局网络流量。",
            "Tizi needs administrator privileges to create a TUN interface and route terminal and system traffic."
        )
        do {
            try await Self.runAsAdministrator(shellCmd, prompt: authPrompt)
        } catch {
            try? fm.removeItem(at: lockURL)
            throw error
        }

        lock.withLock {
            self.elevatedLockURL = lockURL
            self.elevatedPidURL = pidURL
            self.elevatedLogURL = logURL
        }

        let api = ClashAPIClient(port: clashAPIPort, secret: clashAPISecret)
        var logOffset: UInt64 = 0

        do {
            for tick in 0..<45 {
                try Task.checkCancellation()
                logOffset = readNewLogBytes(from: logURL, offset: logOffset)
                if await api.healthCheck() {
                    startElevatedMonitor(pidURL: pidURL, logURL: logURL, initialOffset: logOffset)
                    return api
                }
                if tick > 5, let pid = Self.readPidFile(pidURL), !Self.isProcessAlive(pid: pid) {
                    logOffset = readNewLogBytes(from: logURL, offset: logOffset)
                    await stopAsync()
                    let tail = recentLogs().suffix(4).joined(separator: " | ")
                    throw SingBoxProcessError.processExited(1, tail.isEmpty ? L10n.tr("TUN 内核启动失败") : tail)
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        } catch {
            _ = readNewLogBytes(from: logURL, offset: logOffset)
            await stopAsync()
            throw error
        }

        _ = readNewLogBytes(from: logURL, offset: logOffset)
        await stopAsync()
        let tail = recentLogs().suffix(4).joined(separator: " | ")
        throw SingBoxProcessError.startTimeout(tail.isEmpty ? L10n.tr("TUN 虚拟网卡或 Clash API 未响应") : tail)
    }

    public func stopAsync() async {
        await Task.detached(priority: .userInitiated) { self.stop() }.value
    }

    public func stop() {
        let (target, helper, lockURL, pidURL, monTask) = lock.withLock {
            let p = process
            process = nil
            let helper = tunHelper
            tunHelper = nil
            outputPipe?.fileHandleForReading.readabilityHandler = nil
            outputPipe = nil
            let l = elevatedLockURL
            let pid = elevatedPidURL
            let m = elevatedMonitorTask
            elevatedLockURL = nil
            elevatedPidURL = nil
            elevatedLogURL = nil
            elevatedMonitorTask = nil
            return (p, helper, l, pid, m)
        }

        helper?.stopTun()
        monTask?.cancel()

        // 1. Stop elevated TUN sing-box via lock-file removal (watchdog cleanly SIGTERMs root sing-box)
        if let lockURL {
            let knownPid = pidURL.flatMap { Self.readPidFile($0) }
            try? FileManager.default.removeItem(at: lockURL)

            let deadline = Date().addingTimeInterval(2.5)
            while Date() < deadline {
                let aliveByPid = knownPid.map { Self.isProcessAlive(pid: $0) } ?? false
                let pidFileStillThere = pidURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                if !aliveByPid && !pidFileStillThere {
                    break
                }
                Thread.sleep(forTimeInterval: 0.06)
            }
        }

        // 2. Stop standard non-elevated sing-box child process
        if let target { Self.terminate(target) }
    }

    package static func terminate(_ target: Process) {
        guard target.isRunning else { return }
        target.terminate()

        let deadline = Date().addingTimeInterval(1.2)
        while target.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if target.isRunning {
            kill(target.processIdentifier, SIGKILL)
        }
    }

    private func startElevatedMonitor(pidURL: URL, logURL: URL, initialOffset: UInt64) {
        let task = Task { [weak self] in
            var offset = initialOffset
            while !Task.isCancelled {
                guard let self else { break }
                offset = self.readNewLogBytes(from: logURL, offset: offset)

                let stillExpected = self.lock.withLock { self.elevatedPidURL == pidURL }
                if !stillExpected { break }

                if let pid = Self.readPidFile(pidURL) {
                    if !Self.isProcessAlive(pid: pid) {
                        let cb = self.lock.withLock { () -> (@Sendable (Int32) -> Void)? in
                            self.elevatedLockURL = nil
                            self.elevatedPidURL = nil
                            self.elevatedLogURL = nil
                            self.elevatedMonitorTask = nil
                            return self._onUnexpectedExit
                        }
                        cb?(1)
                        break
                    }
                } else if !FileManager.default.fileExists(atPath: pidURL.path) {
                    let cb = self.lock.withLock { () -> (@Sendable (Int32) -> Void)? in
                        self.elevatedLockURL = nil
                        self.elevatedPidURL = nil
                        self.elevatedLogURL = nil
                        self.elevatedMonitorTask = nil
                        return self._onUnexpectedExit
                    }
                    cb?(1)
                    break
                }

                try? await Task.sleep(nanoseconds: 350_000_000)
            }
        }
        lock.withLock {
            elevatedMonitorTask = task
        }
    }

    private func readNewLogBytes(from url: URL, offset: UInt64) -> UInt64 {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return offset }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: offset)
            let data = handle.readDataToEndOfFile()
            guard !data.isEmpty else { return offset }
            ingestLogData(data)
            return offset + UInt64(data.count)
        } catch {
            return offset
        }
    }

    static func runAsAdministrator(_ command: String, prompt: String) async throws {
        let source = """
        on run argv
            do shell script (item 1 of argv) with administrator privileges with prompt (item 2 of argv)
        end run
        """
        let (status, stderr): (Int32, String) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", source, command, prompt]
                let errPipe = Pipe()
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = errPipe
                do {
                    try proc.run()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    let errStr = String(decoding: errData, as: UTF8.self)
                    continuation.resume(returning: (proc.terminationStatus, errStr))
                } catch {
                    continuation.resume(returning: (-1, error.localizedDescription))
                }
            }
        }
        guard status != 0 else { return }
        if stderr.contains("-128") || stderr.localizedCaseInsensitiveContains("user canceled") || stderr.contains("已取消") {
            throw SingBoxProcessError.authorizationCancelled
        }
        throw SingBoxProcessError.authorizationFailed(stderr.nonEmpty ?? L10n.tr("授权失败"))
    }

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func readPidFile(_ url: URL) -> pid_t? {
        guard let str = try? String(contentsOf: url, encoding: .utf8),
              let raw = Int32(str.trimmingCharacters(in: .whitespacesAndNewlines)),
              raw > 0
        else { return nil }
        return pid_t(raw)
    }

    private static func isProcessAlive(pid: pid_t) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    private func ingestLogData(_ data: Data) {
        let completeChunk: Data? = lock.withLock {
            logByteBuffer.append(data)
            guard let lastNewline = logByteBuffer.lastIndex(of: 0x0A) else { return nil }
            let splitEnd = logByteBuffer.index(after: lastNewline)
            let chunk = Data(logByteBuffer[..<splitEnd])
            logByteBuffer.removeSubrange(..<splitEnd)
            return chunk
        }
        guard let completeChunk else { return }
        ingestLogChunk(String(decoding: completeChunk, as: UTF8.self))
    }

    private func flushLogBuffer() {
        let remainder: Data? = lock.withLock {
            guard !logByteBuffer.isEmpty else { return nil }
            let chunk = logByteBuffer
            logByteBuffer.removeAll(keepingCapacity: false)
            return chunk
        }
        guard let remainder else { return }
        ingestLogChunk(String(decoding: remainder, as: UTF8.self))
    }

    private func ingestLogChunk(_ chunk: String) {
        let lines = chunk
            .components(separatedBy: .newlines)
            .map { Self.stripANSI($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }

        let (lineCallback, batchCallback): ((@Sendable (String) -> Void)?, (@Sendable ([String]) -> Void)?) = lock.withLock {
            logLines.append(contentsOf: lines)
            if logLines.count > maxLogLines {
                logLines.removeFirst(logLines.count - maxLogLines)
            }
            return (_onLogLine, _onLogLines)
        }

        batchCallback?(lines)
        if let lineCallback {
            for line in lines {
                lineCallback(line)
            }
        }
    }

    static func stripANSI(_ text: String) -> String {
        guard text.contains("\u{1B}") else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return ansiRegex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }
}
