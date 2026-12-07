import Foundation
import Testing
import GozarCore

@Test func claudeDomainsAreValid() throws {
    _ = try ProtectionSettings(
        syncTimezone: true,
        domains: ProtectionSettings.claudeDomains,
        hosts: ProtectionSettings.claudeHosts)
}

@Test func claudeProtectionCoversAnthropicHosts() throws {
    let settings = try ProtectionSettings(
        syncTimezone: true,
        domains: ProtectionSettings.claudeDomains,
        hosts: ProtectionSettings.claudeHosts)
    let engine = try settings.initEngine()
    let hosts = [
        "claude.ai", "api.claude.ai", "downloads.claude.ai",
        "api.anthropic.com", "console.anthropic.com", "mcp-proxy.anthropic.com",
        "frame.claudeusercontent.com", "sandbox.claudemcpcontent.com",
        "claude.site", "claude.app", "claude.dev", "claude.new", "clau.de", "anthropic.dev",
        "claudeacademy.com", "chatbotclaude.com", "claudepages.dev", "claudestudio.com",
        "claudemcpclient.com", "ant.dev", "antspace.dev", "anthropic.team",
        "anthropic.auth0.com", "anthropic-com.ghost.io", "anthropic.com.cdn.cloudflare.net",
        "servd-anthropic-website.b-cdn.net",
        "intercom.io", "intercomcdn.com", "intercomassets.com", "intercom-messenger.com",
        "hcaptcha.com", "challenges.cloudflare.com", "withpersona.com", "yoti.com",
        "r.stripe.com", "siftscience.com", "fcmtoken.googleapis.com",
        "statsigapi.net", "usefathom.com",
        "cdn.growthbook.io",
        "us5.datadoghq.com", "http-intake.logs.us5.datadoghq.com",
        "browser-intake-us5.datadoghq.com", "browser-intake-us3.datadoghq.com",
        "browser-intake-ap1.datadoghq.com", "browser-intake-ap2.datadoghq.com",
        "browser-intake-ddog-gov.com",
        "us.sentry.io", "o1158394.ingest.us.sentry.io",
        "34.8.1.2", "160.79.104.5", "153.61.208.1", "153.61.224.1",
    ]
    for host in hosts {
        #expect(engine.match(host)?.rule.name == "Kill switch", "\(host) must be protected")
    }
    #expect(engine.match("example.com") == nil)
    #expect(engine.match("api.datadoghq.com") == nil, "only Claude's Datadog intake hosts are protected")
    #expect(engine.match("8.8.8.8") == nil)
}

@Test func oldProtectionFileStillDecodes() throws {
    let old = #"{"syncTimezone":true,"domains":["claude.ai"]}"#
    let settings = try JSONDecoder().decode(ProtectionSettings.self, from: Data(old.utf8))
    #expect(settings.hosts.isEmpty)
    #expect(settings.domains == ["claude.ai"])
}

@Test func antigravityProtectionCoversItsDomains() throws {
    let settings = try ProtectionSettings(
        syncTimezone: true,
        domains: ProtectionSettings.antigravityDomains,
        hosts: [])
    let engine = try settings.initEngine()
    for host in [
        "antigravity.google", "www.antigravity.google", "antigravity.google.com",
        "cloudcode-pa.googleapis.com", "daily-cloudcode-pa.googleapis.com",
        "aiplatform.googleapis.com", "generativelanguage.googleapis.com",
        "aicode.googleapis.com", "businessaicode.googleapis.com",
        "cloudworkstations.googleusercontent.com", "foo.cloudworkstations.dev",
        "accounts.google.com", "oauth2.googleapis.com", "www.googleapis.com",
    ] {
        #expect(engine.match(host)?.rule.name == "Kill switch", "\(host) must be protected")
    }
    #expect(engine.match("example.com") == nil)
}
