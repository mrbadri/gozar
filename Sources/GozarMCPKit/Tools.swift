import Foundation

public struct ToolOutput: Equatable {
    public let text: String
    public let isError: Bool

    public init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }

    public static func failure(_ message: String) -> ToolOutput {
        ToolOutput(message, isError: true)
    }
}

public struct ToolDefinition {
    public let name: String
    public let title: String
    public let description: String
    public let schema: JSON
    public let readOnly: Bool
    public let destructive: Bool
    public let handler: (JSON?) throws -> ToolOutput

    public init(
        name: String, title: String, description: String, schema: JSON,
        readOnly: Bool = false, destructive: Bool = false,
        handler: @escaping (JSON?) throws -> ToolOutput
    ) {
        self.name = name
        self.title = title
        self.description = description
        self.schema = schema
        self.readOnly = readOnly
        self.destructive = destructive
        self.handler = handler
    }

    public var asJSON: JSON {
        JSON([
            ("name", .string(name)),
            ("title", .string(title)),
            ("description", .string(description)),
            ("inputSchema", schema),
            ("annotations", JSON([
                ("readOnlyHint", .bool(readOnly)),
                ("destructiveHint", .bool(destructive)),
                ("openWorldHint", .bool(true)),
            ])),
        ])
    }
}

// MARK: - Arguments

struct Args {
    let raw: JSON?

    init(_ raw: JSON?) { self.raw = raw }

    func string(_ key: String) -> String? {
        guard let value = raw?[key], !value.isNull else { return nil }
        return value.string
    }

    func bool(_ key: String) -> Bool? {
        guard let value = raw?[key] else { return nil }
        if let flag = value.bool { return flag }
        if let text = value.string { return ["true", "yes", "1", "on"].contains(text.lowercased()) }
        return nil
    }

    func int(_ key: String) -> Int? {
        guard let value = raw?[key] else { return nil }
        if let number = value.int { return number }
        if let text = value.string { return Int(text) }
        return nil
    }

    func strings(_ key: String) -> [String]? {
        guard let value = raw?[key], !value.isNull else { return nil }
        if let list = value.strings { return list }
        if let single = value.string { return [single] }
        return nil
    }

