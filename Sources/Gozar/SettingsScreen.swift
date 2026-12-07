import AppKit
import Foundation
import GozarCore
import SwiftUI

struct SettingsScreen: View {
    let app: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isCompactWindow) private var compact
    @State private var draft: ConnectionDraft
    @State private var savedDraft: ConnectionDraft
    @State private var original: Data?
    @State private var configError: String?
    @State private var vpnPath: String
    @State private var grafanaURL: String
    @State private var token = ""
    @State private var ip = ""
    @State private var password = false
    @State private var confirmReset = false
    @State private var confirmForget = false
    @State private var syncTimezone = false
    @State private var protectedDomains = ""
    @State private var savedProtection: ProtectionSettings?
    @State private var protectionError: String?

    init(app: AppModel) {
        self.app = app
        let loaded = try? app.loadDraft()
        let initial = loaded?.draft ?? ConnectionDraft()
        _draft = State(initialValue: initial)
        _savedDraft = State(initialValue: initial)
        _original = State(initialValue: loaded?.original)
        _vpnPath = State(initialValue: app.vpnPath)
        _grafanaURL = State(initialValue: app.grafanaURL)
    }

    var body: some View {
        ScreenPage(screen: .settings) {
            Button(L.setup, systemImage: "wand.and.stars") { app.setupPresented = true }
                .buttonStyle(GozarButtonStyle())
                .compactIconOnly(compact)
                .help(L.setup)
                .accessibilityLabel(L.setup)
            Button(L.about, systemImage: "info.circle") { app.about = true }
                .buttonStyle(GozarButtonStyle())
                .compactIconOnly(compact)
                .help(L.about)
                .accessibilityLabel(L.about)
        } content: {
            PageScroll {
                if compact {
                    VStack(spacing: Theme.gap) {
                        relayCard
                        routerCard
                        accessCard
                        protectionCard
                        integrationCard
                        mcpCard
                        startupCard
                    }
                } else {
                    HStack(alignment: .top, spacing: Theme.gap) {
                        VStack(spacing: Theme.gap) {
                            relayCard
                            routerCard
                            accessCard
                        }
                        .frame(maxWidth: .infinity)
                        VStack(spacing: Theme.gap) {
                            protectionCard
                            integrationCard
                            mcpCard
                            startupCard
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .task(id: app.settingsRevision) {
            guard !app.snapshot else { return }
            do {
                let settings = try app.loadDraft()
                if draft == savedDraft || draft == settings.draft || configError != nil {
                    draft = settings.draft
                    savedDraft = settings.draft
                    original = settings.original
                }
                configError = nil
            } catch {
                configError = error.localizedDescription
            }
            do {
                let settings = try app.loadProtection()
                if savedProtection == nil || savedProtection?.domains == domainList && savedProtection?.syncTimezone == syncTimezone ||
                    settings.domains == domainList && settings.syncTimezone == syncTimezone {
                    syncTimezone = settings.syncTimezone
                    protectedDomains = settings.domains.joined(separator: "\n")
                }
                savedProtection = settings
                protectionError = nil
            } catch {
                protectionError = error.localizedDescription
            }
        }
        .sheet(isPresented: $password) {
            SingleInputSheet(title: L.changePassword, initial: "", allowsEmpty: false, secure: true, submit: app.savePassword)
        }
        .confirmationDialog(L.resetHostKey, isPresented: $confirmReset, titleVisibility: .visible) {
            Button(L.reset, role: .destructive, action: app.resetHostKey).accessibilityLabel(L.resetHostKey)
            Button(L.cancel, role: .cancel) {}.accessibilityLabel(L.cancel)
        } message: { Text(L.confirmResetHostKey) }
        .confirmationDialog(L.forgetPassword, isPresented: $confirmForget, titleVisibility: .visible) {
            Button(L.forgetPassword, role: .destructive, action: app.forgetPassword).accessibilityLabel(L.forgetPassword)
            Button(L.cancel, role: .cancel) {}.accessibilityLabel(L.cancel)
        } message: { Text(L.confirmForget) }
    }

    private var protectionCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 11) {
                SectionHeading(title: L.protection, symbol: "shield.lefthalf.filled") {
                    if !domainList.isEmpty {
                        Text(L.domainCount(domainList.count))
                            .font(Theme.type(.caption, .semibold))
                            .foregroundStyle(Theme.vpn)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Theme.vpn.opacity(0.14), in: Capsule())
                    }
                }
                LabeledSwitch(title: L.syncTimezoneWithExit, isOn: $syncTimezone, snapshot: app.snapshot)
                    .disabled(app.working || !domainList.isEmpty)

                HStack {
                    Text(L.addGroup).font(Theme.type(.callout, .semibold))
                    Spacer(minLength: 4)
                    Button(L.manageGroups, systemImage: "square.stack.3d.up") {
                        app.groupsPresented = true
                    }
                    .buttonStyle(GozarButtonStyle())
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(app.groups) { group in
                            let allIncluded = !group.domains.isEmpty && group.domains.allSatisfy(domainList.contains)
                            Button {
                                if allIncluded {
                                    let removeSet = Set(group.domains)
                                    protectedDomains = domainList.filter { !removeSet.contains($0) }.joined(separator: "\n")
                                } else {
                                    protectedDomains = (domainList + group.domains.filter { !domainList.contains($0) })
                                        .joined(separator: "\n")
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: allIncluded ? "checkmark.circle.fill" : group.symbol)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(group.name)
                                        .font(Theme.type(.caption, .semibold))
                                    Text(verbatim: "\(group.domains.count)")
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(allIncluded ? .white.opacity(0.85) : .secondary)
                                }
                                .foregroundStyle(allIncluded ? .white : .primary)
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .background(
                                    allIncluded ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.hex(0x18181F)),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule().strokeBorder(allIncluded ? .white.opacity(0.22) : .white.opacity(0.09))
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(app.working || group.domains.isEmpty)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Text(L.protectedDomains).font(Theme.type(.callout, .semibold))
                Group {
                    if app.snapshot {
                        Text(ProtectionSettings.claudeDomains.prefix(4).joined(separator: "\n"))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        TextEditor(text: $protectedDomains).scrollContentBackground(.hidden)
                    }
                }
                    .font(.system(.callout, design: .monospaced))
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(minHeight: 88, maxHeight: 136)
                    .padding(10)
                    .background(Theme.hex(0x111116), in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.10)).allowsHitTesting(false) }
                    .accessibilityLabel(L.protectedDomains)
                    .disabled(app.working)
                    .onChange(of: protectedDomains) { _, _ in
                        if !domainList.isEmpty { syncTimezone = true }
                    }
                Text(L.protectionHint).font(Theme.type(.caption)).foregroundStyle(.secondary)
                if let protectionError {
                    Text(protectionError).font(Theme.type(.caption)).foregroundStyle(.secondary)
                } else if savedProtection?.domains.isEmpty == false {
                    let ready = app.router?.protectionReady == true
                    let label = !app.vpn.proxy ? L.protectionProxyInactive : ready ? L.protectionReady : L.protectionBlocked
                    Label(label, systemImage: ready && app.vpn.proxy ? "shield.checkered" : "exclamationmark.shield")
                        .font(Theme.type(.caption))
                        .foregroundStyle(ready && app.vpn.proxy ? Theme.good : Theme.cisco)
                }
                HStack(spacing: 8) {
                    Button(L.restoreTimezone, systemImage: "clock.arrow.circlepath", action: app.restoreTimezone)
                        .compactIconOnly(compact)
                        .help(L.restoreTimezone)
                    Button(L.syncTimezoneNow, systemImage: "clock.badge.checkmark", action: app.syncTimezone)
                        .compactIconOnly(compact)
                        .help(L.syncTimezoneNow)
                        .disabled(!app.vpn.loop || savedProtection?.syncTimezone != true)
                    Spacer(minLength: 4)
                    Button(L.save, systemImage: "checkmark") {
                        app.saveProtection(syncTimezone: syncTimezone, domains: domainList)
                    }
                    .buttonStyle(GozarButtonStyle(prominent: true))
                    .disabled(app.working || (savedProtection?.domains == domainList && savedProtection?.syncTimezone == syncTimezone))
                }
                .disabled(app.working)
            }
            .buttonStyle(GozarButtonStyle())
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var domainList: [String] {
        protectedDomains.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "،" }).map(String.init)
    }

    private var relayCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(L.localSettings, "network")
                if let configError {
                    Text(configError).font(Theme.type(.callout)).foregroundStyle(.secondary).textSelection(.enabled)
                }
                setting(L.localPort, $draft.localPort)
                Text(L.keepalive).font(Theme.type(.caption, .semibold)).foregroundStyle(.secondary)
                setting(L.interval, $draft.keepaliveInterval)
                setting(L.missed, $draft.keepaliveMissed)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var routerCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(L.routerMode, "point.3.connected.trianglepath.dotted")
                LabeledSwitch(title: L.enabled, isOn: $draft.routerEnabled, snapshot: app.snapshot)
                setting(L.upstreamPort, $draft.upstreamPort).disabled(!draft.routerEnabled)
                setting(L.controlPort, $draft.controlPort).disabled(!draft.routerEnabled)
                Divider()
                HStack {
                    Spacer()
                    Button(L.save, systemImage: "checkmark") { app.saveConnection(draft, original: original) }
                        .buttonStyle(GozarButtonStyle(prominent: true))
                        .accessibilityLabel(L.save)
                        .disabled((draft == savedDraft && !app.snapshot) || app.working || configError != nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var accessCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(L.credentials, "key.horizontal")
                if let exit = app.exits.activeExit {
                    HStack(spacing: 8) {
                        ExitKindBadge(transport: exit.transport)
                        Text(exit.name).font(Theme.type(.callout, .semibold))
                        Technical(exit.endpoint, font: .caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                HStack {
                    Button(L.changePassword, systemImage: "key", action: { password = true })
                        .accessibilityLabel(L.changePassword)
                    Button(L.forgetPassword, systemImage: "trash", action: { confirmForget = true })
                        .accessibilityLabel(L.forgetPassword)
                }
                .buttonStyle(GozarButtonStyle())
                .disabled(app.working || app.exits.activeExit?.kind != .ssh)
                Divider()
                FieldRow(title: L.tryBox) {
                    HStack(spacing: 6) {
                        TextEntry(title: L.alternateIP, text: $ip, placeholder: "203.0.113.24", snapshot: app.snapshot)
                            .onSubmit(tryBox)
                        IconAction(title: L.tryBox, symbol: "arrow.turn.up.left", action: tryBox)
                            .disabled(ip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || app.working)
                    }
                }
                HStack {
                    Button(L.backToNormal, systemImage: "arrow.counterclockwise", action: app.backToNormal)
                        .accessibilityLabel(L.backToNormal)
                    Button(L.resetHostKey, action: { confirmReset = true }).accessibilityLabel(L.resetHostKey)
                }
                .buttonStyle(GozarButtonStyle())
                .disabled(app.working)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var integrationCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(L.grafana, "chart.xyaxis.line")
                setting(L.grafanaURL, $grafanaURL)
                FieldRow(title: L.grafanaToken) {
                    TextEntry(title: L.grafanaToken, text: $token, placeholder: app.hasToken ? "••••••••••••••" : L.grafanaToken,
                              snapshot: app.snapshot, secure: true)
                        .onSubmit(saveGrafana)
                }
                HStack {
                    Label(app.hasToken ? L.tokenSaved : L.tokenMissing, systemImage: app.hasToken ? "lock.fill" : "key")
                        .font(Theme.type(.caption)).foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    Link(destination: Guide.url) { Text(L.tokenGuide) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.routeInk(.vpn, in: colorScheme))
                        .font(Theme.type(.caption))
                        .accessibilityLabel(L.tokenGuide)
                    Button(L.save, action: saveGrafana)
                        .buttonStyle(GozarButtonStyle())
                        .accessibilityLabel(L.save)
                        .disabled((grafanaURL == app.grafanaURL && token.isEmpty) || app.working)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var mcpCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(L.mcpTitle, "point.3.connected.trianglepath.dotted")
                Text(L.mcpHint).font(Theme.type(.caption)).foregroundStyle(.secondary)
                FieldRow(title: L.mcpAddress) {
                    HStack(spacing: 6) {
                        Technical(AppResources.mcpServerPath, font: .caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                        IconAction(title: L.mcpCopyAddress, symbol: "document.on.document") {
                            copy(AppResources.mcpServerPath, L.mcpCopyAddress)
                        }
                    }
                }
                FieldRow(title: L.mcpCommand) {
                    HStack(spacing: 6) {
                        Technical(AppResources.mcpCommand, font: .caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                        IconAction(title: L.mcpCopyCommand, symbol: "document.on.document") {
                            copy(AppResources.mcpCommand, L.mcpCopyCommand)
                        }
                    }
                }
                Label(AppResources.mcpAvailable ? L.mcpReady : L.mcpMissing,
                      systemImage: AppResources.mcpAvailable ? "checkmark.seal" : "exclamationmark.triangle")
                    .font(Theme.type(.caption))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func copy(_ value: String, _ what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        app.notify("\(what) — \(L.mcpCopied)")
    }

    private var startupCard: some View {
        @Bindable var model = app
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(L.startupSettings, "gearshape")
                setting(L.vpnPath, $vpnPath)
                LabeledSwitch(title: L.menuRate, isOn: $model.menuRate, snapshot: app.snapshot)
                LabeledSwitch(title: L.launchAtLogin, isOn: Binding(get: { app.loginEnabled }, set: app.setLogin), snapshot: app.snapshot)
                Divider()
                HStack {
                    Spacer()
                    Button(L.save, systemImage: "checkmark", action: savePreferences)
                        .buttonStyle(GozarButtonStyle())
                        .accessibilityLabel(L.save)
                        .disabled(vpnPath == app.vpnPath || app.working)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func setting(_ title: String, _ value: Binding<String>) -> some View {
        FieldRow(title: title) {
            TextEntry(title: title, text: value, snapshot: app.snapshot)
        }
    }

    private func tryBox() { app.tryBox(ip.trimmingCharacters(in: .whitespacesAndNewlines)) }

    private func savePreferences() {
        if app.savePreferences(path: vpnPath, grafana: app.grafanaURL) { vpnPath = app.vpnPath }
    }

    private func saveGrafana() {
        guard app.savePreferences(path: app.vpnPath, grafana: grafanaURL) else { return }
        grafanaURL = app.grafanaURL
        if !token.isEmpty, app.saveToken(token) {
            token = ""
        }
    }
}

struct FieldRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(Theme.type(.callout))
                .foregroundStyle(.secondary)
                .frame(width: 126, alignment: .leading)
                .accessibilityHidden(true)
            content
                .frame(maxWidth: .infinity)
        }
    }
}

struct SingleInputSheet: View {
    let title: String
    let allowsEmpty: Bool
    let technical: Bool
    let secure: Bool
    let submit: (String) -> Bool
    @State private var value: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(title: String, initial: String, allowsEmpty: Bool, technical: Bool = true,
         secure: Bool = false, submit: @escaping (String) -> Bool) {
        self.title = title
        self.allowsEmpty = allowsEmpty
        self.technical = technical
        self.secure = secure
        self.submit = submit
        _value = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(Theme.headline)
            TextEntry(title: title, text: $value, technical: technical, secure: secure)
                .focused($focused)
                .onSubmit(commit)
            HStack {
                Spacer()
                Button(L.cancel, role: .cancel) { dismiss() }.accessibilityLabel(L.cancel)
                Button(L.save, action: commit)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel(L.save)
                    .disabled(!valid)
            }
        }
        .padding(22)
        .frame(width: 395)
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear { focused = true }
    }

    private var valid: Bool { allowsEmpty || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func commit() {
        guard valid, submit(value) else { return }
        value = ""
        dismiss()
    }
}
