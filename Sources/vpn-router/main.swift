import Darwin
import Foundation
import GozarCore
import Network
import Security
import SystemConfiguration

private struct Options {
    static let defaultHTTPProxyPort: UInt16 = 1082

    let store: ConfigStore
    let listen: UInt16
    let upstream: UInt16
    let control: UInt16
    let httpProxy: UInt16?
    let relay: SocksWire.Destination
    let runProbes: Bool

    init(_ args: [String]) throws {
        var values: [String: String] = [:]
        var probes = true
        var arguments = args.makeIterator()
        while let argument = arguments.next() {
            if argument == "--no-probes" {
                probes = false
                continue
            }
            guard ["--state", "--listen-port", "--upstream-port", "--control-port", "--http-port"].contains(argument),
                  values[argument] == nil, let value = arguments.next(),
                  !value.isEmpty, !value.hasPrefix("--") else {
                throw ConfigError("Usage: vpn-router [--state DIR] [--listen-port N] [--upstream-port N] [--control-port N] [--http-port N] [--no-probes]")
            }
            values[argument] = value
        }
        let paths = values["--state"].map { StatePaths(stateDir: URL(fileURLWithPath: $0, isDirectory: true)) }
            ?? StatePaths.resolve()
        store = ConfigStore(paths: paths)
        let file = try store.loadConnection()
        func parsePort(_ name: String, _ raw: String) throws -> UInt16 {
            guard let number = UInt16(raw), number >= 1024 else {
                throw ConfigError("\(name) must be between 1024 and 65535")
            }
            return number
        }
        func port(_ name: String, _ fallback: Int) throws -> UInt16 {
            guard let value = values[name] else { return UInt16(fallback) }
            return try parsePort(name, value)
        }
        listen = try port("--listen-port", file.localSocksPort)
        upstream = try port("--upstream-port", file.router.upstreamPort)
        control = try port("--control-port", file.router.controlPort)
        let explicitHTTPPort = try values["--http-port"].map { try parsePort("--http-port", $0) }
        let basePorts = [listen, upstream, control]
        guard Set(basePorts).count == 3 else {
            throw ConfigError("Listen, upstream, and control ports must be distinct")
        }
        if let explicitHTTPPort {
            guard !basePorts.contains(explicitHTTPPort) else {
                throw ConfigError("HTTP proxy port must be distinct from listen, upstream, and control ports")
            }
            httpProxy = explicitHTTPPort
        } else if values["--listen-port"] == nil && !basePorts.contains(Self.defaultHTTPProxyPort) {
            httpProxy = Self.defaultHTTPProxyPort
        } else {
            httpProxy = nil
        }
        relay = SocksWire.Destination(host: file.relayHost, port: UInt16(file.relayPort))
        runProbes = probes
    }
}

private final class Router {
    private let queue = DispatchQueue(label: "ir.mrbadri.gozar.router.listeners")
    private let ciscoQueue = DispatchQueue(label: "ir.mrbadri.gozar.router.cisco")
    private let options: Options
    private let log: RouterLog
    private let token: String
    private let state: RouterState
    private let control: ControlServer
    private let sockets: NWListener
    private let http: NWListener
    private let httpProxy: NWListener?
    private let guardedProxy: NWListener
    private let previousGuardedPort: UInt16?
    private var expectedListenerCount = 3
    private var ready = Set<ObjectIdentifier>()
    private var published = false
    private var timers: [DispatchSourceTimer] = []
    private var signals: [DispatchSourceSignal] = []

    init(options: Options) throws {
        self.options = options
        log = RouterLog(path: options.store.paths.routerLog)
        token = try Self.makeToken()
        state = try RouterState(store: options.store, log: log, listenPort: options.listen, upstreamPort: options.upstream)
        control = ControlServer(state: state, token: token)
        sockets = try loopbackListener(port: options.listen)
        http = try loopbackListener(port: options.control)
        httpProxy = try options.httpProxy.map { try loopbackListener(port: $0) }
        // A fresh `:0` port on every restart silently breaks every running
        // Claude session (its HTTPS_PROXY keeps the old port). Reuse the last
        // published port when it is still usable; otherwise bind a new one.
        let reserved = [options.listen, options.upstream, options.control] + (options.httpProxy.map { [$0] } ?? [])
        let previous = Self.persistedGuardedPort(options.store.paths)
        let guardedPort = previous.flatMap { reserved.contains($0) || !Self.portIsFree($0) ? nil : $0 } ?? 0
        previousGuardedPort = previous
        guardedProxy = try loopbackListener(port: guardedPort)
        expectedListenerCount = 3 + (httpProxy != nil ? 1 : 0)
    }

