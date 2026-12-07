import AppKit
import Charts
import GozarCore
import SwiftUI

enum Theme {
    static let vpn = hex(0xFF5A26)
    static let orangeBright = hex(0xFF7B47)
    static let orangeDeep = hex(0xD93D12)
    static let obsidian = hex(0x08080B)
    static let surface = hex(0x141418)
    static let surfaceElevated = hex(0x1D1D23)
    static let blue = hex(0x3B82F6)
    static let cyan = hex(0xFF8A4C)
    static let direct = hex(0x14B8A6)
    static let cisco = hex(0xF59E0B)
    static let good = hex(0x22C55E)
    static let failed = hex(0xF43F5E)
    static let radius: CGFloat = 20
    static let gap: CGFloat = 14
    static let headline = type(.title2, .semibold)
    static let number = type(.largeTitle, .semibold, size: 52).monospacedDigit()
    static let window = Color(nsColor: .windowBackgroundColor)
    static let motion = Animation.spring(response: 0.38, dampingFraction: 0.82)

    static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
              blue: Double(value & 255) / 255)
    }

    static func type(_ role: Font.TextStyle = .body, _ weight: Font.Weight = .regular, size: CGFloat? = nil) -> Font {
        let points: CGFloat = switch role {
        case .largeTitle: 32
        case .title: 28
        case .title2: 24
        case .title3: 19
        case .headline: 16
        case .subheadline, .body: 14
        case .callout: 13
        case .caption: 12
        case .caption2: 11
        default: 12
        }
        let face = switch weight {
        case .medium: "Vazirmatn-Medium"
        case .semibold: "Vazirmatn-SemiBold"
        case .bold: "Vazirmatn-Bold"
        default: "Vazirmatn"
        }
        return .custom(face, size: size ?? points, relativeTo: role)
    }

    static var gradient: LinearGradient {
        LinearGradient(colors: [orangeBright, vpn], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static var warmGlow: RadialGradient {
        RadialGradient(colors: [vpn.opacity(0.32), orangeDeep.opacity(0.08), .clear],
                       center: .center, startRadius: 10, endRadius: 180)
    }

    static func color(_ route: Route) -> Color {
        switch route {
        case .vpn: vpn
        case .direct: direct
        case .cisco: cisco
        }
    }

    static func symbol(_ route: Route) -> String {
        switch route {
        case .vpn: "lock.shield"
        case .direct: "arrow.right"
        case .cisco: "building.2"
        }
    }

    static func routeInk(_ route: Route, in scheme: ColorScheme) -> Color {
        // Maintain the route hues while giving small labels contrast on both materials.
        if scheme == .dark {
            return route == .vpn ? hex(0xFF8359) : color(route)
        }
        return switch route {
        case .vpn: hex(0xC23A0E)
        case .direct: Color(red: 0.02, green: 0.43, blue: 0.38)
        case .cisco: Color(red: 0.55, green: 0.32, blue: 0.04)
        }
    }

    static func health(_ value: Double?, threshold: Double, loss: Double? = nil,
                       redAt: Double? = nil, textOn scheme: ColorScheme? = nil) -> Color {
        let red = scheme == .light ? hex(0xAD163E) : failed
        if let loss, loss >= 0.05 { return red }
        guard let value else { return .gray }
        if redAt.map({ value >= $0 }) ?? (value > threshold * 2) { return red }
        if value >= threshold || (loss ?? 0) >= 0.01 {
            return scheme == .light ? hex(0x925210) : cisco
        }
        return scheme == .light ? hex(0x15723C) : good
    }

    @MainActor
    static func accent(_ app: AppModel) -> Color {
        app.problem ? .orange : app.on || app.connecting ? vpn : .gray
    }
}

struct WindowBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        GeometryReader { area in
            let width = area.size.width
            let height = area.size.height
            let radius = max(width, height) * 0.65
            let opacity = dark ? 0.14 : 0.08
            ZStack {
                LinearGradient(colors: dark ? [Theme.hex(0x070709), Theme.hex(0x0D0D11)] :
                                [Theme.hex(0xF7F8FC), Theme.hex(0xECEEF8)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Theme.vpn.opacity(opacity), .clear],
                               center: UnitPoint(x: 0.72, y: 0.14), startRadius: 10, endRadius: radius)
                RadialGradient(colors: [Theme.orangeDeep.opacity(opacity * 0.85), .clear],
                               center: UnitPoint(x: 0.24, y: 0.82), startRadius: 10, endRadius: radius * 0.9)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .padding(padding)
            .background { GlassSurface() }
            .offset(y: hovering && !reduceMotion ? -2 : 0)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : Theme.motion, value: hovering)
    }
}

