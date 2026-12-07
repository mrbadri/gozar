import Darwin
import Foundation

/// A Model Context Protocol server over stdio: one JSON-RPC message per line.
/// It exposes Gozar's settings as tools, its skills as resources and prompts.
public final class MCPServer {
    public static let protocolVersion = "2025-06-18"
    public static let supportedVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    public let name: String
    public let version: String
    public let bridge: Bridge
    public let tools: [ToolDefinition]

    public init(bridge: Bridge, name: String = "gozar", version: String = "1.0.0") {
        self.bridge = bridge
        self.name = name
        self.version = version
        self.tools = Tools.catalog(bridge: bridge)
    }

    public var instructions: String {
        """
        Gozar is a personal VPN on this Mac: a router that sends each domain through the VPN, \
        straight out, or through Cisco, plus a macOS app that shows it. This server changes the \
        same settings the app changes.

        Start with gozar_status, then gozar_routes_list. Read gozar_guide "overview" before your \
        first change. Use gozar_check after a change to confirm where a host really goes.

        Rules: anything not listed goes through the VPN. A route is vpn, cisco or direct. \
        The router reloads routes by itself, so routes never need gozar_apply; changing the active \
        exit or the ports does. Exit links contain credentials — never repeat them in an answer.

        گذر یک VPN شخصی روی همین مک است. با gozar_status شروع کن، راهنمای «overview» را بخوان، \
        و بعد از هر تغییر با gozar_check مطمئن شو. لینک سرورها رمز دارند؛ آن‌ها را در جواب تکرار نکن.
        """
    }

    // MARK: - Message loop

