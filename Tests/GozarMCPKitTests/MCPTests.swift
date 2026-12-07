import Foundation
import Testing
@testable import GozarMCPKit

final class StubRunner: CommandRunning {
    struct Call: Equatable {
        let executable: String
        let arguments: [String]
    }

    private(set) var calls: [Call] = []
    var results: [String: CommandResult] = [:]

    func run(
        _ executable: URL, arguments: [String], environment: [String: String], timeout: TimeInterval
    ) -> CommandResult {
        calls.append(Call(executable: executable.path, arguments: arguments))
        return results[arguments.first ?? ""] ?? CommandResult(code: 0, stdout: "{}", stderr: "")
    }

    func arguments(for command: String) -> [String]? {
        calls.first { $0.arguments.first == command }?.arguments
    }
}

func makeBridge(_ runner: StubRunner) -> Bridge {
    Bridge(
        stateDir: URL(fileURLWithPath: "/tmp/gozar-mcp-tests"),
        confDir: URL(fileURLWithPath: "/tmp/gozar-mcp-tests/laptop-vpn.d"),
        gozarctl: URL(fileURLWithPath: "/usr/local/bin/gozarctl"),
        vpn: URL(fileURLWithPath: "/usr/local/bin/vpn"),
        environment: [:],
        runner: runner
    )
}

func makeServer(_ runner: StubRunner) -> MCPServer {
    MCPServer(bridge: makeBridge(runner))
}

func callTool(_ server: MCPServer, _ tool: String, _ arguments: JSON) -> JSON? {
    let request = JSON([
        ("jsonrpc", .string("2.0")),
        ("id", .number(1)),
        ("method", .string("tools/call")),
        ("params", JSON([("name", .string(tool)), ("arguments", arguments)])),
    ])
    return server.handle(request.rendered())
}

func text(of response: JSON?) -> String {
    response?["result"]?["content"]?.arrayValue?.first?["text"]?.string ?? ""
}

func isError(_ response: JSON?) -> Bool {
    response?["result"]?["isError"]?.bool ?? false
}

@Suite("JSON")
struct JSONTests {
    @Test func keepsFieldOrder() {
        let value = JSON([("z", .number(1)), ("a", .string("x")), ("m", .bool(true))])
        #expect(value.rendered() == #"{"z":1,"a":"x","m":true}"#)
    }

    @Test func roundTrip() throws {
        let original = JSON([
            ("name", .string("gozar")),
            ("count", .number(3)),
            ("ok", .bool(false)),
            ("list", .array([.string("a"), .number(2)])),
            ("nested", JSON([("deep", .null)])),
            ("unicode", .string("گذر")),
        ])
        let parsed = try JSON(parsing: original.rendered())
        #expect(parsed == original)
    }

    @Test func escapes() throws {
        let value = JSON([("text", .string("line\nbreak \"quoted\" and \\ slash"))])
        let parsed = try JSON(parsing: value.rendered())
        #expect(parsed["text"]?.string == "line\nbreak \"quoted\" and \\ slash")
    }

    @Test func numbers() {
        #expect(JSON.number(1080).int == 1080)
        #expect(JSON.number(1080).rendered() == "1080")
        #expect(JSON.number(1.5).rendered() == "1.5")
        #expect(JSON.number(1.5).int == nil)
    }
}