struct GlassSurface: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.snapshotRendering) private var snapshot
    var radius: CGFloat = Theme.radius

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let tint = dark ? Color.white : Color.black
        ZStack {
            if !snapshot && !dark { shape.fill(.ultraThinMaterial) }
            shape.fill(.linearGradient(
                colors: dark ? [Theme.hex(0x1B1B21).opacity(0.92), Theme.hex(0x121216).opacity(0.96)] : [.white.opacity(0.75), .white.opacity(0.45)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            shape.strokeBorder(.linearGradient(colors: [tint.opacity(dark ? 0.11 : 0.08),
                                                        tint.opacity(dark ? 0.025 : 0.02)],
                                               startPoint: .top, endPoint: .bottom))
            shape.inset(by: 1).strokeBorder(.linearGradient(colors: [.white.opacity(dark ? 0.05 : 0.65), .clear],
                                                             startPoint: .top, endPoint: .center))
        }
        .shadow(color: .black.opacity(dark ? 0.20 : 0.07), radius: 12, y: 6)
        .allowsHitTesting(false)
    }
}

struct Technical: View {
    let value: String
    var font: Font? = nil

    init(_ value: String, font: Font? = nil) {
        self.value = value
        self.font = font
    }

    var body: some View {
        Text(verbatim: "\u{2066}\(value)\u{2069}")
            .font((font ?? .system(.body, design: .monospaced)).monospaced())
            .monospacedDigit()
            .environment(\.layoutDirection, .leftToRight)
    }
}

struct RouteChip: View {
    let route: Route
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Label(L.route(route), systemImage: Theme.symbol(route))
            .font(Theme.type(.caption, .semibold))
            .foregroundStyle(Theme.routeInk(route, in: colorScheme))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.linearGradient(colors: [Theme.color(route).opacity(0.18), Theme.color(route).opacity(0.08)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing), in: Capsule())
            .overlay { Capsule().strokeBorder(Theme.color(route).opacity(0.35)) }
            .fixedSize()
    }
}

struct HealthDot: View {
    let color: Color
    var size: CGFloat = 7

    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
            .shadow(color: color.opacity(0.40), radius: 18)
            .accessibilityHidden(true)
    }
}

struct SectionHeading<Accessory: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(Theme.type(.callout, .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title).font(Theme.type(.headline, .semibold))
            Spacer(minLength: 4)
            accessory
        }
    }
}

extension SectionHeading where Accessory == EmptyView {
    init(_ title: String, _ symbol: String) {
        self.init(title: title, symbol: symbol) { EmptyView() }
    }
}

