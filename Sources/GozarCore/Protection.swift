import Foundation

public struct ProtectionSettings: Codable, Equatable, Sendable {
    public static let claudeDomains = [
        "claude.ai", "claude.com", "anthropic.com", "claudeusercontent.com", "claudemcpcontent.com",
        "claude.site", "claude.app", "claude.dev", "claude.new", "clau.de",
        "anthropic.dev", "claude-staging.ai", "anthropic.team",
        "claudeacademy.com", "chatbotclaude.com", "claudepages.dev", "claudestudio.com",
        "claudemcpclient.com", "ant.dev", "antspace.dev",
        "anthropic.auth0.com", "anthropic-com.ghost.io", "anthropic.com.cdn.cloudflare.net",
        "servd-anthropic-website.b-cdn.net",
        "intercom.io", "intercomcdn.com", "intercomassets.com", "intercom-messenger.com",
        "hcaptcha.com", "challenges.cloudflare.com", "withpersona.com", "yoti.com",
        "r.stripe.com", "siftscience.com", "fcmtoken.googleapis.com",
        "statsigapi.net", "usefathom.com",
        "growthbook.io",
        "us5.datadoghq.com", "http-intake.logs.us5.datadoghq.com", "http-intake.logs.datadoghq.com",
        "http-intake.logs.datadoghq.eu", "browser-intake-us5.datadoghq.com",
        "browser-intake-us3.datadoghq.com", "browser-intake-ap1.datadoghq.com",
        "browser-intake-ap2.datadoghq.com", "browser-intake-datadoghq.com",
        "browser-intake-datadoghq.eu", "browser-intake-ddog-gov.com",
        "us.sentry.io", "o1158394.ingest.us.sentry.io",
    ]

    public static let claudeHosts = [
        "34.8.0.0/16", "160.79.104.0/21", "153.61.208.0/20", "153.61.224.0/22",
    ]

    public static let antigravityDomains = [
        "antigravity.google", "antigravity.google.com",
        "antigravity-cli-auto-updater-974169037036.us-central1.run.app",
        "antigravity-ide-auto-updater-974169037036.us-central1.run.app",
        "cloudcode-pa.googleapis.com", "daily-cloudcode-pa.googleapis.com",
        "autopush-cloudcode-pa.sandbox.googleapis.com",
        "preprod-daily-cloudcode-pa.sandbox.googleapis.com",
        "aiplatform.googleapis.com", "generativelanguage.googleapis.com",
        "alkalimakersuiteapplets.pa.googleapis.com",
        "aicode.googleapis.com", "businessaicode.googleapis.com",
        "autopush-aicode.sandbox.googleapis.com", "preprod-aicode.sandbox.googleapis.com",
        "play.googleapis.com", "iamcredentials.googleapis.com", "sts.googleapis.com",
        "cloudshell.googleusercontent.com", "cloudworkstations.googleusercontent.com",
        "accounts.google.com", "oauth2.googleapis.com", "www.googleapis.com",
        "*.cloudworkstations.dev",
    ]

    public static let antigravityRouteDomains = antigravityDomains + [
        "aistudio.google.com", "accounts.google.com", "oauth2.googleapis.com",
        "oauth2.mtls.googleapis.com", "www.googleapis.com", "www.gstatic.com",
        "fonts.gstatic.com", "safebrowsing.googleapis.com", "www.google.com",
        "ogs.google.com", "chat.google.com",
    ]

    public let syncTimezone: Bool
    public let domains: [String]
    public let hosts: [String]

    public init(syncTimezone: Bool = false, domains: [String] = [], hosts: [String] = []) throws {
        guard syncTimezone || (domains.isEmpty && hosts.isEmpty) else {
            throw ConfigError("Protected domains or hosts require time zone sync")
        }
        var seen = Set<String>()
        self.domains = try domains.compactMap { raw in
            let (kind, name) = try RuleEngine.parseDomain(raw)
            guard name.count <= 253, name.split(separator: ".").allSatisfy({ $0.count <= 63 }) else {
                throw ConfigError("Invalid protected domain: \(raw)")
            }
            let domain = kind == .sub ? "*." + name : name
            return seen.insert(domain).inserted ? domain : nil
        }
        var seenHosts = Set<String>()
        self.hosts = try hosts.compactMap { raw in
            let host = raw.trimmingCharacters(in: .whitespaces)
            guard !host.isEmpty, host.range(of: #"\A[A-Za-z0-9.*/:_-]+\z"#, options: .regularExpression) != nil else {
                throw ConfigError("Invalid protected host: \(raw)")
            }
            return seenHosts.insert(host).inserted ? host : nil
        }
        self.syncTimezone = syncTimezone
    }

    private enum CodingKeys: String, CodingKey {
        case syncTimezone, domains, hosts
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            syncTimezone: try values.decode(Bool.self, forKey: .syncTimezone),
            domains: try values.decode([String].self, forKey: .domains),
            hosts: try values.decodeIfPresent([String].self, forKey: .hosts) ?? []
        )
    }

    public func initEngine() throws -> RuleEngine {
        guard !domains.isEmpty || !hosts.isEmpty else { return try RuleEngine(rules: []) }
        return try RuleEngine(rules: [
            Rule(name: "Kill switch", route: .vpn, domains: domains, hosts: hosts),
        ])
    }

    public static func load(at url: URL) throws -> Self {
        if !FileManager.default.fileExists(atPath: url.path) { return try Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}
