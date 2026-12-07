import Foundation

/// JSON-RPC 2.0 messages, as Model Context Protocol uses them over stdio.
/// One message per line, UTF-8, no framing headers.
public typealias RPCRequest = RPC.Request
public typealias RPCFault = RPC.Fault

public enum RPC {
    public static let protocolVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    public static let parseError = -32700
    public static let invalidRequest = -32600
    public static let methodNotFound = -32601
    public static let invalidParams = -32602
    public static let internalError = -32603

    public struct Request: Equatable {
        public let id: JSON?
        public let method: String
        public let params: JSON?

        public var isNotification: Bool { id == nil }

        public init(id: JSON?, method: String, params: JSON?) {
            self.id = id
            self.method = method
            self.params = params
        }

        public static func parse(_ line: String) throws -> Request {
            let value = try JSON(parsing: line)
            guard case .object = value else { throw Fault(invalidRequest, "a message must be a JSON object") }
            guard let method = value["method"]?.stringValue else { throw Fault(invalidRequest, "missing method") }
            let rawID = value["id"]
            if let rawID, rawID.isNull == false, rawID.stringValue == nil, rawID.intValue == nil {
                throw Fault(invalidRequest, "id must be a string or a number")
            }
            return Request(id: rawID?.isNull == true ? nil : rawID, method: method, params: value["params"])
        }
    }

    /// A JSON-RPC error object. Named `Fault` so it never shadows Swift's `Error`.
    public struct Fault: Swift.Error, Equatable {
        public let code: Int
        public let message: String
        public let data: JSON?

        public init(_ code: Int, _ message: String, data: JSON? = nil) {
            self.code = code
            self.message = message
            self.data = data
        }

        public var asJSON: JSON {
            JSON([
                ("code", .number(Double(code))),
                ("message", .string(message)),
                ("data", data ?? .null),
            ])
        }
    }

    public static func response(id: JSON, result: JSON) -> JSON {
        JSON([("jsonrpc", .string("2.0")), ("id", id), ("result", result)])
    }

    public static func failure(id: JSON, fault: Fault) -> JSON {
        JSON([("jsonrpc", .string("2.0")), ("id", id), ("error", fault.asJSON)])
    }

    public static func notification(method: String, params: JSON? = nil) -> JSON {
        var fields: [(String, JSON)] = [("jsonrpc", .string("2.0")), ("method", .string(method))]
        if let params { fields.append(("params", params)) }
        return JSON(fields)
    }
}