struct ScreenPage<Actions: View, Content: View>: View {
    @Environment(\.openAddSite) private var openAddSite
    @Environment(\.isCompactWindow) private var compact
    @Environment(\.toggleWindowExpand) private var toggleExpand
    let screen: Screen
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(screen.title)
                    .font(Theme.type(compact ? .title2 : .largeTitle, .bold, size: compact ? 22 : 30))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                actions
                Button(L.addSite, systemImage: "plus.circle", action: openAddSite)
                    .buttonStyle(GozarButtonStyle())
                    .labelStyle(.iconOnly)
                    .help(L.addSite)
                    .accessibilityLabel(L.addSite)
                if compact {
                    Button(action: toggleExpand) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(GozarButtonStyle(prominent: true))
                    .help(L.expandWindow)
                    .accessibilityLabel(L.expandWindow)
                }
            }
            .padding(.horizontal, compact ? 16 : 24)
            .padding(.top, compact ? 12 : 2)
            .padding(.bottom, compact ? 10 : 14)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension ScreenPage where Actions == EmptyView {
    init(_ screen: Screen, @ViewBuilder content: () -> Content) {
        self.init(screen: screen, actions: { EmptyView() }, content: content)
    }
}

struct PageScroll<Content: View>: View {
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.isCompactWindow) private var compact
    var spacing: CGFloat = Theme.gap
    @ViewBuilder var content: Content

    var body: some View {
        if snapshot {
            GeometryReader { viewport in
                contents
                    .frame(width: viewport.size.width)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: viewport.size.height, alignment: .top)
                    .clipped()
            }
        } else {
            ScrollView { contents }
        }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(.horizontal, compact ? 16 : 24)
            .padding(.top, 6)
            .padding(.bottom, compact ? 96 : 24)
            .frame(maxWidth: 1480)
            .frame(maxWidth: .infinity)
    }
}

struct IconAction: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: symbol).frame(minWidth: 18) }
            .buttonStyle(GozarButtonStyle())
            .accessibilityLabel(title)
            .help(title)
    }
}

struct GozarButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.type(.callout, .medium))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .foregroundStyle(prominent && enabled ? .white : .primary)
            .background(prominent && enabled ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.primary.opacity(0.06)),
                        in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(prominent && enabled ? .white.opacity(0.18) : .primary.opacity(0.09)).allowsHitTesting(false) }
            .shadow(color: prominent && enabled ? Theme.vpn.opacity(0.38) : .clear, radius: 14, y: 4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? configuration.isPressed ? 0.82 : 1 : 0.45)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

private struct SnapshotRendering: EnvironmentKey {
    static let defaultValue = false
}

private struct OpenAddSite: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct IsCompactWindow: EnvironmentKey {
    static let defaultValue = false
}

private struct ToggleWindowExpand: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct IsWindowVisible: EnvironmentKey {
    static let defaultValue = true
}

private struct IsWindowActive: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var snapshotRendering: Bool {
        get { self[SnapshotRendering.self] }
        set { self[SnapshotRendering.self] = newValue }
    }
    var openAddSite: () -> Void {
        get { self[OpenAddSite.self] }
        set { self[OpenAddSite.self] = newValue }
    }
    var isCompactWindow: Bool {
        get { self[IsCompactWindow.self] }
        set { self[IsCompactWindow.self] = newValue }
    }
    var toggleWindowExpand: () -> Void {
        get { self[ToggleWindowExpand.self] }
        set { self[ToggleWindowExpand.self] = newValue }
    }
    var isWindowVisible: Bool {
        get { self[IsWindowVisible.self] }
        set { self[IsWindowVisible.self] = newValue }
    }
    var isWindowActive: Bool {
        get { self[IsWindowActive.self] }
        set { self[IsWindowActive.self] = newValue }
    }
}

struct ActionLabel: View {
    let title: String
    let symbol: String

    init(_ title: String, _ symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View { Label(title, systemImage: symbol).lineLimit(1) }
}

struct TextEntry: View {
    let title: String
    @Binding var text: String
    var placeholder = ""
    var technical = true
    var snapshot = false
    var secure = false
    var icon: String? = nil
    var invalid = false

    @FocusState private var isFocused: Bool
    @State private var revealed = false
    @Environment(\.colorScheme) private var scheme

