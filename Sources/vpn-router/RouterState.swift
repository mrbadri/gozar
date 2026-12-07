import Darwin
import Foundation
import GozarCore
import Network
import os

private struct ByteCounts {
    var up: UInt64 = 0
    var down: UInt64 = 0
}

final class TrafficCounter: Sendable {
    private let counts = OSAllocatedUnfairLock(initialState: ByteCounts())

    func add(_ count: Int, upload: Bool) {
        counts.withLock {
            if upload { $0.up += UInt64(count) }
            else { $0.down += UInt64(count) }
        }
    }

    fileprivate func snapshot() -> ByteCounts { counts.withLock { $0 } }
}

// All mutable state is confined to queue.
final class RouterState: @unchecked Sendable {
    struct DialTicket {
        let stat: ConnStat
        let allowed: Bool
        let cachedFailure: (reply: UInt8, error: String)?
        let guarded: Bool
        let wasGuardedDisconnectFallback: Bool
        let session: ProtectionMonitor.Session?
    }

    private struct HostPort: Hashable {
        let host: String
        let port: Int
    }

    private struct DirectFailureEntry {
        var consecutiveCount: Int
        var lastFailNs: UInt64
        var blockedUntilNs: UInt64
        var nextNoticeNs: UInt64
        var reply: UInt8
        var error: String
    }

    private struct FastForwardState {
        var guardEnabled = false
        var protectionError = false
        var revokedIDs: Set<Int> = []
        var lastDisconnectCheckNs: UInt64 = 0
        var guardedDisconnect = false
    }

    private struct Active {
        var stat: ConnStat
        let traffic: TrafficCounter
        var lastSeen: Date
        let session: ProtectionMonitor.Session?
        let requiresProtection: Bool
        let wasGuardedDisconnectFallback: Bool
        let revoke: () -> Void

        func snapshot() -> ConnStat {
            let bytes = traffic.snapshot()
            var current = stat
            current.bytesUp = bytes.up
            current.bytesDown = bytes.down
            return current
        }
    }

    private struct Domain {
        var latest: ConnStat
        var lastSeen: Date
        var hosts: [String] = []
        var counts = RouteTotals()
        var latencies: [Double] = []

        mutating func add(_ stat: ConnStat, seen: Date) {
            if seen > lastSeen || (seen == lastSeen && stat.id > latest.id) {
                latest = stat
                lastSeen = seen
            }
            if hosts.count < 20, !hosts.contains(stat.host) { hosts.append(stat.host) }
            counts.connections += 1
            if stat.state == .open { counts.open += 1 }
            if stat.state == .failed { counts.failed += 1 }
            counts.bytesUp += stat.bytesUp
            counts.bytesDown += stat.bytesDown
            counts.rateUp += stat.rateUp
            counts.rateDown += stat.rateDown
            if let ms = stat.connectMs { latencies.append(ms) }
        }

        func snapshot(_ domain: String) -> DomainStat {
            let average = latencies.isEmpty ? nil : latencies.reduce(0, +) / Double(latencies.count)
            let p90 = latencies.isEmpty ? nil : latencies.sorted()[Int(ceil(0.9 * Double(latencies.count))) - 1]
            return DomainStat(
                domain: domain, hosts: hosts.sorted(), route: latest.route, rule: latest.rule,
                connections: counts.connections, open: counts.open, failed: counts.failed,
                bytesUp: counts.bytesUp, bytesDown: counts.bytesDown, rateUp: counts.rateUp, rateDown: counts.rateDown,
                connectMsAvg: average, connectMsP90: p90, lastSeen: lastSeen
            )
        }
    }

    let queue = DispatchQueue(label: "ir.mrbadri.gozar.router.state")
    let startedAt = Date()
    private let store: ConfigStore
    private let log: RouterLog
    private let listenPort: UInt16
    private let upstreamPort: UInt16
    private var rules: RuleEngine
    private var rulesLoadedAt: Date?
    private var rulesError: String?
    private var active: [Int: Active] = [:]
    private var closed = [ConnStat?](repeating: nil, count: 2000)
    private var closedIndex = 0
    private var nextID = 1
    private var totals = RouterTotals()
    // Four cumulative samples span the last three one-second intervals.
    private var samples: [(time: DispatchTime, totals: RouterTotals)] = [(.now(), .init())]
    private var probes: [ProbeStat] = []
    private var upstreamUp = false
    private var ciscoUp = false
    private let protection: ProtectionMonitor
    private var protectedRules: RuleEngine
    private var guardEnabled = false
    private var protectionError: String?
    private let fastForward = OSAllocatedUnfairLock(initialState: FastForwardState())
    private var directFailures: [HostPort: DirectFailureEntry] = [:]
    private var recentFailedNotice: [HostPort: UInt64] = [:]

