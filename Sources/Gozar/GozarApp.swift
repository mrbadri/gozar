import AppKit
import GozarCore
import SwiftUI

@main
enum GozarMain {
    @MainActor
    static func main() {
        AppResources.registerFonts()
        let arguments = CommandLine.arguments.dropFirst()
        if let index = arguments.firstIndex(of: "--snapshot") {
            let next = arguments.index(after: index)
            guard next < arguments.endIndex, !arguments[next].isEmpty else {
                FileHandle.standardError.write(Data("usage: Gozar --snapshot DIR\n".utf8))
                exit(2)
            }
            do {
                let directory = URL(fileURLWithPath: arguments[next], isDirectory: true)
                try Snapshots.write(to: directory)
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
        } else {
            GozarApp.main()
        }
    }
}

@MainActor
struct GozarApp: App {
    @State private var app = AppModel(demo: CommandLine.arguments.contains("--demo"))
    @State private var mainWindow: NSWindow?

    var body: some Scene {
        Window(L.appName, id: "main") {
            Workspace(app: app, onToggleExpand: toggleWindowExpand)
                .frame(minWidth: 380, minHeight: 680)
                .preferredColorScheme(.dark)
                .background {
                    WindowObserver { window, visible, active, closing in
                        if mainWindow !== window { mainWindow = window }
                        app.updateWindowVisibility(visible, active: active)
                        if closing || !window.isVisible && !window.isMiniaturized {
                            NSApp.setActivationPolicy(.accessory)
                        } else if visible {
                            NSApp.setActivationPolicy(.regular)
                        }
                    }
                }
                .onAppear { app.start() }
                .gozarLocale()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 410, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L.addSite) { app.addSitePresented = true }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(app.setupPresented || app.addExitPresented)
                Button(L.addExit) { app.addExitPresented = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(app.setupPresented || app.addSitePresented)
            }
            CommandGroup(after: .windowSize) {
                Button(L.expandWindow) { toggleWindowExpand() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .appInfo) {
                Button(L.about) { app.about = true }
                    .accessibilityLabel(L.about)
            }
        }

        MenuBarExtra {
            MenuPanel(app: app)
                .onAppear { app.start() }
                .modifier(Feedback(app: app, menu: true))
                .gozarLocale()
        } label: {
            MenuIndicator(app: app)
        }
        .menuBarExtraStyle(.window)
    }

    private func toggleWindowExpand() {
        guard let window = mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) else { return }
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let isCompact = window.frame.width < 820
        let targetWidth: CGFloat = isCompact ? min(1220, visible.width - 40) : 410
        let targetHeight: CGFloat = isCompact ? min(820, visible.height - 40) : min(800, visible.height - 40)
        let originX = max(visible.minX, min(visible.maxX - targetWidth, window.frame.midX - targetWidth / 2))
        let originY = max(visible.minY, min(visible.maxY - targetHeight, window.frame.midY - targetHeight / 2))
        let target = NSRect(x: originX, y: originY, width: targetWidth, height: targetHeight)
        window.setFrame(target, display: true, animate: true)
    }
}

enum Screen: String, CaseIterable, Identifiable {
    case overview, live, domains, rules, server, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: L.tabOverview
        case .live: L.tabLive
        case .domains: L.tabDomains
        case .rules: L.tabRules
        case .server: L.tabServer
        case .settings: L.tabSettings
        }
    }

    var symbol: String {
        switch self {
        case .overview: "house.fill"
        case .live: "waveform.path"
        case .domains: "globe"
        case .rules: "point.topleft.down.to.point.bottomright.curvepath"
        case .server: "server.rack"
        case .settings: "gearshape.fill"
        }
    }
}

struct Workspace: View {
    @Bindable var app: AppModel
    var previewScreen: Screen?
    var onToggleExpand: () -> Void = {}

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 820
            let current = previewScreen ?? app.destination

            Group {
                if compact {
                    ZStack(alignment: .bottom) {
                        DetailScreen(app: app, screen: current)
                            .padding(.top, 28)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        FloatingPillDock(selected: current) { target in
                            app.destination = target
                        }
                        .padding(.bottom, 16)
                    }
                } else {
                    HStack(spacing: 0) {
                        WorkspaceSidebar(app: app, screen: current, onCollapse: onToggleExpand)
                        Rectangle().fill(.white.opacity(0.06)).frame(width: 1)
                        DetailScreen(app: app, screen: current)
                            .padding(.top, 30)
                    }
                }
            }
            .environment(\.isCompactWindow, compact)
            .environment(\.toggleWindowExpand, onToggleExpand)
            .environment(\.isWindowVisible, previewScreen != nil || app.windowVisible)
            .environment(\.isWindowActive, previewScreen != nil || app.windowActive)
        }
        .background { WindowBackdrop() }
        .animation(Theme.motion, value: app.destination)
        .modifier(Feedback(app: app))
        .environment(\.openAddSite, { app.addSitePresented = true })
        .sheet(isPresented: $app.setupPresented) { SetupWizard(app: app).gozarLocale() }
        .sheet(isPresented: $app.addExitPresented) { AddExitSheet(app: app).gozarLocale() }
        .sheet(isPresented: $app.addSitePresented) { AddSiteSheet(app: app).gozarLocale() }
        .sheet(isPresented: $app.groupsPresented) { GroupsManagerSheet(app: app).gozarLocale() }
    }
}

