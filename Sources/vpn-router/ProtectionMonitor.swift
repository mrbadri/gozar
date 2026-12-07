import Darwin
import Foundation
import GozarCore
import os

// Accessed on router state queue for mutations, with lock-backed fast reads for forwarding.
final class ProtectionMonitor: @unchecked Sendable {
    struct Session: Equatable, Sendable {
        let generation: String
        let zone: String
        let ip: String
    }

    private struct FileStamp: Equatable {
        let mtimeSec: Int
        let mtimeNsec: Int
        let inode: UInt64

        init?(_ path: String, followSymlink: Bool = true) {
            var st = Darwin.stat()
            let rc = followSymlink ? stat(path, &st) : lstat(path, &st)
            guard rc == 0 else { return nil }
            mtimeSec = st.st_mtimespec.tv_sec
            mtimeNsec = st.st_mtimespec.tv_nsec
            inode = UInt64(st.st_ino)
        }
    }

    private struct SessionCache {
        var sessionStamp: FileStamp?
        var genStamp: FileStamp?
        var localtimeStamp: FileStamp?
        var session: Session?
        var lastCheckNs: UInt64 = 0
        var verifiedSession: Session?
        var verifiedAtNs: UInt64 = 0
    }

    private let paths: StatePaths
    private let upstreamPort: UInt16
    private let cache = OSAllocatedUnfairLock(initialState: SessionCache())
    private var verifiedSession: Session?
    private var probedSession: Session?
    private var verifiedAt = DispatchTime(uptimeNanoseconds: 0)
    private var nextProbe = DispatchTime(uptimeNanoseconds: 0)
    private var probing = 0
    private var tryAlternate = false

    init(paths: StatePaths, upstreamPort: UInt16) {
        self.paths = paths
        self.upstreamPort = upstreamPort
    }

    func authorized() -> Session? {
        guard let verifiedSession, DispatchTime.now() < verifiedAt + .seconds(15),
              currentSession() == verifiedSession else { return nil }
        return verifiedSession
    }

    func isAuthorizedFast(expected: Session) -> Bool {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let quick = cache.withLock { state -> Bool? in
            guard let verified = state.verifiedSession,
                  verified == expected,
                  nowNs < state.verifiedAtNs &+ 15_000_000_000 else {
                return false
            }
            if nowNs &- state.lastCheckNs < 100_000_000 {
                return state.session == verified
            }
            return nil
        }
        if let quick { return quick }
        return currentSession() == expected
    }

    func tick(queue: DispatchQueue) {
        guard let session = currentSession() else {
            verifiedSession = nil
            probedSession = nil
            nextProbe = .now()
            cache.withLock { $0.verifiedSession = nil; $0.verifiedAtNs = 0 }
            return
        }
        let now = DispatchTime.now()
        if probedSession != session {
            probedSession = session
            nextProbe = now          // a new session is verified right away
        }
        // A saturated exit can hold one probe for its whole timeout while the
        // 15 s authorization window runs out. Keep a few probes in flight, a
        // couple of seconds apart, so one of them completes inside that window
        // instead of closing the Kill Switch under a burst of protected traffic.
        guard now >= nextProbe, probing < 4 else { return }
        nextProbe = now + .seconds(3)
        probing += 1
        let useAlternate = tryAlternate && (verifiedSession != session || now >= verifiedAt + .seconds(8))
        tryAlternate.toggle()
        let port = upstreamPort
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ip = Self.exitIP(port: port, useAlternate: useAlternate)
            queue.async { [weak self] in
                guard let self else { return }
                self.probing -= 1
                // A late probe from the old tunnel must not revoke the new one.
                guard self.currentSession() == session else { return }
                if ip == session.ip {
                    let verifiedAt = DispatchTime.now()
                    self.verifiedSession = session
                    self.verifiedAt = verifiedAt
                    self.nextProbe = verifiedAt + .seconds(4)
                    let nowNs = verifiedAt.uptimeNanoseconds
                    self.cache.withLock { state in
                        state.verifiedSession = session
                        state.verifiedAtNs = nowNs
                    }
                }
                // A miss on an unchanged session is a slow exit, not a leak:
                // keep the last verification and let its 15 s window expire.
            }
        }
    }

    private func currentSession() -> Session? {
        let sStamp = FileStamp(paths.protectionSession.path)
        let gStamp = FileStamp(paths.tunnelGeneration.path)
        let lStamp = FileStamp("/etc/localtime", followSymlink: false)
        let nowNs = DispatchTime.now().uptimeNanoseconds

        let cachedHit = cache.withLock { state -> (hit: Bool, session: Session?) in
            if sStamp == state.sessionStamp && gStamp == state.genStamp && lStamp == state.localtimeStamp {
                state.lastCheckNs = nowNs
                return (true, state.session)
            }
            return (false, nil)
        }
        if cachedHit.hit { return cachedHit.session }

        let parsed = Self.readSession(paths: paths, hasStamps: sStamp != nil && gStamp != nil && lStamp != nil)
        cache.withLock { state in
            state.sessionStamp = sStamp
            state.genStamp = gStamp
            state.localtimeStamp = lStamp
            state.session = parsed
            state.lastCheckNs = nowNs
        }
        return parsed
    }

    private static func readSession(paths: StatePaths, hasStamps: Bool) -> Session? {
        guard hasStamps,
              let file = try? String(contentsOf: paths.protectionSession, encoding: .utf8) else { return nil }
        let parts = file.split(separator: "\n").map(String.init)
        guard parts.count == 3,
              let marker = try? String(contentsOf: paths.tunnelGeneration, encoding: .utf8),
              let link = try? FileManager.default.destinationOfSymbolicLink(atPath: "/etc/localtime"),
              link.hasSuffix("/zoneinfo/" + parts[1]) else { return nil }
        let generation = marker.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: generation) != nil else { return nil }
        // A reconnected transport must verify the exit IP again before it can forward.
        return Session(generation: generation, zone: parts[1], ip: parts[2])
    }

    private static func exitIP(port: UInt16, useAlternate: Bool) -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        let url = useAlternate ? "https://ipinfo.io/ip" : "https://api.ipify.org"
        process.arguments = ["-qfsS", "--max-time", "8", "--noproxy", "", "--socks5-hostname",
                             "127.0.0.1:\(port)", url]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let response = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: response, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
