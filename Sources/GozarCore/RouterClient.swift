import Darwin
import Foundation
import os

public struct RouterClient: Sendable {
    private let paths: StatePaths
    private let session: URLSession
    private let credentials = CredentialCache()
    private static let noRedirect = NoRedirect()

    public init(paths: StatePaths = .resolve(), session: URLSession? = nil) {
        self.paths = paths
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.connectionProxyDictionary = [:]
            self.session = URLSession(configuration: configuration)
        }
    }

    public func status() async throws -> RouterStatus {
        try await get("/v1/status")
    }

    public func connections(limit: Int = 300) async throws -> [ConnStat] {
        try await get("/v1/connections", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    public func domains(window: Int = 600) async throws -> [DomainStat] {
        try await get("/v1/domains", query: [URLQueryItem(name: "window", value: String(window))])
    }

    public func check(host: String) async throws -> RouteCheck {
        try await get("/v1/check", query: [URLQueryItem(name: "host", value: host)])
    }

    public func reload() async throws {
        var request = try request("/v1/reload")
        request.httpMethod = "POST"
        let (_, response) = try await session.data(for: request, delegate: Self.noRedirect)
        try Self.validate(response, expected: 204)
    }

    public func events() -> AsyncThrowingStream<RouterEvent, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingOldest(512)) { continuation in
            let task = Task {
                do {
                    var request = try request("/v1/events")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")

                    let chunks = AsyncThrowingStream<Data, Error>(bufferingPolicy: .bufferingOldest(128)) { chunkCont in
                        let delegate = SSEDataDelegate(continuation: chunkCont)
                        let dataTask = session.dataTask(with: request)
                        dataTask.delegate = delegate
                        chunkCont.onTermination = { _ in dataTask.cancel() }
                        dataTask.resume()
                    }

                    var parser = RouterEventParser()
                    var line: [UInt8] = []
                    var followsCR = false
                    // Empty lines delimit events, so preserve them when splitting the stream.
                    for try await chunk in chunks {
                        for byte in chunk {
                            if byte == 10, followsCR {
                                followsCR = false
                                continue
                            }
                            followsCR = byte == 13
                            guard byte == 10 || byte == 13 else {
                                line.append(byte)
                                continue
                            }
                            let event = try parser.consume(String(decoding: line, as: UTF8.self))
                            line.removeAll(keepingCapacity: true)
                            guard let event else { continue }
                            switch continuation.yield(event) {
                            case .enqueued: break
                            case .dropped: throw ClientError.slowConsumer
                            case .terminated: return
                            @unknown default: return
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func get<Value: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Value {
        let request = try request(path, query: query)
        let (data, response) = try await session.data(for: request, delegate: Self.noRedirect)
        try Self.validate(response)
        return try ControlAPI.makeDecoder().decode(Value.self, from: data)
    }

    private func request(_ path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        let (port, token) = try credentials.load(paths: paths)

        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw ClientError.badPort }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }

    private static func validate(_ response: URLResponse, expected: Int = 200) throws {
        guard let response = response as? HTTPURLResponse else { throw ClientError.invalidResponse }
        guard response.statusCode == expected else { throw ClientError.httpStatus(response.statusCode) }
    }

    private final class CredentialCache: @unchecked Sendable {
        private struct Stamp: Equatable {
            let mtimeSec: Int
            let mtimeNsec: Int
            let inode: UInt64

            init?(_ url: URL) {
                var st = Darwin.stat()
                guard stat(url.path, &st) == 0 else { return nil }
                mtimeSec = st.st_mtimespec.tv_sec
                mtimeNsec = st.st_mtimespec.tv_nsec
                inode = UInt64(st.st_ino)
            }
        }

        private struct Entry {
            var infoStamp: Stamp?
            var tokenStamp: Stamp?
            var port: Int = 0
            var token: String = ""
        }

        private let lock = OSAllocatedUnfairLock(initialState: Entry())

        func load(paths: StatePaths) throws -> (Int, String) {
            let infoStamp = Stamp(paths.routerInfo)
            let tokenStamp = Stamp(paths.routerToken)
            if let cached = lock.withLock({ state -> (Int, String)? in
                guard let infoStamp, let tokenStamp,
                      state.infoStamp == infoStamp, state.tokenStamp == tokenStamp,
                      state.port != 0, !state.token.isEmpty else { return nil }
                return (state.port, state.token)
            }) {
                return cached
            }

            let info = try ControlAPI.makeDecoder().decode(RouterInfo.self, from: Data(contentsOf: paths.routerInfo))
            guard (1024...65_535).contains(info.controlPort) else { throw ClientError.badPort }

            let token = try String(contentsOf: paths.routerToken, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            guard token.utf8.count == 64, token.utf8.allSatisfy(RouterClient.isHexDigit) else { throw ClientError.badToken }

            let latestInfo = Stamp(paths.routerInfo) ?? infoStamp
            let latestToken = Stamp(paths.routerToken) ?? tokenStamp
            lock.withLock { state in
                state.infoStamp = latestInfo
                state.tokenStamp = latestToken
                state.port = info.controlPort
                state.token = token
            }
            return (info.controlPort, token)
        }
    }

    private final class SSEDataDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let continuation: AsyncThrowingStream<Data, Error>.Continuation

        init(continuation: AsyncThrowingStream<Data, Error>.Continuation) {
            self.continuation = continuation
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            do {
                try RouterClient.validate(response)
                completionHandler(.allow)
            } catch {
                continuation.finish(throwing: error)
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            continuation.yield(data)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error {
                continuation.finish(throwing: error)
            } else {
                continuation.finish()
            }
        }
    }

    private enum ClientError: LocalizedError {
        case badPort, badToken, invalidResponse, httpStatus(Int), slowConsumer

        var errorDescription: String? {
            switch self {
            case .badPort: return "Invalid control port in router.json"
            case .badToken: return "Invalid format in router.token"
            case .invalidResponse: return "Expected an HTTP response from the router"
            case .httpStatus(let code): return "Router returned HTTP \(code)"
            case .slowConsumer: return "Router event consumer fell behind"
            }
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}

struct RouterEventParser {
    private var name = ""
    private var data: [String] = []
    private let decoder = ControlAPI.makeDecoder()

    mutating func consume(_ line: String) throws -> RouterEvent? {
        if line.isEmpty {
            defer {
                name = ""
                data.removeAll(keepingCapacity: true)
            }
            guard !data.isEmpty else { return nil }
            let payload = Data(data.joined(separator: "\n").utf8)
            switch name {
            case "open": return .open(try decoder.decode(ConnStat.self, from: payload))
            case "close": return .close(try decoder.decode(ConnStat.self, from: payload))
            case "tick": return .tick(try decoder.decode(Tick.self, from: payload))
            default: return nil
            }
        }

        let field = line.prefix { $0 != ":" }
        var value = line.dropFirst(field.count)
        if value.first == ":" { value.removeFirst() }
        if value.first == " " { value.removeFirst() }
        switch field {
        case "event": name = String(value)
        case "data": data.append(String(value))
        default: break
        }
        return nil
    }
}