private struct FloatingPillDock: View {
    let selected: Screen
    let select: (Screen) -> Void
    @State private var hovering: Screen?

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Screen.allCases) { item in
                let isSelected = item == selected
                Button {
                    select(item)
                } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : .secondary)
                        .frame(width: 40, height: 40)
                        .background {
                            Circle()
                                .fill(isSelected ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.hex(0x212127)))
                        }
                        .overlay {
                            Circle()
                                .strokeBorder(isSelected ? .white.opacity(0.24) : .white.opacity(0.06), lineWidth: 1)
                        }
                        .shadow(color: isSelected ? Theme.vpn.opacity(0.45) : .clear, radius: 10, y: 3)
                        .scaleEffect(hovering == item ? 1.07 : 1)
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 ? item : (hovering == item ? nil : hovering) }
                .help(item.title)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.hex(0x141418).opacity(0.95), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(.linearGradient(colors: [.white.opacity(0.12), .white.opacity(0.03)],
                                            startPoint: .top, endPoint: .bottom))
        }
        .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
    }
}

private struct WorkspaceSidebar: View {
    let app: AppModel
    let screen: Screen
    var onCollapse: () -> Void = {}
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SidebarBrand()
                Button(action: onCollapse) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help(L.collapseWindow)
                .accessibilityLabel(L.collapseWindow)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 22)
            ForEach(Screen.allCases) { item in
                Button {
                    app.destination = item
                } label: {
                    SidebarItem(item: item, selected: item == screen)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(item == screen ? .isSelected : [])
            }
            Spacer(minLength: 15)
            sidebarStatus
        }
        .padding(.horizontal, 15)
        .padding(.top, 34)
        .padding(.bottom, 22)
        .frame(width: 198)
        .background {
            LinearGradient(colors: scheme == .dark ? [.white.opacity(0.035), .clear] : [.white.opacity(0.56), .white.opacity(0.12)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private var sidebarStatus: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    HealthDot(color: app.connecting ? Theme.vpn : app.on ? Theme.good : app.problem ? Theme.failed : .secondary, size: 6)
                    Text(app.connecting ? L.connecting : app.on ? L.connected : app.problem ? L.problem : L.disconnected)
                        .font(Theme.type(.caption, .semibold))
                }
                Text(app.exits.activeExit?.name ?? L.noActiveExit)
                    .font(Theme.type(.callout, .medium)).lineLimit(1)
                HStack(spacing: 8) {
                    Technical("↓ " + Fmt.compactRate(app.totals.rateDown), font: .caption2)
                    Technical("↑ " + Fmt.compactRate(app.totals.rateUp), font: .caption2)
                }
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SidebarItem: View {
    let item: Screen
    let selected: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Label {
            Text(item.title).font(Theme.type(.body, selected ? .bold : .medium))
        } icon: {
            Image(systemName: item.symbol).frame(width: 19)
        }
        .foregroundStyle(selected ? .white : .primary)
        .padding(.horizontal, 13)
        .frame(maxWidth: .infinity, minHeight: 43, alignment: .leading)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 13).fill(Theme.gradient)
                    .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.20)) }
                    .shadow(color: Theme.vpn.opacity(0.4), radius: 18, y: 5)
            } else if hovering {
                RoundedRectangle(cornerRadius: 13).fill(.primary.opacity(0.06))
            }
        }
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : Theme.motion, value: hovering)
    }
}

struct SidebarBrand: View {
    var body: some View {
        HStack(spacing: 9) {
            AppMark(size: 44)
            Text(L.appName)
                .font(Theme.type(.title2, .bold))
            Spacer(minLength: 0)
        }
    }
}

struct AppMark: View {
    let size: CGFloat

