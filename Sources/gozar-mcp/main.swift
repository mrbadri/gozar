import Foundation
import GozarMCPKit

let arguments = Array(CommandLine.arguments.dropFirst())
let bridge = Bridge.discover()
let server = MCPServer(bridge: bridge)

func printLine(_ text: String) {
    FileHandle.standardOutput.write(Data((text + "\n").utf8))
}

switch arguments.first {
case "--version", "-v":
    printLine("gozar-mcp \(server.version)")
case "--help", "-h", "help":
    printLine("""
    gozar-mcp — a Model Context Protocol server for Gozar, the personal VPN on this Mac.

    With no arguments it speaks MCP over stdio. Point an agent at it:
      claude mcp add gozar -- "\(Bundle.main.executablePath ?? "gozar-mcp")"

    For trying things by hand:
      gozar-mcp --tools            list every tool
      gozar-mcp --call NAME [JSON] call one tool with JSON arguments
      gozar-mcp --status           print the resolved paths and binaries
      gozar-mcp --version
    """)
case "--tools":
    printLine(JSON([("tools", .array(server.tools.map(\.asJSON)))]).rendered())
case "--status":
    printLine(JSON([
        ("state", .string(bridge.stateDir.path)),
        ("conf", .string(bridge.confDir?.path ?? "not found")),
        ("gozarctl", .string(bridge.gozarctl?.path ?? "not found")),
        ("vpn", .string(bridge.vpn?.path ?? "not found")),
        ("tools", .number(Double(server.tools.count))),
        ("skills", .strings(Skills.all.map(\.id))),
    ]).rendered())
case "--call":
    guard arguments.count >= 2 else {
        FileHandle.standardError.write(Data("usage: gozar-mcp --call NAME [JSON]\n".utf8))
        exit(2)
    }
    let name = arguments[1]
    let payload = arguments.count > 2 ? arguments[2] : "{}"
    let request = JSON([
        ("jsonrpc", .string("2.0")),
        ("id", .number(1)),
        ("method", .string("tools/call")),
        ("params", JSON([("name", .string(name)), ("arguments", (try? JSON(parsing: payload)) ?? JSON([]))])),
    ])
    if let response = server.handle(request.rendered()) {
        printLine(response.rendered())
    }
default:
    server.run()
}
