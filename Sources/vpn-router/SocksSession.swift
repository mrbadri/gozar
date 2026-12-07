import Foundation
import GozarCore
import Network
import os

final class SocksSession {
    private enum Phase { case greeting, dialing, replying, rejecting, splicing, done }

    private static let queuePool: [DispatchQueue] = (0..<8).map {
        DispatchQueue(label: "ir.mrbadri.gozar.router.connection.\($0)")
    }
    private static let nextQueueIndex = OSAllocatedUnfairLock(initialState: 0)

    private static func assignQueue() -> DispatchQueue {
        let idx = nextQueueIndex.withLock { i -> Int in
            let current = i
            i = (i &+ 1) % queuePool.count
            return current
        }
        return queuePool[idx]
    }

    private let client: NWConnection
    private let queue = SocksSession.assignQueue()
    private let state: RouterState
    private let upstreamPort: UInt16
    private let acceptedAt = Date()
    private let acceptedTime = DispatchTime.now()
    private let traffic = TrafficCounter()
    private var outbound: NWConnection?
    private var deadline: DispatchSourceTimer?
    private var phase = Phase.greeting
    private var version = SocksWire.Version.five
    private let httpConnect: Bool
    private let requiresProtection: Bool
    private var pendingUpload = Data()
    private var stat: ConnStat?
    private var dialGuarded = false
    private var dialFallback = false
    private var dialSession: ProtectionMonitor.Session?
    private var skipFinishRecord = false
    private var upstreamReady = false
    private var completedDirections = 0

    init(
        client: NWConnection, state: RouterState, upstreamPort: UInt16,
        httpConnect: Bool = false, requiresProtection: Bool? = nil
    ) {
        self.client = client
        self.state = state
        self.upstreamPort = upstreamPort
        self.httpConnect = httpConnect
        self.requiresProtection = requiresProtection ?? httpConnect
    }