    private var borderColor: Color {
        if invalid { return Theme.failed.opacity(0.85) }
        if isFocused { return Theme.vpn }
        return scheme == .dark ? .white.opacity(0.10) : .black.opacity(0.12)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isFocused ? Theme.vpn : .secondary)
                    .frame(width: 16)
            }
            Group {
                if snapshot {
                    Text(text.isEmpty ? placeholder : text)
                        .foregroundStyle(text.isEmpty ? .tertiary : .primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if secure && !revealed {
                    SecureField(title, text: $text, prompt: Text(placeholder).foregroundStyle(.tertiary))
                        .textFieldStyle(.plain)
                        .focused($isFocused)
                } else {
                    TextField(title, text: $text, prompt: Text(placeholder).foregroundStyle(.tertiary))
                        .textFieldStyle(.plain)
                        .focused($isFocused)
                        .monospacedDigit()
                }
            }
            .font(technical ? .system(.callout, design: .monospaced) : Theme.type(.callout))
            .environment(\.layoutDirection, technical ? .leftToRight : .rightToLeft)

            if !snapshot && secure {
                Button {
                    revealed.toggle()
                } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(revealed ? L.hidePassword : L.showPassword)
                .accessibilityLabel(revealed ? L.hidePassword : L.showPassword)
            }
            if !snapshot && !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help(L.clear)
                .accessibilityLabel(L.clear)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
        .background(
            scheme == .dark ? Theme.hex(0x111116) : Color.primary.opacity(0.045),
            in: .rect(cornerRadius: 12)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(borderColor, lineWidth: isFocused || invalid ? 1.5 : 1)
                .allowsHitTesting(false)
        }
        .shadow(color: isFocused ? Theme.vpn.opacity(0.22) : .clear, radius: 10, y: 2)
        .animation(.easeOut(duration: 0.16), value: isFocused)
        .animation(.easeOut(duration: 0.16), value: invalid)
        .accessibilityLabel(title)
    }
}

struct LabeledSwitch: View {
    let title: String
    @Binding var isOn: Bool
    var snapshot = false
    var labelVisible = true

    var body: some View {
        if snapshot {
            if labelVisible {
                HStack(spacing: 12) {
                    Text(title).font(Theme.type(.callout))
                    Spacer(minLength: 0)
                    painted
                }
                .accessibilityLabel(title)
            } else {
                painted.accessibilityLabel(title)
            }
        } else if labelVisible {
            Toggle(title, isOn: $isOn).toggleStyle(.switch).accessibilityLabel(title)
        } else {
            Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden().accessibilityLabel(title)
        }
    }

    private var painted: some View {
        Capsule().fill(isOn ? Theme.vpn : Color.secondary.opacity(0.25))
            .frame(width: 34, height: 18)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle().fill(Color(nsColor: .alternateSelectedControlTextColor))
                    .frame(width: 14, height: 14)
                    .padding(.horizontal, 2)
            }
    }
}

struct EmptyMessage: View {
    let title: String
    let symbol: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
                .font(Theme.headline)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
    }
}

struct MetricChart: View {
    let points: [MetricPoint]
    let color: Color
    let axes: Bool
    let axisLabels: Int
    let format: (Double) -> String

    init(_ points: [MetricPoint], color: Color, axes: Bool = false, axisLabels: Int = 3,
         format: @escaping (Double) -> String = Fmt.rate) {
        self.points = points
        self.color = color
        self.axes = axes
        self.axisLabels = axisLabels
        self.format = format
    }

    var body: some View {
        if axes {
            axisChart
        } else {
            sparkline
        }
    }