    var onEvent: ((RouterEvent) -> Void)?

    init(store: ConfigStore, log: RouterLog, listenPort: UInt16, upstreamPort: UInt16) throws {
        self.store = store
        self.log = log
        self.listenPort = listenPort
        self.upstreamPort = upstreamPort
        rules = try RuleEngine(rules: [])
        protectedRules = try RuleEngine(rules: [])
        protection = ProtectionMonitor(paths: store.paths, upstreamPort: upstreamPort)
    }

    func reload() {
        do {
            let settings = try ProtectionSettings.load(at: store.paths.protection)
            protectedRules = try settings.initEngine()
            guardEnabled = !settings.domains.isEmpty || !settings.hosts.isEmpty
            protectionError = nil
        } catch {
            protectionError = error.localizedDescription
        }
        do {
            rules = try RuleEngine(rules: store.loadRoutes().rules)
            rulesLoadedAt = Date()
            rulesError = nil
        } catch {
            rulesError = error.localizedDescription
            RouterLog.logger.error("Could not reload routes")
        }
        let guardOn = guardEnabled
        let hasError = protectionError != nil
        fastForward.withLock { state in
            state.guardEnabled = guardOn
            state.protectionError = hasError
        }
        directFailures.removeAll()
        recentFailedNotice.removeAll()
        revokeBlockedConnections()
    }

    func check(_ host: String) -> RouteCheck {
        if let rule = protectedMatch(host) {
            return RouteCheck(decision: .init(route: .vpn, rule: rule.rule.name, pattern: rule.pattern), ciscoUp: ciscoUp)
        }
        let decision = rules.decide(host, ciscoUp: ciscoUp)
        if guardEnabled && decision.route == .vpn && isGuardedDisconnectPresent() {
            return RouteCheck(decision: .init(route: .direct, rule: decision.rule, pattern: decision.pattern), ciscoUp: ciscoUp)
        }
        return RouteCheck(decision: decision, ciscoUp: ciscoUp)
    }

    private func isGuardedDisconnectPresent() -> Bool {
        var st = Darwin.stat()
        return stat(store.paths.guardedDisconnect.path, &st) == 0
    }

    private func isGuardedDisconnectPresentFast() -> Bool {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let cached = fastForward.withLock { state -> Bool? in
            if nowNs &- state.lastDisconnectCheckNs < 100_000_000 {
                return state.guardedDisconnect
            }
            return nil
        }
        if let cached { return cached }
        let present = isGuardedDisconnectPresent()
        fastForward.withLock { state in
            state.lastDisconnectCheckNs = nowNs
            state.guardedDisconnect = present
        }
        return present
    }

    private func protectedMatch(_ host: String) -> (rule: Rule, pattern: String)? {
        let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return protectedRules.match(name) ?? IPv6Address(name)?.asIPv4.flatMap {
            protectedRules.match($0.debugDescription)
        }
    }

    func setCisco(_ up: Bool) {
        if ciscoUp != up {
            ciscoUp = up
            directFailures.removeAll()
            recentFailedNotice.removeAll()
        }
    }
    func setUpstream(_ up: Bool) { upstreamUp = up }
    func setProbes(_ current: [ProbeStat]) { probes = current }