    func start() {
        // The client handler owns the session until finish() breaks the cycle.
        client.stateUpdateHandler = { [self] status in
            switch status {
            case .ready: readVersion()
            case .failed(let error): connectionFailed(error, side: "Client")
            case .cancelled: finish("Client connection cancelled")
            default: break
            }
        }
        queue.async { [self] in
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: acceptedTime + .seconds(30))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                if phase == .dialing {
                    // Give the timeout reply a short, bounded write deadline as well.
                    deadline?.schedule(deadline: .now() + .seconds(1))
                    failDial(TransportFailure(message: "Connection timed out"))
                } else {
                    finish("Handshake timed out")
                }
            }
            deadline = timer
            timer.resume()
            client.start(queue: queue)
        }
    }

    private func readVersion() {
        if httpConnect { readConnectHead(Data()); return }
        client.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] bytes, _, _, error in
            guard let self, phase == .greeting else { return }
            if let error { finish(error.localizedDescription); return }
            switch bytes?.first {
            case 5: readGreeting()
            case 4:
                version = .four
                readRequest(prefix: [4])
            case .some: rejectGreeting()
            case nil: finish(nil)
            }
        }
    }

    private func readConnectHead(_ prefix: Data) {
        if let end = prefix.range(of: RouterHTTPRequest.terminator)?.upperBound {
            guard end <= RouterHTTPRequest.maxHeadBytes,
                  let destination = RouterHTTPRequest.connectDestination(Data(prefix[..<end])) else {
                sendFailure(code: 1, error: "Invalid HTTP CONNECT", httpStatus: "400 Bad Request")
                return
            }
            pendingUpload = Data(prefix[end...])
            dial(destination)
            return
        }
        guard prefix.count < RouterHTTPRequest.maxHeadBytes else {
            sendFailure(code: 1, error: "HTTP CONNECT headers too large", httpStatus: "431 Request Header Fields Too Large")
            return
        }
        client.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, _, error in
            guard let self, phase == .greeting else { return }
            guard error == nil, let data, !data.isEmpty else { finish("Incomplete HTTP CONNECT"); return }
            readConnectHead(prefix + data)
        }
    }

    private func readGreeting() {
        readFrame(client, prefix: [5], parse: SocksWire.greeting) { [weak self] result in
            guard let self, phase == .greeting else { return }
            switch result {
            case .success(.value):
                client.send(content: Data([5, 0]), completion: .contentProcessed { [weak self] error in
                    guard let self, phase == .greeting else { return }
                    if let error { finish(error.localizedDescription); return }
                    readRequest()
                })
            case .success(.reject): rejectGreeting()
            case .failure(let error): finish(error.localizedDescription)
            case .success(.need): preconditionFailure("Incomplete SOCKS greeting")
            }
        }
    }

    private func rejectGreeting() {
        phase = .rejecting
        client.send(content: Data([5, 0xff]), completion: .contentProcessed { [weak self] _ in self?.finish(nil) })
    }

    private func readRequest(prefix: [UInt8] = []) {
        let parser = version == .four ? SocksWire.request4 : SocksWire.request
        readFrame(client, prefix: prefix, parse: parser) { [weak self] result in
            guard let self, phase == .greeting else { return }
            switch result {
            case .success(.value(let destination)): dial(destination)
            case .success(.reject(let code)): sendFailure(code: code, error: "SOCKS request rejected")
            case .failure(let error): finish(error.localizedDescription)
            case .success(.need): preconditionFailure("Incomplete SOCKS request")
            }
        }
    }

    private func dial(_ destination: SocksWire.Destination) {
        phase = .dialing
        let ticket = state.queue.sync {
            state.register(destination, at: acceptedAt, traffic: traffic, requiresProtection: requiresProtection) { [weak self] in
                guard let self else { return }
                self.queue.async { [weak self] in
                    guard let self, self.phase == .replying || self.phase == .splicing else { return }
                    self.finish("Blocked by kill switch")
                }
            }
        }
        let entry = ticket.stat
        stat = entry
        dialGuarded = ticket.guarded
        dialFallback = ticket.wasGuardedDisconnectFallback
        dialSession = ticket.session
        if let cached = ticket.cachedFailure {
            skipFinishRecord = true
            sendFailure(code: cached.reply, error: cached.error)
            return
        }
        guard ticket.allowed else { sendFailure(code: 2, error: "Blocked by kill switch"); return }
        if entry.route == .direct {
            deadline?.schedule(deadline: acceptedTime + .seconds(10))
        }
        let vpn = entry.route == .vpn
        let endpoint = vpn ? SocksWire.Destination(host: "127.0.0.1", port: upstreamPort) : destination
        let remote = makeConnection(endpoint)
        outbound = remote
        remote.stateUpdateHandler = { [weak self, weak remote] status in
            guard let self, let remote else { return }
            switch status {
            case .ready:
                guard phase == .dialing else { return }
                guard state.canForwardFast(
                    id: entry.id, guarded: dialGuarded, route: entry.route,
                    wasGuardedDisconnectFallback: dialFallback, session: dialSession
                ) else {
                    sendFailure(code: 2, error: "Blocked by kill switch")
                    return
                }
                if vpn {
                    upstreamReady = true
                    state.queue.async { [state] in state.setUpstream(true) }
                    connectThroughSocks(remote, to: destination) { [weak self] error in
                        guard let self, phase == .dialing else { return }
                        if let error { failDial(error) }
                        else { connected(id: entry.id) }
                    }
                } else {
                    connected(id: entry.id)
                }
            case .failed(let error):
                if phase == .dialing { failDial(error) }
                else if phase == .replying || phase == .splicing { connectionFailed(error, side: "Outbound") }
            case .waiting(let error):
                // Once connected, let the active TCP I/O report whether a path change breaks the stream.
                if phase == .dialing { failDial(error) }
            case .cancelled:
                if phase == .dialing { failDial(TransportFailure(message: "Outbound connection cancelled")) }
                else if phase == .replying || phase == .splicing { finish("Outbound connection cancelled") }
            default: break
            }
        }
        remote.start(queue: queue)
    }

    private func connectionFailed(_ error: NWError, side: String) {
        let detail = "\(side) connection: \(error)"
        if phase == .splicing, error == .posix(.ENETDOWN) {
            // Network.framework can report ENETDOWN before delivering the final TCP EOF callbacks.
            queue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in self?.finish(detail) }
        } else {
            finish(detail)
        }
    }

    private func failDial(_ error: Error) {
        guard phase == .dialing, let stat else { return }
        if stat.route == .vpn, !upstreamReady {
            state.queue.async { [state] in state.setUpstream(false) }
        }
        let reply = connectionReply(for: error)
        let code = stat.route == .vpn && reply != 5 ? 1 : reply
        let message = error.localizedDescription
        if stat.route == .direct {
            state.queue.async { [state] in
                state.recordDirectFailure(host: stat.host, port: stat.port, reply: code, error: message)
            }
        }
        sendFailure(code: code, error: message)
    }

    private func sendFailure(code: UInt8, error: String, httpStatus: String? = nil) {
        phase = .rejecting
        outbound?.stateUpdateHandler = nil
        outbound?.cancel()
        let status = httpStatus ?? (code == 2 ? "403 Forbidden" : "502 Bad Gateway")
        let reply = httpConnect ? Data("HTTP/1.1 \(status)\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8) : SocksWire.reply(version, code: code)
        client.send(content: reply, completion: .contentProcessed { [weak self] _ in
            self?.finish(error)
        })
    }

    private func connected(id: Int) {
        guard let stat, state.canForwardFast(
            id: id, guarded: dialGuarded, route: stat.route,
            wasGuardedDisconnectFallback: dialFallback, session: dialSession
        ) else {
            sendFailure(code: 2, error: "Blocked by kill switch")
            return
        }
        phase = .replying
        let ms = elapsedMilliseconds(since: acceptedTime)
        state.queue.async { [state] in state.opened(id: id, connectMs: ms) }
        let reply = httpConnect ? Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8) : SocksWire.reply(version, code: 0)
        client.send(content: reply, completion: .contentProcessed { [weak self] error in
            guard let self, phase == .replying, let outbound else { return }
            if let error { finish(error.localizedDescription); return }
            phase = .splicing
            deadline?.cancel()
            deadline = nil
            if pendingUpload.isEmpty {
                splice(from: client, to: outbound, upload: true)
            } else {
                let buffered = pendingUpload
                pendingUpload = Data()
                forward(buffered, eof: false, from: client, to: outbound, upload: true)
            }
            splice(from: outbound, to: client, upload: false)
        })
    }

    private func splice(from source: NWConnection, to destination: NWConnection, upload: Bool) {
        let direction = upload ? "upload" : "download"
        source.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, eof, error in
            guard let self, phase == .splicing else { return }
            if let error { finish("Could not read \(direction): \(error)"); return }
            forward(data, eof: eof, from: source, to: destination, upload: upload)
        }
    }

    private func forward(_ data: Data?, eof: Bool, from source: NWConnection, to destination: NWConnection, upload: Bool) {
        guard let stat, state.canForwardFast(
            id: stat.id, guarded: dialGuarded, route: stat.route,
            wasGuardedDisconnectFallback: dialFallback, session: dialSession
        ) else {
            finish("Blocked by kill switch")
            return
        }
        let bytes = data?.count ?? 0
        if bytes == 0, !eof { splice(from: source, to: destination, upload: upload); return }
        destination.send(
            content: data, contentContext: eof ? .finalMessage : .defaultMessage, isComplete: true,
            completion: .contentProcessed { [weak self] error in
                guard let self, phase == .splicing else { return }
                if let error { finish("Could not write \(upload ? "upload" : "download"): \(error)"); return }
                traffic.add(bytes, upload: upload)
                if eof {
                    completedDirections += 1
                    if completedDirections == 2 { finish(nil) }
                } else {
                    splice(from: source, to: destination, upload: upload)
                }
            }
        )
    }

    private func finish(_ error: String?) {
        guard phase != .done else { return }
        phase = .done
        deadline?.cancel()
        deadline = nil
        client.stateUpdateHandler = nil
        outbound?.stateUpdateHandler = nil
        client.cancel()
        outbound?.cancel()
        if !skipFinishRecord, let id = stat?.id { state.queue.async { [state] in state.finished(id: id, error: error) } }
    }
}