    func require(_ key: String) throws -> String {
        guard let value = string(key), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Fault("missing required argument: \(key)")
        }
        return value
    }

    func requireStrings(_ key: String) throws -> [String] {
        guard let list = strings(key)?.filter({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              !list.isEmpty else {
            throw Fault("missing required argument: \(key)")
        }
        return list
    }
}

// MARK: - Schema helpers

private func schema(_ properties: [(String, JSON)], required: [String] = []) -> JSON {
    JSON([
        ("type", .string("object")),
        ("properties", JSON(properties)),
        ("required", .strings(required)),
        ("additionalProperties", .bool(false)),
    ])
}

private func text(_ description: String, examples: [String] = []) -> JSON {
    var pairs: [(String, JSON)] = [("type", .string("string")), ("description", .string(description))]
    if !examples.isEmpty { pairs.append(("examples", .strings(examples))) }
    return JSON(pairs)
}

private func flag(_ description: String) -> JSON {
    JSON([("type", .string("boolean")), ("description", .string(description))])
}

private func number(_ description: String, minimum: Int? = nil, maximum: Int? = nil) -> JSON {
    var pairs: [(String, JSON)] = [("type", .string("integer")), ("description", .string(description))]
    if let minimum { pairs.append(("minimum", .number(Double(minimum)))) }
    if let maximum { pairs.append(("maximum", .number(Double(maximum)))) }
    return JSON(pairs)
}

private func choice(_ description: String, _ values: [String]) -> JSON {
    JSON([
        ("type", .string("string")),
        ("description", .string(description)),
        ("enum", .strings(values)),
    ])
}

private func list(_ description: String, of item: JSON) -> JSON {
    JSON([
        ("type", .string("array")),
        ("description", .string(description)),
        ("items", item),
    ])
}

// MARK: - The catalog

public enum Tools {
    static let routes = ["vpn", "cisco", "direct"]

    public static func catalog(bridge: Bridge) -> [ToolDefinition] {
        let runner = Runner(bridge: bridge)
        let router = RouterProbe(bridge: bridge)

        return [
            statusTool(runner, router),
            routesListTool(runner),
            checkTool(runner),
            setRouteTool(runner),
            ruleAddTool(runner),
            ruleEditTool(runner),
            ruleDeleteTool(runner),
            ruleMoveTool(runner),
            exitsListTool(runner),
            exitAddTool(runner),
            exitAddSSHTool(runner),
            exitUseTool(runner),
            exitRemoveTool(runner),
            exitRenameTool(runner),
            exitTestTool(runner),
            subscriptionAddTool(runner),
            subscriptionUpdateTool(runner),
            subscriptionRemoveTool(runner),
            discoverDomainsTool(runner),
            connectionGetTool(bridge),
            connectionSetTool(bridge, runner),
            applyTool(runner),
            trafficTool(router),
            connectionsTool(router),
            guideTool(),
        ]
    }

    // MARK: Status

    private static func statusTool(_ runner: Runner, _ router: RouterProbe) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_status",
            title: "وضعیت گذر",
            description: """
            Read the whole picture: tunnel up or down, system proxy, active exit, router, and the \
            protection file when it exists. Start here before changing anything.
            """,
            schema: schema([
                ("exit_ip", flag("Also measure the exit IP through the tunnel (default true, a few seconds slower).")),
            ]),
            readOnly: true
        ) { raw in
            let args = Args(raw)
            var pairs: [(String, JSON)] = []

            let includeIP = args.bool("exit_ip") ?? true
            var statusArgs = ["status", "--json"]
            if !includeIP { statusArgs.append("--no-ip") }

            if let result = try? runner.vpn(statusArgs, timeout: 45), result.ok {
                pairs.append(("connection", (try? JSON(parsing: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))) ?? .null))
            } else {
                pairs.append(("connection", .null))
                pairs.append(("connection_error", .string("the vpn command did not answer; set GOZAR_MCP_VPN or install the app")))
            }

            pairs.append(("protection", (try? runner.bridge.readJSON(runner.bridge.protectionFile)) ?? .null))

            if router.isConfigured {
                pairs.append(("router", (try? router.get("/v1/status")) ?? .null))
            } else {
                pairs.append(("router", .null))
            }

            pairs.append(("paths", JSON([
                ("state", .string(runner.bridge.stateDir.path)),
                ("conf", .string(runner.bridge.confDir?.path ?? "")),
                ("gozarctl", .string(runner.bridge.gozarctl?.path ?? "")),
                ("vpn", .string(runner.bridge.vpn?.path ?? "")),
            ])))

            return ToolOutput(JSON(pairs).rendered())
        }
    }

    // MARK: Routes

    private static func routesListTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_routes_list",
            title: "فهرست قانون‌های مسیر",
            description: """
            List every routing rule with its route and its effective route right now. Anything not \
            listed goes through the VPN. Use this before editing so you do not add a duplicate.
            """,
            schema: schema([
                ("cisco", flag("Treat Cisco as connected when working out the effective route.")),
            ]),
            readOnly: true
        ) { raw in
            let args = Args(raw)
            var argv = ["routes", "--json"]
            if args.bool("cisco") == true { argv.append("--cisco") }
            return ToolOutput(try runner.gozarctlJSON(argv).rendered())
        }
    }

    private static func checkTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_check",
            title: "یک سایت از کجا می‌رود",
            description: """
            Ask which way one host goes and which rule decided it. Accepts a bare host or a full URL.
            """,
            schema: schema([
                ("site", text("Host or URL to check.", examples: ["claude.ai", "https://github.com/mrbadri/gozar"])),
                ("cisco", flag("Treat Cisco as connected when working out the route.")),
            ], required: ["site"]),
            readOnly: true
        ) { raw in
            let args = Args(raw)
            var argv = ["check", try args.require("site"), "--json"]
            if args.bool("cisco") == true { argv.append("--cisco") }
            return ToolOutput(try runner.gozarctlJSON(argv).rendered())
        }
    }

    private static func setRouteTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_set_route",
            title: "یک سایت را از راه دیگر بفرست",
            description: """
            Send hosts to vpn, cisco or direct, or remove them from every rule with route "none". \
            This is the quick way; it reuses or creates a rule named "Added with vpn set". \
            The router reloads routes live, so no apply is needed.
            """,
            schema: schema([
                ("sites", list("Hosts or domains to route.", of: text("A host or domain.", examples: ["claude.ai"]))),
                ("route", choice("Where they should go. none removes them from every rule.", routes + ["none"])),
            ], required: ["sites", "route"])
        ) { raw in
            let args = Args(raw)
            let sites = try args.requireStrings("sites")
            let route = try args.require("route")
            guard routes.contains(route) || route == "none" else {
                throw Fault("route must be vpn, cisco, direct or none")
            }
            let argv = route == "none" ? ["unset"] + sites : ["set"] + sites + [route]
            let result = try runner.vpn(argv, timeout: 90)
            return ToolOutput(describe(result))
        }
    }

    private static func ruleAddTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_rule_add",
            title: "قانون تازه بساز",
            description: """
            Add a named rule and put hosts in it. If the name already exists the hosts are added to \
            it. Use gozar_rule_edit afterwards to set without_cisco or a note.
            """,
            schema: schema([
                ("name", text("Rule name, shown in the app.", examples: ["YouTube"])),
                ("route", choice("Where the rule sends traffic.", routes)),
                ("sites", list("Hosts or domains for this rule.", of: text("A host or domain."))),
                ("without_cisco", choice("Only for a cisco rule: where to go when Cisco is down.", ["direct", "vpn"])),
                ("note", text("A short note for humans.")),
            ], required: ["name", "route", "sites"])
        ) { raw in
            let args = Args(raw)
            let name = try args.require("name")
            let route = try args.require("route")
            let sites = try args.requireStrings("sites")
            guard routes.contains(route) else { throw Fault("route must be vpn, cisco or direct") }

            let output = try runner.gozarctlJSON(["add-to", name, route] + sites)
            if let without = args.string("without_cisco"), routes.contains(without) {
                _ = try runner.gozarctlJSON(["rule-set", name, "--without-cisco", without])
            }
            if let note = args.string("note") {
                _ = try runner.gozarctlJSON(["rule-set", name, "--note", note])
            }
            _ = try? runner.vpn(["apply"], timeout: 60)
            return ToolOutput(output.rendered())
        }
    }

    private static func ruleEditTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_rule_edit",
            title: "قانون را عوض کن",
            description: """
            Change an existing rule: route, without_cisco, enabled, note or name. Only the arguments \
            you pass are changed.
            """,
            schema: schema([
                ("name", text("The rule to change.")),
                ("route", choice("New route.", routes)),
                ("without_cisco", choice("Where a cisco rule goes when Cisco is down.", ["direct", "vpn", "none"])),
                ("enabled", choice("Turn the rule on or off without deleting it.", ["true", "false"])),
                ("rename", text("New name for the rule.")),
                ("note", text("New note.")),
            ], required: ["name"])
        ) { raw in
            let args = Args(raw)
            let name = try args.require("name")
            var argv = ["rule-set", name]
            if let route = args.string("route") {
                guard routes.contains(route) else { throw Fault("route must be vpn, cisco or direct") }
                argv += ["--route", route]
            }
            if let without = args.string("without_cisco") { argv += ["--without-cisco", without] }
            if let enabled = args.bool("enabled") { argv += ["--enabled", enabled ? "true" : "false"] }
            if let rename = args.string("rename") { argv += ["--rename", rename] }
            if let note = args.string("note") { argv += ["--note", note] }
            guard argv.count > 2 else { throw Fault("nothing to change: pass route, without_cisco, enabled, rename or note") }
            let output = try runner.gozarctlJSON(argv)
            _ = try? runner.vpn(["apply"], timeout: 60)
            return ToolOutput(output.rendered())
        }
    }

    private static func ruleDeleteTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_rule_delete",
            title: "قانون را حذف کن",
            description: "Delete a whole rule. Its hosts then fall back to the default route, which is the VPN.",
            schema: schema([("name", text("The rule to delete."))], required: ["name"]),
            destructive: true
        ) { raw in
            let args = Args(raw)
            let output = try runner.gozarctlJSON(["rule-delete", try args.require("name")])
            _ = try? runner.vpn(["apply"], timeout: 60)
            return ToolOutput(output.rendered())
        }
    }

    private static func ruleMoveTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_rule_move",
            title: "جای قانون را عوض کن",
            description: "Move a rule to another position in the list. Order matters only for reading, not for matching.",
            schema: schema([
                ("name", text("The rule to move.")),
                ("to", number("Zero-based position to move it to.", minimum: 0)),
            ], required: ["name", "to"])
        ) { raw in
            let args = Args(raw)
            guard let to = args.int("to") else { throw Fault("missing required argument: to") }
            let output = try runner.gozarctlJSON(["rule-move", try args.require("name"), "--to", String(to)])
            _ = try? runner.vpn(["apply"], timeout: 60)
            return ToolOutput(output.rendered())
        }
    }

    // MARK: Exits

    private static func exitsListTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_exits_list",
            title: "سرورهای خروج",
            description: "List exits and subscriptions with the active one marked. Links are redacted by gozarctl.",
            schema: schema([]),
            readOnly: true
        ) { _ in
            ToolOutput(try runner.gozarctlJSON(["exits", "--json"]).rendered())
        }
    }

    private static func exitAddTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_exit_add",
            title: "سرور اضافه کن",
            description: """
            Add one or more exits from V2Ray links: vless://, vmess://, trojan://, ss:// or an \
            http(s) subscription URL. The links contain credentials, so do not repeat them in your \
            answer; report the new ids instead.
            """,
            schema: schema([
                ("links", list("Links to add.", of: text("A vless, vmess, trojan or ss link.", examples: ["vless://…"]))),
                ("name", text("A display name for the exit.")),
                ("apply", flag("Reconnect so the new exit takes effect (default false).")),
            ], required: ["links"])
        ) { raw in
            let args = Args(raw)
            let links = try args.requireStrings("links")
            var argv = ["exit-add"] + links
            if let name = args.string("name") { argv += ["--name", name] }
            argv.append("--json")
            let output = try runner.gozarctlJSON(argv)
            if args.bool("apply") == true { _ = try? runner.vpn(["apply"], timeout: 120) }
            return ToolOutput(output.rendered())
        }
    }

    private static func exitAddSSHTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_exit_add_ssh",
            title: "سرور SSH اضافه کن",
            description: """
            Add an SSH exit. The password is optional: when given it goes to the macOS Keychain under \
            the service gozar-ssh and never into a config file. Without one, save it in the app or \
            with `vpn on` in a terminal.
            """,
            schema: schema([
                ("host", text("Server host or IP.")),
                ("port", number("SSH port.", minimum: 1, maximum: 65535)),
                ("user", text("SSH user.")),
                ("name", text("A display name for the exit.")),
                ("password", text("SSH password. Stored in the Keychain, never written to disk.")),
                ("apply", flag("Reconnect so the new exit takes effect (default false).")),
            ], required: ["host", "port", "user"])
        ) { raw in
            let args = Args(raw)
            let host = try args.require("host")
            let user = try args.require("user")
            guard let port = args.int("port"), (1...65_535).contains(port) else {
                throw Fault("port must be between 1 and 65535")
            }
            var argv = ["exit-add-ssh", host, String(port), user]
            if let name = args.string("name") { argv += ["--name", name] }
            argv.append("--json")
            let output = try runner.gozarctlJSON(argv)

            var keychain: Bool?
            if let password = args.string("password"), !password.isEmpty,
               let id = output["ids"]?.strings?.first ?? output["id"]?.string {
                keychain = try runner.storeSSHPassword(id: id, password: password)
            }
            if args.bool("apply") == true { _ = try? runner.vpn(["apply"], timeout: 120) }
            guard let keychain else { return ToolOutput(output.rendered()) }
            return ToolOutput(JSON([("result", output), ("keychain", .bool(keychain))]).rendered())
        }
    }

    private static func exitUseTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_exit_use",
            title: "سرور فعال را عوض کن",
            description: """
            Make an exit the active one. With apply (default true) the tunnel reconnects through it, \
            which briefly drops the connection.
            """,
            schema: schema([
                ("id", text("Exit id from gozar_exits_list.")),
                ("apply", flag("Reconnect through the new exit (default true).")),
            ], required: ["id"])
        ) { raw in
            let args = Args(raw)
            let output = try runner.gozarctlJSON(["exit-use", try args.require("id")])
            var result: [(String, JSON)] = [("result", output)]
            if args.bool("apply") ?? true {
                let applied = try? runner.vpn(["apply"], timeout: 180)
                result.append(("apply", .string(applied?.combined.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")))
            }
            return ToolOutput(JSON(result).rendered())
        }
    }

    private static func exitRemoveTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_exit_remove",
            title: "سرور را حذف کن",
            description: "Remove an exit. If it was active, the next connection uses the relay.",
            schema: schema([
                ("id", text("Exit id.")),
                ("apply", flag("Reconnect after removing (default false).")),
            ], required: ["id"]),
            destructive: true
        ) { raw in
            let args = Args(raw)
            let output = try runner.gozarctlJSON(["exit-rm", try args.require("id")])
            if args.bool("apply") == true { _ = try? runner.vpn(["apply"], timeout: 180) }
            return ToolOutput(output.rendered())
        }
    }

    private static func exitRenameTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_exit_rename",
            title: "اسم سرور را عوض کن",
            description: "Rename an exit. Nothing reconnects.",
            schema: schema([
                ("id", text("Exit id.")),
                ("name", text("New display name.")),
            ], required: ["id", "name"])
        ) { raw in
            let args = Args(raw)
            let output = try runner.gozarctlJSON(["exit-rename", try args.require("id"), try args.require("name")])
            return ToolOutput(output.rendered())
        }
    }

    private static func exitTestTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_exit_test",
            title: "سرور را آزمایش کن",
            description: """
            Measure reachability and latency of exits through Xray. Pass ids or all: true. This opens \
            real network connections and can take a few seconds per exit.
            """,
            schema: schema([
                ("ids", list("Exit ids to test.", of: text("An exit id."))),
                ("all", flag("Test every exit instead of listing ids.")),
                ("seconds", number("Per-exit timeout in seconds (default 8).", minimum: 1, maximum: 120)),
            ]),
            readOnly: true
        ) { raw in
            let args = Args(raw)
            let ids = args.strings("ids") ?? []
            let all = args.bool("all") ?? false
            guard all || !ids.isEmpty else { throw Fault("pass ids or all: true") }
            var argv = ["exit-test"] + ids
            if all { argv.append("--all") }
            if let seconds = args.int("seconds") { argv += ["--seconds", String(seconds)] }
            argv.append("--json")
            return ToolOutput(try runner.gozarctlJSON(argv, timeout: 180).rendered())
        }
    }

    private static func subscriptionAddTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_subscription_add",
            title: "اشتراک اضافه کن",
            description: "Add a subscription URL. gozarctl fetches it and adds every exit it carries.",
            schema: schema([
                ("url", text("Subscription URL.")),
                ("name", text("A display name for the subscription.")),
            ], required: ["url"])
        ) { raw in
            let args = Args(raw)
            var argv = ["sub-add", try args.require("url")]
            if let name = args.string("name") { argv += ["--name", name] }
            argv.append("--json")
            return ToolOutput(try runner.gozarctlJSON(argv, timeout: 120).rendered())
        }
    }

    private static func subscriptionUpdateTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_subscription_update",
            title: "اشتراک را تازه کن",
            description: "Fetch one subscription again, or all of them when no id is given.",
            schema: schema([
                ("id", text("Subscription id. Leave it out to refresh every subscription.")),
            ])
        ) { raw in
            let args = Args(raw)
            var argv = ["sub-update"]
            if let id = args.string("id") { argv.append(id) }
            argv.append("--json")
            return ToolOutput(try runner.gozarctlJSON(argv, timeout: 120).rendered())
        }
    }

    private static func subscriptionRemoveTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_subscription_remove",
            title: "اشتراک را حذف کن",
            description: "Remove a subscription and the exits it added.",
            schema: schema([("id", text("Subscription id."))], required: ["id"]),
            destructive: true
        ) { raw in
            let args = Args(raw)
            return ToolOutput(try runner.gozarctlJSON(["sub-rm", try args.require("id")]).rendered())
        }
    }

    private static func discoverDomainsTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_discover_domains",
            title: "دامنه‌های یک سایت را پیدا کن",
            description: """
            Find the domains a site really uses. This is the right first step before adding a rule: \
            a site rarely lives on one host. With all: true it also checks what Chrome connects to.
            """,
            schema: schema([
                ("site", text("Host or URL to investigate.", examples: ["claude.ai"])),
                ("name", text("Rule name to use when adding the domains.")),
                ("cisco", flag("Treat Cisco as connected when reporting each domain's route.")),
                ("all", flag("Include every host Chrome connected to, not just the public list.")),
                ("quick", flag("Skip Chrome and use only the public geosite list.")),
            ], required: ["site"]),
            readOnly: true
        ) { raw in
            let args = Args(raw)
            var argv = ["domains", try args.require("site")]
            if let name = args.string("name") { argv += ["--name", name] }
            if args.bool("cisco") == true { argv.append("--cisco") }
            if args.bool("all") == true { argv.append("--all") }
            if args.bool("quick") == true { argv.append("--quick") }
            argv.append("--json")
            return ToolOutput(try runner.gozarctlJSON(argv, timeout: 180).rendered())
        }
    }

    // MARK: Connection

    private static func connectionGetTool(_ bridge: Bridge) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_connection_get",
            title: "تنظیمات اتصال",
            description: "Read connection.json: relay address, local ports and router settings. The password is never here.",
            schema: schema([]),
            readOnly: true
        ) { _ in
            if let live = try? bridge.readJSON(bridge.connectionFile) {
                return ToolOutput(live.rendered())
            }
            if let shipped = try? bridge.defaultJSON("connection.default.json") {
                return ToolOutput(JSON([("source", .string("defaults")), ("connection", shipped)]).rendered())
            }
            return ToolOutput.failure("connection.json does not exist yet; run the app once or call gozar_apply")
        }
    }

    private static func connectionSetTool(_ bridge: Bridge, _ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_connection_set",
            title: "تنظیمات اتصال را عوض کن",
            description: """
            Change ports or router mode in connection.json. Every port must be distinct and between \
            1024 and 65535. With apply (default true) the tunnel reconnects, which drops the \
            connection for a moment.
            """,
            schema: schema([
                ("router_enabled", flag("Turn router mode on or off.")),
                ("local_socks_port", number("Local SOCKS port.", minimum: 1024, maximum: 65_535)),
                ("upstream_port", number("Router's upstream SOCKS port.", minimum: 1024, maximum: 65_535)),
                ("control_port", number("Router's control API port.", minimum: 1024, maximum: 65_535)),
                ("relay_host", text("Relay host.")),
                ("relay_port", number("Relay port.", minimum: 1, maximum: 65_535)),
                ("relay_user", text("Relay user.")),
                ("apply", flag("Apply now (default true).")),
            ])
        ) { raw in
            let args = Args(raw)
            let loaded = (try? bridge.readJSON(bridge.connectionFile))
                ?? (try? bridge.defaultJSON("connection.default.json"))
            guard var document = loaded else { throw Fault("connection.json is missing and no defaults were found") }

            var pairs = document.fields ?? []
            func setNested(_ key: String, _ value: JSON) {
                if let index = pairs.firstIndex(where: { $0.key == key }) {
                    pairs[index] = JSON.Field(key, value)
                } else {
                    pairs.append(JSON.Field(key, value))
                }
            }

            if let enabled = args.bool("router_enabled") {
                var router = document["router"]?.fields ?? []
                if let index = router.firstIndex(where: { $0.key == "enabled" }) {
                    router[index] = JSON.Field("enabled", .bool(enabled))
                } else {
                    router.append(JSON.Field("enabled", .bool(enabled)))
                }
                setNested("router", JSON(router.map { ($0.key, $0.value) }))
            }
            if let port = args.int("local_socks_port") { setNested("local_socks_port", .number(Double(port))) }
            if let port = args.int("upstream_port") {
                var router = (pairs.first { $0.key == "router" }?.value.fields) ?? []
                if let index = router.firstIndex(where: { $0.key == "upstream_port" }) {
                    router[index] = JSON.Field("upstream_port", .number(Double(port)))
                } else {
                    router.append(JSON.Field("upstream_port", .number(Double(port))))
                }
                setNested("router", JSON(router.map { ($0.key, $0.value) }))
            }
            if let port = args.int("control_port") {
                var router = (pairs.first { $0.key == "router" }?.value.fields) ?? []
                if let index = router.firstIndex(where: { $0.key == "control_port" }) {
                    router[index] = JSON.Field("control_port", .number(Double(port)))
                } else {
                    router.append(JSON.Field("control_port", .number(Double(port))))
                }
                setNested("router", JSON(router.map { ($0.key, $0.value) }))
            }
            if let host = args.string("relay_host") {
                var relay = (pairs.first { $0.key == "relay" }?.value.fields) ?? []
                if let index = relay.firstIndex(where: { $0.key == "host" }) {
                    relay[index] = JSON.Field("host", .string(host))
                } else {
                    relay.append(JSON.Field("host", .string(host)))
                }
                setNested("relay", JSON(relay.map { ($0.key, $0.value) }))
            }
            if let port = args.int("relay_port") {
                var relay = (pairs.first { $0.key == "relay" }?.value.fields) ?? []
                if let index = relay.firstIndex(where: { $0.key == "port" }) {
                    relay[index] = JSON.Field("port", .number(Double(port)))
                } else {
                    relay.append(JSON.Field("port", .number(Double(port))))
                }
                setNested("relay", JSON(relay.map { ($0.key, $0.value) }))
            }
            if let user = args.string("relay_user") {
                var relay = (pairs.first { $0.key == "relay" }?.value.fields) ?? []
                if let index = relay.firstIndex(where: { $0.key == "user" }) {
                    relay[index] = JSON.Field("user", .string(user))
                } else {
                    relay.append(JSON.Field("user", .string(user)))
                }
                setNested("relay", JSON(relay.map { ($0.key, $0.value) }))
            }

            document = JSON(pairs.map { ($0.key, $0.value) })
            try bridge.writeJSON(document, to: bridge.connectionFile)

            var result: [(String, JSON)] = [("saved", .string(bridge.connectionFile.path))]
            if args.bool("apply") ?? true {
                let applied = try? runner.vpn(["apply"], timeout: 180)
                result.append(("apply", .string(applied?.combined.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")))
            }
            return ToolOutput(JSON(result).rendered())
        }
    }

    // MARK: Applying and observing

    private static func applyTool(_ runner: Runner) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_apply",
            title: "تنظیمات را اعمال کن",
            description: """
            Validate the config and apply it. If the active exit or the ports changed, this \
            reconnects the tunnel and the connection drops for a moment. Routes alone never need it.
            """,
            schema: schema([])
        ) { _ in
            ToolOutput(describe(try runner.vpn(["apply"], timeout: 180)))
        }
    }

    private static func trafficTool(_ router: RouterProbe) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_traffic",
            title: "ترافیک زنده",
            description: "Read the router's live totals and per-domain traffic. Needs router mode to be running.",
            schema: schema([
                ("window", number("How many seconds back to count domains (default 600).", minimum: 1, maximum: 86_400)),
                ("limit", number("How many domains to return (default 20).", minimum: 1, maximum: 500)),
            ]),
            readOnly: true
        ) { raw in
            let args = Args(raw)
            let window = args.int("window") ?? 600
            let limit = args.int("limit") ?? 20
            let status = try router.get("/v1/status")
            let domains = try router.get("/v1/domains?window=\(window)")
            let top = Array((domains.arrayValue ?? []).prefix(limit))
            return ToolOutput(JSON([
                ("status", status),
                ("domains", .array(top)),
            ]).rendered())
        }
    }

    private static func connectionsTool(_ router: RouterProbe) -> ToolDefinition {
        ToolDefinition(
            name: "gozar_connections",
            title: "اتصال‌های باز",
            description: "List the router's recent connections with their route, bytes and state.",
            schema: schema([
                ("limit", number("How many connections to return (default 50).", minimum: 1, maximum: 500)),
            ]),
            readOnly: true
        ) { raw in
            let args = Args(raw)
            let limit = args.int("limit") ?? 50
            return ToolOutput(try router.get("/v1/connections?limit=\(limit)").rendered())
        }
    }

    private static func guideTool() -> ToolDefinition {
        ToolDefinition(
            name: "gozar_guide",
            title: "راهنمای گذر",
            description: """
            Read a Gozar skill: how routing works, how exits and subscriptions work, how connection \
            settings work, or what to do when something is broken. Read "overview" first.
            """,
            schema: schema([
                ("topic", choice("Which skill to read.", ["overview", "routes", "exits", "connection", "troubleshooting"])),
            ], required: ["topic"]),
            readOnly: true
        ) { raw in
            let args = Args(raw)
            let topic = try args.require("topic")
            guard let skill = Skills.named(topic) else {
                throw Fault("unknown topic: \(topic)", hint: "use one of: \(Skills.all.map(\.id).joined(separator: ", "))")
            }
            return ToolOutput(skill.markdown)
        }
    }

    // MARK: Helpers

    static func describe(_ result: CommandResult) -> String {
        let text = result.combined.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return result.ok ? "done" : "failed with exit code \(result.code)" }
        return text
    }
}