    func register(
        _ destination: SocksWire.Destination, at acceptedAt: Date, traffic: TrafficCounter,
        requiresProtection: Bool, revoke: @escaping () -> Void
    ) -> DialTicket {
        let protectedHit = protectedMatch(destination.host)
        let rawDecision = rules.decide(destination.host, ciscoUp: ciscoUp)
        let guarded: Bool
        let decision: RouteDecision
        let wasFallback: Bool
        if let protectedHit {
            decision = RouteDecision(route: .vpn, rule: protectedHit.rule.name, pattern: protectedHit.pattern)
            wasFallback = false
            guarded = true
        } else if requiresProtection {
            if rawDecision.route == .vpn {
                decision = RouteDecision(route: .vpn, rule: "Kill switch")
                wasFallback = false
                guarded = true
            } else {
                // Explicit direct/cisco routes (e.g. corporate *.company.example, Iranian sites)
                // must bypass the VPN exit even on the guarded proxy, while still requiring
                // an active verified guard session below.
                decision = rawDecision
                wasFallback = false
                guarded = false
            }
        } else if guardEnabled && rawDecision.route == .vpn && isGuardedDisconnectPresent() {
            decision = RouteDecision(route: .direct, rule: rawDecision.rule, pattern: rawDecision.pattern)
            wasFallback = true
            guarded = false
        } else {
            decision = rawDecision
            wasFallback = false
            guarded = false
        }

        let stat = ConnStat(id: nextID, host: destination.host, port: Int(destination.port),
                            route: decision.route, rule: decision.rule, startedAt: acceptedAt)
        nextID += 1
        let requiresSession = guarded || requiresProtection
        let session = requiresSession && guardEnabled ? protection.authorized() : nil
        let allowed: Bool
        if protectionError != nil {
            allowed = false
        } else if requiresSession {
            allowed = guardEnabled && session != nil && (!guarded || decision.route == .vpn)
        } else {
            allowed = true
        }

        let keyHostPort = HostPort(host: destination.host, port: Int(destination.port))
        let nowNs = DispatchTime.now().uptimeNanoseconds

        if allowed && decision.route == .direct,
           var cached = directFailures[keyHostPort] {
            if nowNs < cached.blockedUntilNs {
                var failedStat = stat
                failedStat.state = .failed
                failedStat.error = cached.error
                failedStat.endedAt = acceptedAt
                totals.direct.connections += 1
                totals.direct.failed += 1
                closed[closedIndex] = failedStat
                closedIndex = (closedIndex + 1) % closed.count
                if nowNs >= cached.nextNoticeNs {
                    cached.nextNoticeNs = nowNs &+ 10_000_000_000
                    directFailures[keyHostPort] = cached
                    log.connection(failedStat)
                    onEvent?(.close(failedStat))
                }
                return DialTicket(
                    stat: failedStat, allowed: true, cachedFailure: (cached.reply, cached.error),
                    guarded: guarded, wasGuardedDisconnectFallback: wasFallback, session: session
                )
            }
        }

        active[stat.id] = Active(stat: stat, traffic: traffic, lastSeen: acceptedAt, session: session,
                                 requiresProtection: guarded, wasGuardedDisconnectFallback: wasFallback, revoke: revoke)
        totals[keyPath: key(for: stat.route)].connections += 1
        let suppressingLog = decision.route == .direct && (directFailures[keyHostPort]?.consecutiveCount ?? 0) >= 2
        if !suppressingLog {
            log.connection(stat)
        }
        return DialTicket(
            stat: stat, allowed: allowed, cachedFailure: nil,
            guarded: guarded, wasGuardedDisconnectFallback: wasFallback, session: session
        )
    }

    func recordDirectFailure(host: String, port: Int, reply: UInt8, error: String) {
        let key = HostPort(host: host, port: port)
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if var existing = directFailures[key] {
            if nowNs &- existing.lastFailNs <= 5_000_000_000 {
                existing.consecutiveCount += 1
            } else {
                existing.consecutiveCount = 1
            }
            existing.lastFailNs = nowNs
            existing.reply = reply
            existing.error = error
            if existing.consecutiveCount >= 2 {
                existing.blockedUntilNs = nowNs &+ 10_000_000_000
                if existing.nextNoticeNs == 0 {
                    existing.nextNoticeNs = nowNs &+ 10_000_000_000
                }
            } else {
                existing.blockedUntilNs = 0
            }
            directFailures[key] = existing
        } else {
            directFailures[key] = DirectFailureEntry(
                consecutiveCount: 1, lastFailNs: nowNs, blockedUntilNs: 0,
                nextNoticeNs: 0, reply: reply, error: error
            )
            if directFailures.count > 256 {
                directFailures = directFailures.filter { nowNs &- $0.value.lastFailNs < 30_000_000_000 }
            }
        }
    }