    func run() -> Never {
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler { [self] in stop(0) }
            signals.append(source)
            source.resume()
        }
        sockets.newConnectionHandler = { [self] connection in
            guard published else { connection.cancel(); return }
            SocksSession(client: connection, state: state, upstreamPort: options.upstream).start()
        }
        http.newConnectionHandler = { [self] connection in
            guard published else { connection.cancel(); return }
            control.accept(connection)
        }
        httpProxy?.newConnectionHandler = { [self] connection in
            guard published else { connection.cancel(); return }
            SocksSession(
                client: connection, state: state, upstreamPort: options.upstream,
                httpConnect: true, requiresProtection: false
            ).start()
        }
        guardedProxy.newConnectionHandler = { [self] connection in
            guard published else { connection.cancel(); return }
            SocksSession(client: connection, state: state, upstreamPort: options.upstream, httpConnect: true).start()
        }
        start(sockets, port: options.listen)
        start(http, port: options.control)
        if let httpProxy, let httpProxyPort = options.httpProxy {
            start(httpProxy, port: httpProxyPort)
        }
        start(guardedProxy, port: 0)
        dispatchMain()
    }

    private func start(_ listener: NWListener, port: UInt16) {
        listener.stateUpdateHandler = { [self] status in
            switch status {
            case .ready:
                ready.insert(ObjectIdentifier(listener))
                if ready.count == expectedListenerCount, !published {
                    do { try publish() }
                    catch { stop(1, error.localizedDescription) }
                }
            case .waiting(let error), .failed(let error):
                stop(1, "Cannot listen on 127.0.0.1:\(port): \(error)")
            default: break
            }
        }
        listener.start(queue: queue)
    }

    private func publish() throws {
        guard let guardedProxyPort = guardedProxy.port?.rawValue,
              guardedProxyPort != 0, guardedProxyPort != options.upstream else {
            throw ConfigError("Could not allocate a separate guarded proxy port")
        }
        timers.append(options.store.watch { [state] in state.queue.async { state.reload() } })
        state.queue.sync {
            state.reload()
            state.onEvent = { [weak control] in control?.emit($0) }
        }
        try Self.writeToken(token, to: options.store.paths.routerToken)
        if previousGuardedPort != guardedProxyPort {
            try? Data(String(guardedProxyPort).utf8).write(to: options.store.paths.guardedPort, options: .atomic)
        }
        let info = RouterInfo(controlPort: Int(options.control), pid: Int(getpid()), startedAt: state.startedAt,
                              guardedProxyPort: Int(guardedProxyPort))
        try ControlAPI.makeEncoder().encode(info).write(to: options.store.paths.routerInfo, options: .atomic)
        published = true
        state.queue.sync { log.started(at: state.startedAt) }
        schedule(on: state.queue, in: 1, every: 1) { [state] in state.tick() }
        schedule(on: state.queue, in: 15, every: 15) { [control] in control.ping() }
        schedule(on: ciscoQueue, in: 0, every: 3) { [state] in
            let up = Self.ciscoIsUp()
            state.queue.async { state.setCisco(up) }
        }
        if options.runProbes {
            let probes = state.queue.sync {
                RouterProbes(state: state, relay: options.relay, upstreamPort: options.upstream)
            }
            schedule(on: state.queue, in: 0, every: 10) { probes.sample() }
        }
    }

    private func schedule(on queue: DispatchQueue, in delay: Int, every interval: Int, action: @escaping () -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(delay), repeating: .seconds(interval))
        timer.setEventHandler(handler: action)
        timers.append(timer)
        timer.resume()
    }

    private func stop(_ code: Int32, _ error: String? = nil) -> Never {
        if published { try? FileManager.default.removeItem(at: options.store.paths.routerInfo) }
        if let error { writeError(error) }
        exit(code)
    }

    private static let dynamicStore: SCDynamicStore? = SCDynamicStoreCreate(nil, "ir.mrbadri.gozar.router" as CFString, nil, nil)

    private static func ciscoIsUp() -> Bool {
        guard let store = dynamicStore else { return false }
        let key = "State:/Network/Service/com.cisco.anyconnect/Proxies" as CFString
        return SCDynamicStoreCopyValue(store, key) != nil
    }

    private static func makeToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        guard status == errSecSuccess else { throw ConfigError("Could not generate router token") }
        return bytes.map { String(format: "%02x", Int($0)) }.joined()
    }

    private static func writeToken(_ token: String, to path: URL) throws {
        // Rename a private file so the token is never published with default permissions.
        var template = (path.path + ".XXXXXX").utf8CString
        let descriptor = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard descriptor >= 0 else { throw ConfigError("Could not create router.token") }
        let temporaryPath = template.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { unlink(temporaryPath) }
        guard fchmod(descriptor, 0o600) == 0 else { throw ConfigError("Could not secure router.token") }
        try file.write(contentsOf: Data((token + "\n").utf8))
        try file.close()
        guard rename(temporaryPath, path.path) == 0 else { throw ConfigError("Could not publish router.token") }
    }

    private static func persistedGuardedPort(_ paths: StatePaths) -> UInt16? {
        guard let text = try? String(contentsOf: paths.guardedPort, encoding: .utf8),
              let port = UInt16(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              port >= 1024 else { return nil }
        return port
    }

    private static func portIsFree(_ port: UInt16) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var reuse: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bound == 0
    }
}

private func writeError(_ error: String) {
    let line = "vpn-router: \(error)"
    RouterLog.logger.error("\(line, privacy: .private)")
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

do {
    try Router(options: Options(Array(CommandLine.arguments.dropFirst()))).run()
} catch {
    writeError(error.localizedDescription)
    exit(1)
}