    var body: some View {
        Group {
            if let icon = AppResources.icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "shield.lefthalf.filled")
                    .resizable().scaledToFit().padding(10).foregroundStyle(Theme.gradient)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct DetailScreen: View {
    let app: AppModel
    let screen: Screen

    var body: some View {
        Group {
            switch screen {
            case .overview: Overview(app: app)
            case .live: LiveScreen(app: app)
            case .domains: DomainsScreen(app: app)
            case .rules: RulesScreen(app: app)
            case .server: ServersScreen(app: app)
            case .settings: SettingsScreen(app: app)
            }
        }
    }
}

struct WindowObserver: NSViewRepresentable {
    let update: (NSWindow, Bool, Bool, Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe(update: update) }
    func updateNSView(_ nsView: Probe, context: Context) { nsView.update = update }

    @MainActor
    final class Probe: NSView {
        var update: (NSWindow, Bool, Bool, Bool) -> Void
        private var observers: [NSObjectProtocol] = []

        init(update: @escaping (NSWindow, Bool, Bool, Bool) -> Void) {
            self.update = update
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            observers.forEach(center.removeObserver)
            observers.removeAll()
            guard let window else { return }

            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didChangeOcclusionStateNotification,
                         NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                         NSWindow.willCloseNotification] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] note in
                    // The close notification arrives before AppKit updates isVisible.
                    Task { @MainActor in
                        guard let self, let window else { return }
                        let closing = note.name == NSWindow.willCloseNotification
                        let visible = !closing && window.occlusionState.contains(.visible) && !window.isMiniaturized
                        let active = visible && window.isKeyWindow && NSApp.isActive
                        self.update(window, visible, active, closing)
                    }
                })
            }

            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
                observers.append(center.addObserver(forName: name, object: NSApp, queue: .main) { [weak self, weak window] _ in
                    Task { @MainActor in
                        guard let self, let window else { return }
                        let visible = window.isVisible && window.occlusionState.contains(.visible) && !window.isMiniaturized
                        let active = visible && window.isKeyWindow && NSApp.isActive
                        self.update(window, visible, active, false)
                    }
                })
            }

            Task { @MainActor [weak self, weak window] in
                guard let self, let window else { return }
                let visible = window.occlusionState.contains(.visible) && !window.isMiniaturized
                let active = visible && window.isKeyWindow && NSApp.isActive
                self.update(window, visible, active, false)
            }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}

extension View {
    func gozarLocale() -> some View {
        environment(\.layoutDirection, .rightToLeft)
            .environment(\.locale, Locale(identifier: "fa_IR"))
            .font(Theme.type())
            .tint(Theme.vpn)
    }
}

struct Feedback: ViewModifier {
    let app: AppModel
    var menu = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let showWorking = app.working && !(app.connecting && (menu || app.destination == .overview))
        content
            .overlay(alignment: .top) {
                if showWorking || app.toast != nil {
                    HStack(spacing: 9) {
                        if showWorking {
                            ProgressView().controlSize(.small).accessibilityLabel(L.working)
                        } else {
                            Image(systemName: app.toastFailed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(app.toastFailed ? Theme.failed : Theme.good).accessibilityHidden(true)
                        }
                        Text(showWorking ? app.outputLine.isEmpty ? L.working : app.outputLine : app.toast ?? "")
                            .font(Theme.type(.callout, .medium))
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.thickMaterial, in: .rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)).allowsHitTesting(false) }
                    .shadow(color: .black.opacity(0.22), radius: 15, y: 5)
                    .frame(maxWidth: menu ? 290 : 510)
                    .padding(.top, menu ? 8 : 18)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : Theme.motion, value: showWorking)
            .animation(reduceMotion ? nil : Theme.motion, value: app.toast)
            .sheet(isPresented: Binding(get: { app.failure != nil && app.windowVisible != menu }, set: { visible in
                if !visible { app.failure = nil }
            })) {
                ErrorSheet(message: app.failure ?? "")
            }
            .sheet(isPresented: Binding(get: { app.about && !menu }, set: { app.about = $0 })) {
                AboutSheet()
            }
    }
}

private struct ErrorSheet: View {
    let message: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L.error, systemImage: "exclamationmark.triangle").font(Theme.headline)
            Text(L.details).font(Theme.type(.caption)).foregroundStyle(.secondary)
            ScrollView {
                Text(message).font(Theme.type(.callout)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button(L.cancel) { dismiss() }.keyboardShortcut(.defaultAction).accessibilityLabel(L.cancel)
            }
        }
        .padding(22)
        .frame(width: 500, height: 265)
        .gozarLocale()
    }
}

private struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 11) {
            AppMark(size: 96)
            Text(L.appName).font(Theme.headline)
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Technical(version, font: .callout).foregroundStyle(.secondary)
            }
            Button(L.cancel) { dismiss() }.keyboardShortcut(.defaultAction).accessibilityLabel(L.cancel)
        }
        .padding(24)
        .frame(width: 270)
        .gozarLocale()
    }

}