    func canForward(id: Int) -> Bool {
        guard protectionError == nil, let entry = active[id] else { return false }
        if entry.requiresProtection || protectedMatch(entry.stat.host) != nil {
            return guardEnabled && entry.stat.route == .vpn && entry.session != nil && entry.session == protection.authorized()
        }
        if guardEnabled && entry.stat.route == .direct && check(entry.stat.host).route != .direct {
            return false
        }
        return true
    }

    func canForwardFast(
        id: Int, guarded: Bool, route: Route, wasGuardedDisconnectFallback: Bool,
        session: ProtectionMonitor.Session?
    ) -> Bool {
        let snapshot = fastForward.withLock { state -> (ok: Bool, guardOn: Bool) in
            if state.protectionError || state.revokedIDs.contains(id) {
                return (false, state.guardEnabled)
            }
            return (true, state.guardEnabled)
        }
        guard snapshot.ok else { return false }
        guard snapshot.guardOn else { return true }
        if guarded {
            guard route == .vpn, let session else { return false }
            return protection.isAuthorizedFast(expected: session)
        }
        if wasGuardedDisconnectFallback && !isGuardedDisconnectPresentFast() {
            return false
        }
        return true
    }

    private func revokeBlockedConnections() {
        var revoked: [() -> Void] = []
        var revokedIDs: [Int] = []
        for (id, entry) in active where !canForward(id: id) {
            revokedIDs.append(id)
            revoked.append(entry.revoke)
        }
        if !revokedIDs.isEmpty {
            let ids = revokedIDs
            fastForward.withLock { state in
                for id in ids { state.revokedIDs.insert(id) }
            }
            for fn in revoked { fn() }
        }
    }

    func opened(id: Int, connectMs: Double) {
        guard var entry = active[id] else { return }
        if entry.stat.route == .direct {
            let key = HostPort(host: entry.stat.host, port: entry.stat.port)
            directFailures.removeValue(forKey: key)
            recentFailedNotice.removeValue(forKey: key)
        }
        entry.stat.connectMs = connectMs
        entry.stat.state = .open
        entry.lastSeen = Date()
        active[id] = entry
        totals[keyPath: key(for: entry.stat.route)].open += 1
        onEvent?(.open(entry.stat))
    }

    func finished(id: Int, error: String?) {
        fastForward.withLock { _ = $0.revokedIDs.remove(id) }
        guard let entry = active.removeValue(forKey: id) else { return }
        var stat = entry.snapshot()
        let route = key(for: stat.route)
        if stat.state == .open { totals[keyPath: route].open -= 1 }
        stat.state = error == nil ? .closed : .failed
        stat.error = error
        stat.endedAt = Date()
        stat.rateUp = 0
        stat.rateDown = 0
        totals[keyPath: route].bytesUp += stat.bytesUp
        totals[keyPath: route].bytesDown += stat.bytesDown
        closed[closedIndex] = stat
        closedIndex = (closedIndex + 1) % closed.count

        if error != nil {
            totals[keyPath: route].failed += 1
            let hp = HostPort(host: stat.host, port: stat.port)
            let nowNs = DispatchTime.now().uptimeNanoseconds
            let inFailureBurst = stat.route == .direct && (directFailures[hp]?.consecutiveCount ?? 0) >= 2
            let lastNotice = recentFailedNotice[hp] ?? 0
            if !inFailureBurst || nowNs &- lastNotice >= 10_000_000_000 {
                recentFailedNotice[hp] = nowNs
                if recentFailedNotice.count > 256 {
                    recentFailedNotice = recentFailedNotice.filter { nowNs &- $0.value < 30_000_000_000 }
                }
                log.connection(stat)
                onEvent?(.close(stat))
            }
        } else {
            onEvent?(.close(stat))
        }
    }