@Suite("Protocol")
struct ProtocolTests {
    @Test func parsesRequest() throws {
        let request = try RPCRequest.parse(#"{"jsonrpc":"2.0","id":7,"method":"tools/list","params":{}}"#)
        #expect(request.method == "tools/list")
        #expect(request.id?.int == 7)
        #expect(request.isNotification == false)
    }

    @Test func notificationHasNoID() throws {
        let request = try RPCRequest.parse(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        #expect(request.isNotification)
        #expect(request.id == nil)
    }

    @Test func rejectsMissingMethod() {
        #expect(throws: (any Swift.Error).self) {
            try RPCRequest.parse(#"{"jsonrpc":"2.0","id":1}"#)
        }
    }

    @Test func responseShape() {
        let response = RPC.response(id: .number(1), result: JSON([]))
        #expect(response["jsonrpc"]?.string == "2.0")
        #expect(response["id"]?.int == 1)
    }

    @Test func parseErrorIsReported() {
        let response = makeServer(StubRunner()).handle("not json")
        #expect(response?["error"]?["code"]?.int == RPC.parseError)
    }
}

@Suite("Server")
struct ServerTests {
    @Test func initialize() throws {
        let response = makeServer(StubRunner()).handle(
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#
        )
        let result = try #require(response?["result"])
        #expect(result["protocolVersion"]?.string == "2025-06-18")
        #expect(result["serverInfo"]?["name"]?.string == "gozar")
        #expect(result["capabilities"]?["tools"]?["listChanged"]?.bool == false)
        #expect(result["instructions"]?.string?.contains("gozar_status") == true)
    }

    @Test func unknownProtocolVersionFallsBack() {
        let response = makeServer(StubRunner()).handle(
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#
        )
        #expect(response?["result"]?["protocolVersion"]?.string == MCPServer.protocolVersion)
    }

    @Test func notificationGetsNoResponse() {
        #expect(makeServer(StubRunner()).handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    }

    @Test func unknownMethod() {
        let response = makeServer(StubRunner()).handle(#"{"jsonrpc":"2.0","id":1,"method":"nope/nope"}"#)
        #expect(response?["error"]?["code"]?.int == RPC.methodNotFound)
    }

    @Test func toolsList() throws {
        let server = makeServer(StubRunner())
        let response = server.handle(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        let tools = try #require(response?["result"]?["tools"]?.arrayValue)
        #expect(tools.count == server.tools.count)
        #expect(tools.count > 20)

        var names = Set<String>()
        for tool in tools {
            let name = try #require(tool["name"]?.string)
            #expect(names.insert(name).inserted, "duplicate tool name \(name)")
            #expect(name.hasPrefix("gozar_"), "tool \(name) should be namespaced")
            #expect(tool["description"]?.string?.isEmpty == false, "tool \(name) needs a description")
            #expect(tool["inputSchema"]?["type"]?.string == "object", "tool \(name) needs an object schema")
            #expect(tool["inputSchema"]?["properties"] != nil)
            #expect(tool["annotations"]?["readOnlyHint"]?.bool != nil)
        }
    }

    @Test func everyRequiredFieldIsDeclared() {
        for tool in makeServer(StubRunner()).tools {
            let declared = Set((tool.schema["properties"]?.fields ?? []).map(\.key))
            for required in tool.schema["required"]?.stringArray ?? [] {
                #expect(declared.contains(required), "\(tool.name) requires undeclared \(required)")
            }
        }
    }

    @Test func unknownToolIsAProtocolError() {
        // The spec asks for a JSON-RPC error, not a tool result, when the tool does not exist.
        let response = callTool(makeServer(StubRunner()), "gozar_nope", JSON([]))
        #expect(response?["error"]?["code"]?.int == RPC.invalidParams)
        #expect(response?["error"]?["message"]?.string?.contains("unknown tool") == true)
    }

    @Test func guideTool() {
        let response = callTool(makeServer(StubRunner()), "gozar_guide", JSON([("topic", .string("overview"))]))
        #expect(!isError(response))
        #expect(text(of: response).contains("گذر"))
    }

    @Test func guideRejectsUnknownTopic() {
        #expect(isError(callTool(makeServer(StubRunner()), "gozar_guide", JSON([("topic", .string("nope"))]))))
    }

    @Test func resourcesList() throws {
        let response = makeServer(StubRunner()).handle(#"{"jsonrpc":"2.0","id":1,"method":"resources/list"}"#)
        let resources = try #require(response?["result"]?["resources"]?.arrayValue)
        #expect(resources.count == Skills.all.count + 3)
        let uris = Set(resources.compactMap { $0["uri"]?.string })
        #expect(uris.contains("gozar://skills/overview"))
        #expect(uris.contains("gozar://config/routes"))
    }

    @Test func readSkillResource() throws {
        let response = makeServer(StubRunner()).handle(
            #"{"jsonrpc":"2.0","id":1,"method":"resources/read","params":{"uri":"gozar://skills/routes"}}"#
        )
        let contents = try #require(response?["result"]?["contents"]?.arrayValue?.first)
        #expect(contents["uri"]?.string == "gozar://skills/routes")
        #expect(contents["text"]?.string?.contains("without_cisco") == true)
    }

    @Test func promptsListAndGet() throws {
        let server = makeServer(StubRunner())
        let listed = server.handle(#"{"jsonrpc":"2.0","id":1,"method":"prompts/list"}"#)
        let prompts = try #require(listed?["result"]?["prompts"]?.arrayValue)
        #expect(prompts.count == 3)

        let fetched = server.handle(
            #"{"jsonrpc":"2.0","id":2,"method":"prompts/get","params":{"name":"route_a_site","arguments":{"site":"claude.ai","route":"vpn"}}}"#
        )
        let message = try #require(fetched?["result"]?["messages"]?.arrayValue?.first)
        #expect(message["role"]?.string == "user")
        #expect(message["content"]?["text"]?.string?.contains("claude.ai") == true)
    }
}

@Suite("Tools")
struct ToolDispatchTests {
    @Test func statusReadsTheVPNCommand() {
        let runner = StubRunner()
        runner.results["status"] = CommandResult(code: 0, stdout: #"{"connected":true,"proxy":true}"#, stderr: "")
        let response = callTool(makeServer(runner), "gozar_status", JSON([]))
        #expect(!isError(response))
        #expect(runner.arguments(for: "status") == ["status", "--json"])
        #expect(text(of: response).contains("connected"))
    }

    @Test func statusCanSkipTheExitIP() {
        let runner = StubRunner()
        _ = callTool(makeServer(runner), "gozar_status", JSON([("exit_ip", .bool(false))]))
        #expect(runner.arguments(for: "status") == ["status", "--json", "--no-ip"])
    }

    @Test func routesListUsesGozarctl() {
        let runner = StubRunner()
        runner.results["routes"] = CommandResult(code: 0, stdout: #"{"rules":[]}"#, stderr: "")
        let response = callTool(makeServer(runner), "gozar_routes_list", JSON([("cisco", .bool(true))]))
        #expect(!isError(response))
        #expect(runner.arguments(for: "routes") == ["routes", "--json", "--cisco"])
    }

    @Test func checkUsesGozarctl() {
        let runner = StubRunner()
        runner.results["check"] = CommandResult(code: 0, stdout: #"{"route":"vpn"}"#, stderr: "")
        _ = callTool(makeServer(runner), "gozar_check", JSON([("site", .string("claude.ai"))]))
        #expect(runner.arguments(for: "check") == ["check", "claude.ai", "--json"])
    }

    @Test func setRouteSendsTheRightCommand() {
        let runner = StubRunner()
        _ = callTool(makeServer(runner), "gozar_set_route", JSON([
            ("sites", .array([.string("example.com"), .string("example.org")])),
            ("route", .string("vpn")),
        ]))
        #expect(runner.arguments(for: "set") == ["set", "example.com", "example.org", "vpn"])
    }

    @Test func setRouteNoneUnsets() {
        let runner = StubRunner()
        _ = callTool(makeServer(runner), "gozar_set_route", JSON([
            ("sites", .array([.string("example.com")])),
            ("route", .string("none")),
        ]))
        #expect(runner.arguments(for: "unset") == ["unset", "example.com"])
    }

    @Test func setRouteRejectsBadRoute() {
        let runner = StubRunner()
        let response = callTool(makeServer(runner), "gozar_set_route", JSON([
            ("sites", .array([.string("example.com")])),
            ("route", .string("teleport")),
        ]))
        #expect(isError(response))
        #expect(runner.calls.isEmpty)
    }

    @Test func setRouteRequiresSites() {
        let response = callTool(makeServer(StubRunner()), "gozar_set_route", JSON([("route", .string("vpn"))]))
        #expect(isError(response))
        #expect(text(of: response).contains("sites"))
    }

    @Test func ruleAddThenApply() {
        let runner = StubRunner()
        runner.results["add-to"] = CommandResult(code: 0, stdout: #"{"added":1}"#, stderr: "")
        _ = callTool(makeServer(runner), "gozar_rule_add", JSON([
            ("name", .string("Work")),
            ("route", .string("cisco")),
            ("sites", .array([.string("work.example")])),
            ("without_cisco", .string("direct")),
        ]))
        #expect(runner.arguments(for: "add-to") == ["add-to", "Work", "cisco", "work.example"])
        #expect(runner.arguments(for: "rule-set") == ["rule-set", "Work", "--without-cisco", "direct"])
        #expect(runner.arguments(for: "apply") == ["apply"])
    }

    @Test func exitAddPassesJSON() {
        let runner = StubRunner()
        runner.results["exit-add"] = CommandResult(code: 0, stdout: #"{"ids":["abc"]}"#, stderr: "")
        _ = callTool(makeServer(runner), "gozar_exit_add", JSON([
            ("links", .array([.string("vless://example")])),
            ("name", .string("panel")),
        ]))
        #expect(runner.arguments(for: "exit-add") == ["exit-add", "vless://example", "--name", "panel", "--json"])
    }

    @Test func exitTestPassesSeconds() {
        let runner = StubRunner()
        _ = callTool(makeServer(runner), "gozar_exit_test", JSON([
            ("all", .bool(true)),
            ("seconds", .number(5)),
        ]))
        #expect(runner.arguments(for: "exit-test") == ["exit-test", "--all", "--seconds", "5", "--json"])
    }

    @Test func failureSurfacesStderr() {
        let runner = StubRunner()
        runner.results["routes"] = CommandResult(code: 1, stdout: "", stderr: "config error: bad domain")
        let response = callTool(makeServer(runner), "gozar_routes_list", JSON([]))
        #expect(isError(response))
        #expect(text(of: response).contains("bad domain"))
    }

    @Test func connectionGetWithoutAFileIsAnError() {
        let response = callTool(makeServer(StubRunner()), "gozar_connection_get", JSON([]))
        #expect(isError(response))
        #expect(text(of: response).contains("connection.json"))
    }

    @Test func applyRunsTheVPNCommand() {
        let runner = StubRunner()
        runner.results["apply"] = CommandResult(code: 0, stdout: "config is valid\n", stderr: "")
        let response = callTool(makeServer(runner), "gozar_apply", JSON([]))
        #expect(!isError(response))
        #expect(text(of: response) == "config is valid")
    }
}