/// Runs the two Gozar binaries the way the app does, and keeps their errors readable.
struct Runner {
    let bridge: Bridge

    init(bridge: Bridge) {
        self.bridge = bridge
    }

    func gozarctlJSON(_ arguments: [String], timeout: TimeInterval = 60) throws -> JSON {
        let result = try bridge.gozarctl(arguments, timeout: timeout)
        let text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !result.ok {
            let message = result.combined.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = try? JSON(parsing: text), let error = parsed["error"]?.string {
                throw Fault(error)
            }
            throw Fault(message.isEmpty ? "gozarctl failed with exit code \(result.code)" : message)
        }
        guard !text.isEmpty else { return .null }
        return (try? JSON(parsing: text)) ?? .string(text)
    }

    func vpn(_ arguments: [String], timeout: TimeInterval = 180) throws -> CommandResult {
        let result = try bridge.vpn(arguments, timeout: timeout)
        guard result.ok else {
            let message = result.combined.trimmingCharacters(in: .whitespacesAndNewlines)
            throw Fault(message.isEmpty ? "vpn \(arguments.first ?? "") failed with exit code \(result.code)" : message)
        }
        return result
    }

    func storeSSHPassword(id: String, password: String) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["add-generic-password", "-U", "-s", "gozar-ssh", "-a", id, "-w", password]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