    func tick() {
        if guardEnabled { protection.tick(queue: queue) }
        revokeBlockedConnections()
        let at = Date()
        let now = DispatchTime.now()
        let seconds = elapsedMilliseconds(since: samples.last!.time) / 1000
        var updates: [OpenUpdate] = []
        var liveTotals = totals
        for (id, entry) in active {
            var current = entry.snapshot()
            let sent = current.bytesUp - entry.stat.bytesUp
            let received = current.bytesDown - entry.stat.bytesDown
            current.rateUp = Double(sent) / seconds
            current.rateDown = Double(received) / seconds
            let changed = sent != 0 || received != 0
            var updated = entry
            updated.stat = current
            if changed { updated.lastSeen = at }
            active[id] = updated
            if current.state == .open, changed {
                updates.append(OpenUpdate(id: id, bytesUp: current.bytesUp, bytesDown: current.bytesDown,
                                          rateUp: current.rateUp, rateDown: current.rateDown))
            }
            let route = key(for: current.route)
            liveTotals[keyPath: route].bytesUp += current.bytesUp
            liveTotals[keyPath: route].bytesDown += current.bytesDown
        }
        if samples.count == 4 { samples.removeFirst() }
        let oldest = samples[0]
        let span = elapsedMilliseconds(since: oldest.time) / 1000
        for route in [\RouterTotals.vpn, \.direct, \.cisco] {
            totals[keyPath: route].rateUp = Double(liveTotals[keyPath: route].bytesUp - oldest.totals[keyPath: route].bytesUp) / span
            totals[keyPath: route].rateDown = Double(liveTotals[keyPath: route].bytesDown - oldest.totals[keyPath: route].bytesDown) / span
            liveTotals[keyPath: route].rateUp = totals[keyPath: route].rateUp
            liveTotals[keyPath: route].rateDown = totals[keyPath: route].rateDown
        }
        samples.append((now, liveTotals))
        onEvent?(.tick(Tick(at: at, totals: liveTotals, openUpdates: updates)))
    }

    func status() -> RouterStatus {
        var current = totals
        for entry in active.values {
            let bytes = entry.traffic.snapshot()
            let route = key(for: entry.stat.route)
            current[keyPath: route].bytesUp += bytes.up
            current[keyPath: route].bytesDown += bytes.down
        }
        return RouterStatus(
            version: "1", startedAt: startedAt, listenPort: Int(listenPort), upstreamPort: Int(upstreamPort),
            upstreamUp: upstreamUp, ciscoUp: ciscoUp, rulesLoadedAt: rulesLoadedAt, rulesError: protectionError ?? rulesError,
            open: current.vpn.open + current.direct.open + current.cisco.open, total: nextID - 1,
            totals: current, probes: probes, protectionReady: guardEnabled ? protection.authorized() != nil : nil
        )
    }

    func connections(limit: Int) -> [ConnStat] {
        let live = active.values.map { $0.snapshot() }.sorted {
            if $0.state != $1.state { return $0.state == .open }
            return $0.id > $1.id
        }
        if live.count >= limit { return Array(live.prefix(limit)) }
        return live + recentClosed(limit: limit - live.count)
    }

    func domains(window: Int) -> [DomainStat] {
        let cutoff = Date().addingTimeInterval(-Double(window))
        var byDomain: [String: Domain] = [:]
        func add(_ stat: ConnStat, seen: Date) {
            let domain = registrableDomain(stat.host)
            byDomain[domain, default: Domain(latest: stat, lastSeen: seen)].add(stat, seen: seen)
        }
        for entry in active.values { add(entry.snapshot(), seen: entry.lastSeen) }
        for offset in 0..<closed.count {
            guard let stat = closed[(closedIndex - 1 - offset + closed.count) % closed.count] else { break }
            guard let endedAt = stat.endedAt else { continue }
            if endedAt < cutoff { break }
            add(stat, seen: endedAt)
        }
        return byDomain.map { $0.value.snapshot($0.key) }.sorted {
            let left = $0.bytesUp + $0.bytesDown
            let right = $1.bytesUp + $1.bytesDown
            return left == right ? $0.domain < $1.domain : left > right
        }
    }

    private func recentClosed(limit: Int) -> [ConnStat] {
        (0..<limit).compactMap { offset in
            closed[(closedIndex - 1 - offset + closed.count) % closed.count]
        }
    }

    private func key(for route: Route) -> WritableKeyPath<RouterTotals, RouteTotals> {
        switch route {
        case .vpn: return \.vpn
        case .direct: return \.direct
        case .cisco: return \.cisco
        }
    }
}