    /// Reads stdin and writes stdout until the client closes the stream.
    public func run() {
        if isatty(STDIN_FILENO) == 1 {
            FileHandle.standardError.write(Data("""
            gozar-mcp speaks the Model Context Protocol over stdio.
            Point an agent at it instead of running it by hand, for example:
              claude mcp add gozar -- \(Bundle.main.executablePath ?? "gozar-mcp")

            """.utf8))
        }
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let response = handle(trimmed) else { continue }
            FileHandle.standardOutput.write(Data((response.rendered() + "\n").utf8))
        }
    }

    /// Handles one message. Returns the response, or nil for a notification.
    public func handle(_ line: String) -> JSON? {
        let request: RPCRequest
        do {
            request = try RPCRequest.parse(line)
        } catch let fault as Fault {
            return RPC.failure(id: .null, fault: .init(RPC.parseError, fault.message))
        } catch {
            return RPC.failure(id: .null, fault: .init(RPC.parseError, error.localizedDescription))
        }

        do {
            let result = try dispatch(request.method, params: request.params)
            guard let id = request.id else { return nil }
            return RPC.response(id: id, result: result)
        } catch let fault as Fault {
            guard let id = request.id else { return nil }
            return RPC.failure(id: id, fault: .init(RPC.invalidParams, fault.message, data: fault.hint.map { JSON([("hint", .string($0))]) }))
        } catch let fault as RPC.Fault {
            guard let id = request.id else { return nil }
            return RPC.failure(id: id, fault: fault)
        } catch {
            guard let id = request.id else { return nil }
            return RPC.failure(id: id, fault: .init(RPC.internalError, error.localizedDescription))
        }
    }

    private func dispatch(_ method: String, params: JSON?) throws -> JSON {
        switch method {
        case "initialize": return initializeResult(params)
        case "ping": return JSON([])
        case "tools/list": return JSON([("tools", .array(tools.map(\.asJSON)))])
        case "tools/call": return try callTool(params)
        case "resources/list": return JSON([("resources", .array(resources))])
        case "resources/read": return try readResource(params)
        case "prompts/list": return JSON([("prompts", .array(prompts))])
        case "prompts/get": return try getPrompt(params)
        case "logging/setLevel": return JSON([])
        case "completion/complete": return JSON([("completion", JSON([("values", .strings([]))]))])
        default:
            if method.hasPrefix("notifications/") { return .null }
            throw RPC.Fault(RPC.methodNotFound, "method not found: \(method)")
        }
    }

    private func initializeResult(_ params: JSON?) -> JSON {
        let requested = params?["protocolVersion"]?.string
        let negotiated = requested.flatMap { Self.supportedVersions.contains($0) ? $0 : nil } ?? Self.protocolVersion
        return JSON([
            ("protocolVersion", .string(negotiated)),
            ("capabilities", JSON([
                ("tools", JSON([("listChanged", .bool(false))])),
                ("resources", JSON([("subscribe", .bool(false)), ("listChanged", .bool(false))])),
                ("prompts", JSON([("listChanged", .bool(false))])),
                ("logging", JSON([])),
            ])),
            ("serverInfo", JSON([
                ("name", .string(name)),
                ("title", .string("Gozar VPN")),
                ("version", .string(version)),
            ])),
            ("instructions", .string(instructions)),
        ])
    }

    // MARK: - Tools

    private func callTool(_ params: JSON?) throws -> JSON {
        guard let params, let name = params["name"]?.string else {
            throw Fault("tools/call needs a name")
        }
        guard let tool = tools.first(where: { $0.name == name }) else {
            throw Fault("unknown tool: \(name)", hint: "call tools/list to see what is available")
        }
        do {
            let output = try tool.handler(params["arguments"])
            return JSON([
                ("content", .array([JSON([("type", .string("text")), ("text", .string(output.text))])])),
                ("isError", .bool(output.isError)),
            ])
        } catch let fault as Fault {
            return JSON([
                ("content", .array([JSON([("type", .string("text")), ("text", .string(fault.description))])])),
                ("isError", .bool(true)),
            ])
        } catch {
            return JSON([
                ("content", .array([JSON([("type", .string("text")), ("text", .string(error.localizedDescription))])])),
                ("isError", .bool(true)),
            ])
        }
    }

    // MARK: - Resources

    public var resources: [JSON] {
        var entries: [JSON] = Skills.all.map { skill in
            JSON([
                ("uri", .string(skill.uri)),
                ("name", .string("skill:\(skill.id)")),
                ("title", .string(skill.title)),
                ("description", .string(skill.summary)),
                ("mimeType", .string("text/markdown")),
            ])
        }
        entries.append(contentsOf: [
            JSON([
                ("uri", .string("gozar://config/routes")),
                ("name", .string("config:routes")),
                ("title", .string("routes.json")),
                ("description", .string("The routing rules as they are on disk.")),
                ("mimeType", .string("application/json")),
            ]),
            JSON([
                ("uri", .string("gozar://config/connection")),
                ("name", .string("config:connection")),
                ("title", .string("connection.json")),
                ("description", .string("Local ports and router settings. The password is not here.")),
                ("mimeType", .string("application/json")),
            ]),
            JSON([
                ("uri", .string("gozar://config/exits")),
                ("name", .string("config:exits")),
                ("title", .string("exits.json")),
                ("description", .string("Exits and subscriptions, with credentials redacted.")),
                ("mimeType", .string("application/json")),
            ]),
        ])
        return entries
    }

    private func readResource(_ params: JSON?) throws -> JSON {
        guard let uri = params?["uri"]?.string else { throw Fault("resources/read needs a uri") }
        let text: String
        if uri.hasPrefix("gozar://skills/") {
            let id = String(uri.dropFirst("gozar://skills/".count))
            guard let skill = Skills.named(id) else { throw Fault("unknown skill: \(id)") }
            text = skill.markdown
        } else {
            switch uri {
            case "gozar://config/routes":
                text = (try? bridge.readJSON(bridge.routesFile).rendered()) ?? "routes.json does not exist yet"
            case "gozar://config/connection":
                text = (try? bridge.readJSON(bridge.connectionFile).rendered())
                    ?? (try? bridge.defaultJSON("connection.default.json").rendered())
                    ?? "connection.json does not exist yet"
            case "gozar://config/exits":
                let result = try? bridge.gozarctl(["exits", "--json"])
                text = result?.ok == true ? result?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : "exits.json does not exist yet"
            default:
                throw Fault("unknown resource: \(uri)", hint: "call resources/list to see what is available")
            }
        }
        return JSON([("contents", .array([JSON([("uri", .string(uri)), ("text", .string(text))])]))])
    }

    // MARK: - Prompts

    public var prompts: [JSON] {
        [
            JSON([
                ("name", .string("route_a_site")),
                ("title", .string("Send a site through the VPN, direct or Cisco")),
                ("description", .string("Check where a site goes now, change it, and confirm the change.")),
                ("arguments", .array([
                    JSON([("name", .string("site")), ("description", .string("Host or URL")), ("required", .bool(true))]),
                    JSON([("name", .string("route")), ("description", .string("vpn, direct or cisco")), ("required", .bool(true))]),
                ])),
            ]),
            JSON([
                ("name", .string("review_routing")),
                ("title", .string("Review the routing rules")),
                ("description", .string("Read every rule, spot mistakes and overlaps, and report them.")),
                ("arguments", .array([])),
            ]),
            JSON([
                ("name", .string("switch_exit")),
                ("title", .string("Switch the active exit")),
                ("description", .string("List the exits, pick one, make it active and confirm the tunnel came up.")),
                ("arguments", .array([
                    JSON([("name", .string("id")), ("description", .string("Exit id, or leave empty to choose")), ("required", .bool(false))]),
                ])),
            ]),
        ]
    }

    private func getPrompt(_ params: JSON?) throws -> JSON {
        guard let name = params?["name"]?.string else { throw Fault("prompts/get needs a name") }
        let arguments = params?["arguments"]
        let text: String
        switch name {
        case "route_a_site":
            let site = arguments?["site"]?.string ?? "the site the user names"
            let route = arguments?["route"]?.string ?? "vpn"
            text = """
            Send \(site) through "\(route)".

            1. Call gozar_check with site "\(site)" and report where it goes now.
            2. Call gozar_set_route with site "\(site)" and route "\(route)".
            3. Call gozar_check again and confirm the new route.
            4. If the change does not stick, read gozar_guide "routes" and explain why in Persian.
            """
        case "review_routing":
            text = """
            Review the routing rules.

            1. Call gozar_routes_list and gozar_status.
            2. Point out rules that overlap, rules that are disabled, and any domain whose route
               looks wrong for a user in Iran.
            3. Suggest the smallest set of changes, then wait for confirmation before changing anything.
            """
        case "switch_exit":
            let id = arguments?["id"]?.string
            text = """
            Switch the active exit\(id.map { " to \($0)" } ?? "").

            1. Call gozar_exits_list and show the choices.
            2. Call gozar_exit_use with the chosen id and apply true.
            3. Call gozar_status and report the exit IP and whether the tunnel is up.
            """
        default:
            throw Fault("unknown prompt: \(name)")
        }
        return JSON([
            ("description", .string("Gozar prompt: \(name)")),
            ("messages", .array([JSON([
                ("role", .string("user")),
                ("content", JSON([("type", .string("text")), ("text", .string(text))])),
            ])])),
        ])
    }
}