    private var sparkline: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            let baseY = h - 1
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: baseY))
            baseline.addLine(to: CGPoint(x: w, y: baseY))
            context.stroke(baseline, with: .color(Color.gray.opacity(0.27)), lineWidth: 1)

            guard !points.isEmpty else { return }
            let top = max(1e-9, (points.map(\.value).max() ?? 1) * 1.10)
            let plotW = max(1, w - 4)
            let plotH = max(1, h - 3)
            let minTime = points.first!.at.timeIntervalSinceReferenceDate
            let maxTime = points.last!.at.timeIntervalSinceReferenceDate
            let span = maxTime - minTime

            var coords: [CGPoint] = []
            coords.reserveCapacity(points.count)
            for (index, point) in points.enumerated() {
                let xFraction: CGFloat
                if span > 0 {
                    xFraction = CGFloat((point.at.timeIntervalSinceReferenceDate - minTime) / span)
                } else if points.count > 1 {
                    xFraction = CGFloat(index) / CGFloat(points.count - 1)
                } else {
                    xFraction = 1
                }
                let yFraction = CGFloat(min(1, max(0, point.value / top)))
                coords.append(CGPoint(x: 2 + xFraction * plotW, y: baseY - yFraction * plotH))
            }
            if coords.count == 1 {
                coords.insert(CGPoint(x: 2, y: coords[0].y), at: 0)
            }

            var linePath = Path()
            linePath.move(to: coords[0])
            for i in 1..<coords.count {
                let prev = coords[i - 1]
                let curr = coords[i]
                let mid = CGPoint(x: (prev.x + curr.x) / 2, y: (prev.y + curr.y) / 2)
                linePath.addQuadCurve(to: mid, control: prev)
            }
            if let last = coords.last {
                linePath.addLine(to: last)
            }

            var areaPath = linePath
            areaPath.addLine(to: CGPoint(x: coords.last!.x, y: baseY))
            areaPath.addLine(to: CGPoint(x: coords[0].x, y: baseY))
            areaPath.closeSubpath()

            context.fill(
                areaPath,
                with: .linearGradient(
                    Gradient(colors: [color.opacity(0.35), color.opacity(0)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: baseY)
                )
            )
            context.stroke(
                linePath,
                with: .color(color),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private var axisChart: some View {
        let top = max(1e-9, (points.map(\.value).max() ?? 1) * 1.10)
        return Chart {
            RuleMark(y: .value("Baseline", 0)).foregroundStyle(Color.gray.opacity(0.27))
            ForEach(points) { point in
                AreaMark(x: .value("Time", point.at), y: .value("Value", point.value))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", point.at), y: .value("Value", point.value))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(color)
            }
        }
        .chartYScale(domain: 0...top)
        .chartXScale(range: .plotDimension(padding: 2))
        .chartXAxis {
            AxisMarks(values: timeMarks) { value in
                AxisValueLabel(centered: false, anchor: .top, collisionResolution: .greedy) {
                    if let at = value.as(Date.self) {
                        Technical(Fmt.clock(at), font: .caption2)
                            .foregroundStyle(.primary.opacity(0.72))
                            .fixedSize()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, top / 2, top]) { value in
                AxisValueLabel {
                    if let number = value.as(Double.self) { Technical(format(number), font: .caption2).foregroundStyle(.primary.opacity(0.72)) }
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private var timeMarks: [Date] {
        guard let first = points.first?.at, let last = points.last?.at, first < last else { return [] }
        let interval = last.timeIntervalSince(first)
        if interval < 60 { return [first.addingTimeInterval(interval / 2)] }
        // Keep label centers inside the plot so narrow inspector charts never clip a timestamp.
        let fractions = axisLabels == 2 ? [0.19, 0.81] : [0.16, 0.5, 0.84]
        return fractions.map { first.addingTimeInterval(interval * $0) }
    }
}

struct RouteActions: View {
    let app: AppModel
    let domain: String
    var allowCopy = true

    var body: some View {
        Button(L.sendViaVPN, systemImage: Theme.symbol(.vpn)) { app.changeRoute(domain, to: .vpn) }.accessibilityLabel(L.sendViaVPN)
        Button(L.sendDirect, systemImage: Theme.symbol(.direct)) { app.changeRoute(domain, to: .direct) }.accessibilityLabel(L.sendDirect)
        Button(L.sendCisco, systemImage: Theme.symbol(.cisco)) { app.changeRoute(domain, to: .cisco) }.accessibilityLabel(L.sendCisco)
        Divider()
        Button(L.removeFromRules, systemImage: "minus.circle") { app.changeRoute(domain, to: nil) }.accessibilityLabel(L.removeFromRules)
        if allowCopy {
            Button(L.copyName, systemImage: "document.on.document") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(domain, forType: .string)
            }
            .accessibilityLabel(L.copyName)
        }
    }
}

struct OrbitalWaveRing: View {
    let active: Bool
    let connecting: Bool
    let problem: Bool
    var size: CGFloat = 260
    var animate = true
    @Environment(\.isWindowVisible) private var isWindowVisible
    @Environment(\.isWindowActive) private var isWindowActive

    var body: some View {
        let shouldAnimate = animate && isWindowVisible && isWindowActive && (active || connecting)
        TimelineView(.animation(minimumInterval: connecting ? 1.0 / 18 : 1.0 / 12, paused: !shouldAnimate)) { timeline in
            let t = shouldAnimate ? timeline.date.timeIntervalSinceReferenceDate : 1.2
            Canvas { context, canvasSize in
                drawRings(context: context, canvasSize: canvasSize, time: t)
            }
            .frame(width: size, height: size)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawRings(context: GraphicsContext, canvasSize: CGSize, time t: Double) {
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let baseRadius = min(canvasSize.width, canvasSize.height) * 0.34
        let speed: Double = connecting ? 2.4 : (active ? 1.15 : 0.45)
        let rings = 4
        let dotsPerRing = 36
        let baseColor: Color = problem ? Theme.cisco : ((active || connecting) ? Theme.vpn : Theme.orangeDeep)
        let baseAlpha: Double = (active || connecting) ? 0.80 : 0.35
        let baseAmp: Double = (active || connecting) ? 8.5 : 5.0
        let baseDot: Double = (active || connecting) ? 2.2 : 1.7

        for ring in 0..<rings {
            let ringFraction = Double(ring) / Double(max(1, rings - 1))
            let ringRadius = baseRadius + CGFloat(ring) * (size * 0.044)
            let alpha = baseAlpha * (1.0 - ringFraction * 0.48)
            let amplitude = baseAmp * (0.6 + ringFraction * 0.65)
            let dotSize = CGFloat(baseDot * (1.0 - ringFraction * 0.25))

            var ringPath = Path()
            for i in 0..<dotsPerRing {
                let angle = (Double(i) / Double(dotsPerRing)) * .pi * 2
                let wave1 = sin(angle * 4 + t * speed + Double(ring) * 0.65)
                let wave2 = cos(angle * 7 - t * speed * 0.8 + Double(ring) * 0.4)
                let r = ringRadius + CGFloat((wave1 * 0.65 + wave2 * 0.35) * amplitude)
                let x = center.x + cos(angle) * r
                let y = center.y + sin(angle) * r
                ringPath.addEllipse(in: CGRect(x: x - dotSize / 2, y: y - dotSize / 2, width: dotSize, height: dotSize))
            }
            context.fill(ringPath, with: .color(baseColor.opacity(alpha)))
        }
    }
}

struct ConnectionTimerText: View {
    let since: Date?
    var snapshot = false
    @Environment(\.isWindowVisible) private var isWindowVisible

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0, paused: snapshot || !isWindowVisible)) { context in
            let now = snapshot ? DemoData.reference : context.date
            let elapsed = since.map { max(0, Int(now.timeIntervalSince($0))) } ?? 0
            let h = elapsed / 3600
            let m = (elapsed % 3600) / 60
            let s = elapsed % 60
            Text(verbatim: String(format: "%02d:%02d:%02d", h, m, s))
                .font(.system(size: 26, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Theme.vpn)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}

extension View {
    @ViewBuilder
    func compactIconOnly(_ compact: Bool) -> some View {
        if compact { labelStyle(.iconOnly) }
        else { labelStyle(.titleAndIcon) }
    }
}
