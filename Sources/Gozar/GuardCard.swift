import GozarCore
import SwiftUI

struct GuardCard: View {
    let app: AppModel

    private var info: GuardInfo? { app.guardInfo }

    private var ready: Bool? { app.router?.protectionReady }

    private var statusText: String {
        guard app.router != nil else { return L.guardUnknown }
        guard let ready else { return L.guardDisabled }
        return ready ? L.guardOpen : L.guardClosed
    }

    private var statusColor: Color {
        guard app.router != nil, let ready else { return .secondary }
        return ready ? Theme.good : Theme.failed
    }

    private var tunnel: ProbeStat? { app.probe("tunnel") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: L.guardTitle, symbol: "lock.shield") {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(statusText)
                        .font(Theme.type(.caption, .semibold))
                        .foregroundStyle(statusColor)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(L.guardTitle + " · " + statusText)
            }
            Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 9) {
                GridRow {
                    sessionReadout
                    zoneReadout
                    portReadout
                }
                GridRow {
                    tunnelReadout
                    watchdogReadout
                }
            }
            .frame(maxWidth: .infinity)
            if app.router != nil, ready == nil {
                Text(L.guardOffHint)
                    .font(Theme.type(.caption2))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button(L.guardTest, systemImage: "bolt.horizontal") {
                    app.runGuardCheck()
                }
                .buttonStyle(GozarButtonStyle())
                .disabled(app.guardCheck == .running)
                checkResult
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if let info, info.session != nil, !info.sessionMatches {
                    Label(L.guardSessionStale, systemImage: "clock.arrow.circlepath")
                        .font(Theme.type(.caption))
                        .foregroundStyle(Theme.cisco)
                }
            }
        }
    }

    private var sessionReadout: some View {
        readout(L.guardSession) {
            if let session = info?.session {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Technical(session.ip, font: .callout.weight(.medium))
                        Image(systemName: info?.sessionMatches == true ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(info?.sessionMatches == true ? Theme.good : Theme.cisco)
                            .help(info?.sessionMatches == true ? L.guardSessionCurrent : L.guardSessionStale)
                    }
                    if let at = info?.lastSyncAt {
                        Text(L.guardSyncedAt + " " + Fmt.clock(at))
                            .font(Theme.type(.caption2))
                            .foregroundStyle(.tertiary)
                    }
                }
            } else {
                Technical("—")
            }
        }
    }

    private var zoneReadout: some View {
        readout(L.guardZone) {
            Technical(info?.session?.zone ?? "—", font: .callout.weight(.medium))
        }
    }

    private var portReadout: some View {
        readout(L.guardPort) {
            Technical(info?.port.map { String($0) } ?? "—", font: .callout.weight(.medium))
        }
    }

    private var tunnelReadout: some View {
        readout(L.guardTunnel) {
            if let tunnel {
                HStack(spacing: 5) {
                    Technical(Fmt.milliseconds(tunnel.lastMs), font: .callout.weight(.medium))
                    if tunnel.loss > 0 {
                        Text("·").foregroundStyle(.tertiary)
                        Text(Fmt.percent(tunnel.loss))
                            .font(Theme.type(.caption))
                            .foregroundStyle(Theme.health(tunnel.lastMs, threshold: 150, loss: tunnel.loss))
                    }
                }
                .foregroundStyle(Theme.health(tunnel.lastMs, threshold: 150, loss: tunnel.loss))
            } else {
                Technical("—")
            }
        }
    }

    private var watchdogReadout: some View {
        readout(L.guardWatchdog) {
            let count = info?.watchdogRestarts ?? 0
            Text(count == 0 ? L.guardWatchdogNone : "\(count) " + L.guardWatchdogTimes)
                .font(Theme.type(.callout, .medium))
                .foregroundStyle(count == 0 ? Color.secondary : Theme.cisco)
                .help(L.guardWatchdogHint)
        }
    }

    @ViewBuilder private var checkResult: some View {
        switch app.guardCheck {
        case .idle:
            EmptyView()
        case .running:
            Text(L.guardTesting)
                .font(Theme.type(.caption))
                .foregroundStyle(.secondary)
        case let .open(code, ms):
            Label(L.guardTestOpen + " · HTTP \(code) · " + Fmt.milliseconds(ms), systemImage: "checkmark.seal.fill")
                .font(Theme.type(.caption))
                .foregroundStyle(Theme.good)
        case .blocked:
            Label(L.guardTestBlocked, systemImage: "xmark.octagon.fill")
                .font(Theme.type(.caption))
                .foregroundStyle(Theme.failed)
        case let .failed(message):
            Label(L.guardTestFailed + " · " + message, systemImage: "exclamationmark.triangle.fill")
                .font(Theme.type(.caption))
                .foregroundStyle(Theme.cisco)
        }
    }

    private func readout(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.type(.caption2))
                .foregroundStyle(.secondary)
            value()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
