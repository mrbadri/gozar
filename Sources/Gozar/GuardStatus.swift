import Foundation
import GozarCore

struct GuardInfo: Equatable, Sendable {
    enum TunnelHealth: String, Sendable {
        case stalled, reconnecting
    }

    struct Session: Equatable, Sendable {
        let generation: String
        let zone: String
        let ip: String
    }

    var port: Int?
    var session: Session?
    var generation: String?
    var watchdogRestarts = 0
    var lastSyncAt: Date?
    var tunnelHealth: TunnelHealth?

    var sessionMatches: Bool {
        guard let session, let generation else { return false }
        return session.generation == generation
    }

    static func read(_ paths: StatePaths) -> GuardInfo {
        var info = GuardInfo()
        if let data = try? Data(contentsOf: paths.routerInfo),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let port = object["guarded_proxy_port"] as? Int, port > 0 {
            info.port = port
        }
        if info.port == nil,
           let text = try? String(contentsOf: paths.guardedPort, encoding: .utf8),
           let port = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), port > 0 {
            info.port = port
        }
        if let text = try? String(contentsOf: paths.protectionSession, encoding: .utf8) {
            let parts = text.split(separator: "\n").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            if parts.count >= 3, !parts[0].isEmpty, !parts[2].isEmpty {
                info.session = Session(generation: parts[0], zone: parts[1], ip: parts[2])
            }
        }
        if let text = try? String(contentsOf: paths.tunnelGeneration, encoding: .utf8) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { info.generation = value }
        }
        let healthFile = paths.stateDir.appendingPathComponent("tunnel-health")
        if let text = try? String(contentsOf: healthFile, encoding: .utf8) {
            let parts = text.split(separator: "\n")
            if parts.count == 2, let health = TunnelHealth(rawValue: String(parts[1])),
               info.generation == String(parts[0]) || (info.generation == nil && health == .reconnecting) {
                info.tunnelHealth = health
            }
        }
        if let attributes = try? FileManager.default.attributesOfItem(atPath: paths.protectionSession.path),
           let date = attributes[.modificationDate] as? Date {
            info.lastSyncAt = date
        }
        info.readLogTail(paths.sshLog)
        return info
    }

    private mutating func readLogTail(_ url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return }
        let window: UInt64 = 1024 * 1024
        try? handle.seek(toOffset: size > window ? size - window : 0)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return }
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n")
        where line.contains("tunnel watchdog: forwarding is dead") {
            watchdogRestarts += 1
        }
    }
}

enum GuardCheck: Equatable, Sendable {
    case idle
    case running
    case open(code: Int, ms: Double)
    case blocked
    case failed(String)
}
