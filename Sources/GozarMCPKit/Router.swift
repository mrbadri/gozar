import Foundation

/// Reads the router's local control API. It only listens on 127.0.0.1 and needs the
/// token in `router.token`, so this talks to the same door the app uses.
public struct RouterProbe {
    private let bridge: Bridge

    public init(bridge: Bridge) {
        self.bridge = bridge
    }

    public var isConfigured: Bool {
        FileManager.default.fileExists(atPath: bridge.routerInfo.path)
            && FileManager.default.fileExists(atPath: bridge.routerToken.path)
    }

    public func get(_ path: String, timeout: TimeInterval = 5) throws -> JSON {
        guard isConfigured else { throw Fault("the router is not running", hint: "start it from the app, or run: vpn apply") }
        let info = try bridge.readJSON(bridge.routerInfo)
        guard let port = info["control_port"]?.int, (1024...65_535).contains(port) else {
            throw Fault("router.json has no usable control port")
        }
        let token = try String(contentsOf: bridge.routerToken, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.count == 64 else { throw Fault("router.token is not in the expected format") }

        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = path
        guard let url = components.url else { throw Fault("could not build the control URL") }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let done = DispatchSemaphore(value: 0)
        var result: Result<Data, Swift.Error> = .failure(Fault("the router did not answer"))
        session.dataTask(with: request) { data, response, error in
            if let error {
                result = .failure(Fault("the router did not answer: \(error.localizedDescription)"))
            } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                result = .failure(Fault("the router answered HTTP \(http.statusCode)"))
            } else if let data {
                result = .success(data)
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 1)

        switch result {
        case .success(let data):
            let text = String(decoding: data, as: UTF8.self)
            return text.isEmpty ? .null : try JSON(parsing: text)
        case .failure(let error):
            throw error
        }
    }
}
