import AppKit
import IOKit
import SwiftUI

/// What the menu bar panel can ask the app to do.
struct MenuPanelActions {
    var openPane: (SettingsPane) -> Void
    var launcher: () -> Void
    var clipboard: () -> Void
    var close: () -> Void
}

enum PanelTab: String, CaseIterable, Identifiable {
    case keepAwake, controls, system, battery, ports, tools, power
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .keepAwake: "cup.and.heat.waves.fill"
        case .controls: "switch.2"
        case .system: "cpu"
        case .battery: "battery.75percent"
        case .ports: "point.3.connected.trianglepath.dotted"
        case .tools: "wrench.and.screwdriver.fill"
        case .power: "power"
        }
    }

    var title: String {
        switch self {
        case .keepAwake: "Keep Awake"
        case .controls: "Controls"
        case .system: "System"
        case .battery: "Battery"
        case .ports: "Local Servers"
        case .tools: "Tools"
        case .power: "Power"
        }
    }

    var tint: Color {
        switch self {
        case .keepAwake: .orange
        case .controls: .indigo
        case .system: .green
        case .battery: .mint
        case .ports: .blue
        case .tools: .pink
        case .power: .red
        }
    }
}

/// The panel that drops from Harbor's menu bar icon: a strip of tools, one card each, Settings and Quit.
struct MenuPanelView: View {
    let actions: MenuPanelActions
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var updater = Updater.shared
    @AppStorage("menuPanelTab") private var tabRaw = PanelTab.keepAwake.rawValue
    @Namespace private var strip
    @State private var hovered: PanelTab?

    private var tabs: [PanelTab] {
        PanelTab.allCases.filter { $0 != .keepAwake || settings.keepAwakeEnabled }
    }
    private var tab: PanelTab {
        let t = PanelTab(rawValue: tabRaw) ?? .controls
        return tabs.contains(t) ? t : (tabs.first ?? .controls)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let release = updater.available { updateBanner(release.version) }
            header
            tabStrip
            VStack(alignment: .leading, spacing: 8) {
                Text(tab.title.uppercased())
                    .font(.system(size: 9.5, weight: .bold)).tracking(0.6).foregroundStyle(.secondary)
                    .padding(.leading, 2)
                card
                    .id(tab)
                    .transition(.opacity.combined(with: .offset(y: 4)))
            }
            footer
        }
        .padding(12)
        .frame(width: 320)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: tab)
    }

    // MARK: Pieces

    private func updateBanner(_ version: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill").font(.system(size: 19))
            VStack(alignment: .leading, spacing: 1) {
                Text("Update available").font(.system(size: 11.5, weight: .semibold))
                Text("Harbor \(version)").font(.system(size: 10)).opacity(0.8)
            }
            Spacer()
            Button("Update") { actions.openPane(.about); actions.close() }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.accentColor)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(Capsule().fill(.white))
        }
        .foregroundStyle(.white)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.gradient))
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text("Harbor").font(.system(size: 13, weight: .bold))
                Text(statusLine).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { actions.openPane(.home); actions.close() } label: {
                Image(systemName: "macwindow").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 22)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plain).help("Open Harbor")
        }
    }

    private var statusLine: String {
        var bits: [String] = []
        if KeepAwake.shared.isOn { bits.append("Awake " + KeepAwake.shared.remaining) }
        let servers = PortScanner.shared.servers.filter { !$0.isApp }.count
        if servers > 0 { bits.append("\(servers) server\(servers == 1 ? "" : "s") running") }
        return bits.isEmpty ? "All quiet" : bits.joined(separator: " · ")
    }

    private var tabStrip: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { t in
                let on = t == tab
                Button { tabRaw = t.rawValue } label: {
                    Image(systemName: t.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(on ? AnyShapeStyle(t.tint) : AnyShapeStyle(Color.primary.opacity(hovered == t ? 0.8 : 0.5)))
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(t.tint.opacity(0.16))
                                    .matchedGeometryEffect(id: "panelTab", in: strip)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? t : (hovered == t ? nil : hovered) }
                .help(t.title)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }

    @ViewBuilder private var card: some View {
        switch tab {
        case .keepAwake: KeepAwakeCard()
        case .controls: ControlsCard()
        case .system: SystemCard()
        case .battery: BatteryCard()
        case .ports: PortsCard()
        case .tools: ToolsCard(actions: actions)
        case .power: PowerCard()
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            FooterButton(title: "Settings", symbol: "gearshape") { actions.openPane(.general); actions.close() }
            FooterButton(title: "Quit", symbol: "power") { NSApp.terminate(nil) }
        }
    }
}

// MARK: - Shared bits

struct PanelCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

private struct FooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .frame(maxWidth: .infinity).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(hovering ? 0.1 : 0.05)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct PanelChip: ButtonStyle {
    let lit: Bool
    var tint: Color = .orange
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
            .foregroundStyle(lit ? .white : .primary)
            .frame(maxWidth: .infinity).frame(height: 26)
            .background(Capsule().fill(lit ? tint : Color.primary.opacity(configuration.isPressed ? 0.15 : 0.07)))
    }
}

/// Equal-width columns, rows as tall as their tallest cell. Unlike LazyVGrid it also draws offscreen.
struct ColumnGrid: Layout {
    var columns: Int
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8

    init(columns: Int, rowSpacing: CGFloat = 8) { self.columns = columns; self.rowSpacing = rowSpacing }

    private func cellWidth(_ width: CGFloat) -> CGFloat { (width - spacing * CGFloat(columns - 1)) / CGFloat(columns) }

    private func rowHeights(_ subviews: Subviews, _ w: CGFloat) -> [CGFloat] {
        stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: w, height: nil)).height }.max() ?? 0
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let heights = rowHeights(subviews, cellWidth(width))
        return CGSize(width: width, height: heights.reduce(0, +) + rowSpacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let w = cellWidth(bounds.width)
        let heights = rowHeights(subviews, w)
        var y = bounds.minY
        for (i, v) in subviews.enumerated() {
            let row = i / columns, col = i % columns
            if col == 0, row > 0 { y += heights[row - 1] + rowSpacing }
            v.place(at: CGPoint(x: bounds.minX + CGFloat(col) * (w + spacing), y: y),
                    proposal: ProposedViewSize(width: w, height: heights[row]))
        }
    }
}

// MARK: - Keep Awake

private struct KeepAwakeCard: View {
    @ObservedObject var awake = KeepAwake.shared
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var battery = PanelBattery.shared

    private let chips: [(String, TimeInterval?)] = [("15m", 900), ("30m", 1800), ("1h", 3600), ("2h", 7200),
                                                     ("4h", 4 * 3600), ("8h", 8 * 3600), ("∞", nil)]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            PanelCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(awake.isOn ? "Keeping your Mac awake" : "Your Mac sleeps as usual")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(awake.isOn ? awake.endsText + (awake.until == .distantFuture ? "" : " · \(awake.remaining) left") : "Pick a time to stay awake")
                            .font(.system(size: 10)).foregroundStyle(awake.isOn ? .orange : .secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { awake.isOn }, set: { $0 ? awake.start(nil) : awake.stop() }))
                        .toggleStyle(.switch).labelsHidden().tint(.orange)
                }
                ColumnGrid(columns: 4, rowSpacing: 8) {
                    ForEach(chips, id: \.0) { c in
                        Button(c.0) { awake.start(c.1) }.buttonStyle(PanelChip(lit: awake.isOn && awake.picked == c.1))
                    }
                    Button("+30m") { awake.extend(1800) }
                        .buttonStyle(PanelChip(lit: false))
                        .disabled(!awake.isOn || awake.until == .distantFuture)
                }
                if battery.info.hasBattery, !battery.info.pluggedIn, battery.info.level <= 20, settings.keepAwakeBatteryStop {
                    Label("Battery at \(battery.info.level)%. Keep Awake stops on low battery; plug in to keep going.",
                          systemImage: "battery.25percent")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.orange)
                }
                Divider()
                Toggle("Keep the display on too", isOn: $settings.keepAwakeDisplay).font(.system(size: 11))
                Toggle("Stop when the battery is low", isOn: $settings.keepAwakeBatteryStop).font(.system(size: 11))
            }
        }
        .onAppear { battery.refresh() }
    }
}

// MARK: - Controls

private struct ControlsCard: View {
    @ObservedObject var t = QuickToggles.shared

    var body: some View {
        PanelCard {
            ColumnGrid(columns: 4, rowSpacing: 12) {
                ForEach(QuickToggle.allCases.filter { $0.available(t) }) { k in
                    let on = k.isOn(t)
                    Button { k.run(t) } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                Circle().fill(on ? AnyShapeStyle(k.tint.gradient) : AnyShapeStyle(Color.primary.opacity(0.08)))
                                if k.busy(t) { ProgressView().controlSize(.small) }
                                else {
                                    Image(systemName: k.symbol(t)).font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(on ? .white : .primary)
                                }
                            }
                            .frame(width: 36, height: 36)
                            Text(k.title(t)).font(.system(size: 9, weight: .semibold)).lineLimit(1)
                            Text(k.sub(t) ?? " ").font(.system(size: 8.5)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(k.title(t))
                }
            }
            Text("Desktop and Hidden Files restart Finder to apply.")
                .font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .onAppear { t.refresh() }
    }
}

// MARK: - System

private struct SystemCard: View {
    @ObservedObject var stats = SystemStats.shared

    var body: some View {
        PanelCard {
            Meter(title: "CPU", value: stats.cpu, label: "\(Int((stats.cpu * 100).rounded()))%", tint: .green)
            let mem = Double(stats.memoryUsed) / Double(max(1, stats.memoryTotal))
            Meter(title: "Memory", value: mem,
                  label: String(format: "%.1f of %.0f GB", Double(stats.memoryUsed) / 1_073_741_824, Double(stats.memoryTotal) / 1_073_741_824),
                  tint: .blue)
            HStack(spacing: 18) {
                Label(rate(stats.download), systemImage: "arrow.down.circle.fill").foregroundStyle(.teal)
                Label(rate(stats.upload), systemImage: "arrow.up.circle.fill").foregroundStyle(.purple)
            }
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            if !stats.top.isEmpty {
                Divider()
                Text("Busiest right now").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(stats.top.prefix(4)) { p in
                    HStack(spacing: 8) {
                        if let icon = NSRunningApplication(processIdentifier: p.pid)?.icon {
                            Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                        } else {
                            Image(systemName: "gearshape").frame(width: 16, height: 16).foregroundStyle(.secondary)
                        }
                        Text(p.name).font(.system(size: 10.5)).lineLimit(1)
                        Spacer()
                        Text(String(format: "%.0f%%", p.cpu)).font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .onAppear { stats.start() }
        .onDisappear { stats.stop() }
    }

    private func rate(_ b: Double) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: Int64(b)) + "/s"
    }
}

private struct Meter: View {
    let title: String
    let value: Double
    let label: String
    let tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.system(size: 10.5, weight: .semibold))
                Spacer()
                Text(label).font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill((value > 0.85 ? Color.red : tint).gradient)
                        .frame(width: max(6, g.size.width * min(1, value)))
                        .animation(.easeOut(duration: 0.4), value: value)
                }
            }
            .frame(height: 7)
        }
    }
}

// MARK: - Battery

/// Battery level plus health from the battery controller (cycles, capacity, temperature).
@MainActor
final class PanelBattery: ObservableObject {
    static let shared = PanelBattery()
    struct Info {
        var hasBattery = false
        var level = 100
        var charging = false
        var pluggedIn = false
        var cycles: Int?
        var maxCapacity: Int?       // mAh now
        var designCapacity: Int?    // mAh when new
        var temperature: Double?    // °C
        var minutesLeft: Int?
        var health: Int? {
            guard let m = maxCapacity, let d = designCapacity, d > 0 else { return nil }
            return min(100, Int((Double(m) / Double(d) * 100).rounded()))
        }
    }
    @Published private(set) var info = Info()

    func refresh() { info = Self.read() }

    nonisolated static func read() -> Info {
        var i = Info()
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return i }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let d = props?.takeRetainedValue() as? [String: Any] else { return i }
        let data = d["BatteryData"] as? [String: Any] ?? [:]
        func int(_ k: String) -> Int? { ((d[k] ?? data[k]) as? NSNumber)?.intValue }
        i.hasBattery = (d["BatteryInstalled"] as? Bool) ?? true
        if let cur = int("CurrentCapacity"), let max = int("MaxCapacity"), max > 0 {
            i.level = max <= 100 ? cur : Int((Double(cur) / Double(max) * 100).rounded())
        }
        i.charging = (d["IsCharging"] as? Bool) ?? false
        i.pluggedIn = (d["ExternalConnected"] as? Bool) ?? false
        i.cycles = int("CycleCount")
        i.maxCapacity = int("AppleRawMaxCapacity") ?? (data["NominalChargeCapacity"] as? NSNumber)?.intValue
            ?? (data["FullChargeCapacity"] as? NSNumber)?.intValue
        i.designCapacity = int("DesignCapacity")
        i.temperature = int("Temperature").map { Double($0) / 100 }
        if let t = int(i.charging ? "AvgTimeToFull" : "AvgTimeToEmpty"), t > 0, t <= 10 * 60 { i.minutesLeft = t }
        return i
    }
}

private struct BatteryCard: View {
    @ObservedObject var b = PanelBattery.shared

    var body: some View {
        let i = b.info
        PanelCard {
            if !i.hasBattery {
                Label("This Mac has no battery.", systemImage: "powerplug.fill").font(.system(size: 11.5, weight: .medium))
            } else {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.08), lineWidth: 6)
                        Circle().trim(from: 0, to: Double(i.level) / 100)
                            .stroke(levelColor(i).gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 0) {
                            Text("\(i.level)%").font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                            if i.charging { Image(systemName: "bolt.fill").font(.system(size: 8.5)).foregroundStyle(.yellow) }
                        }
                    }
                    .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(i.charging ? "Charging" : (i.pluggedIn ? "Plugged in, not charging" : "On battery"))
                            .font(.system(size: 11.5, weight: .semibold))
                        if let m = i.minutesLeft {
                            Text(i.charging ? "Full in \(time(m))" : "About \(time(m)) left")
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        if i.level <= 20, !i.pluggedIn {
                            Text("Low battery. Plug in soon.").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.orange)
                        }
                    }
                    Spacer(minLength: 0)
                }
                Divider()
                HStack(spacing: 0) {
                    stat("Health", i.health.map { "\($0)%" } ?? "–")
                    stat("Cycles", i.cycles.map(String.init) ?? "–")
                    stat("Capacity", i.maxCapacity.map { "\($0) mAh" } ?? "–")
                    if let t = i.temperature { stat("Temp", String(format: "%.0f°C", t)) }
                    else { stat("When new", i.designCapacity.map { "\($0) mAh" } ?? "–") }
                }
                if let h = i.health, h < 80 {
                    Text("Capacity is below 80% of new. Apple may suggest a battery service.")
                        .font(.system(size: 9.5)).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { b.refresh() }
    }

    private func levelColor(_ i: PanelBattery.Info) -> Color {
        i.charging ? .green : (i.level <= 20 ? .red : (i.level <= 40 ? .orange : .green))
    }
    private func time(_ m: Int) -> String { m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }
    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 11.5, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Ports

private struct PortsCard: View {
    @ObservedObject var scanner = PortScanner.shared

    var body: some View {
        PanelCard {
            if scanner.shown.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "powerplug").font(.system(size: 15.5)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(scanner.scanned ? "No local servers running" : "Looking…").font(.system(size: 11.5, weight: .semibold))
                        Text("Start a dev server and it shows up here.").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
            } else {
                ForEach(scanner.shown.prefix(6)) { s in
                    HStack(spacing: 10) {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.project ?? s.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            Text(s.project == nil ? "pid \(s.pid)" : s.name).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ForEach(s.ports.prefix(2), id: \.self) { port in
                            Button(":\(String(port))") { NSWorkspace.shared.open(PortScanner.url(port)) }
                                .buttonStyle(.plain)
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit()).foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Color.blue))
                                .help("Open localhost:\(String(port))")
                        }
                        Button { scanner.kill(s) } label: {
                            Image(systemName: "stop.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 22, height: 20).background(Capsule().fill(Color.red.opacity(0.8)))
                        }
                        .buttonStyle(.plain).help("Stop this server")
                    }
                }
                if scanner.shown.count > 6 {
                    Text("+\(scanner.shown.count - 6) more in the notch's Ports page").font(.system(size: 9.5)).foregroundStyle(.secondary)
                }
            }
            if scanner.hiddenCount > 0 {
                Button(scanner.showAll ? "Show dev servers only" : "Also show apps (\(scanner.hiddenCount))") { scanner.showAll.toggle() }
                    .buttonStyle(.plain).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Color.accentColor)
            }
        }
        .onAppear { scanner.start() }
        .onDisappear { scanner.stop() }
    }
}

// MARK: - Tools

private struct ToolsCard: View {
    let actions: MenuPanelActions
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        PanelCard {
            VStack(spacing: 2) {
                if settings.launcherEnabled { row("Launcher", "square.grid.3x3.fill", .orange, "⌥⌘L") { actions.launcher(); actions.close() } }
                if settings.clipboardEnabled { row("Clipboard History", "doc.on.clipboard.fill", .yellow, "⌥⌘V") { actions.clipboard(); actions.close() } }
                if settings.cleanerEnabled { row("Clean My Mac", "sparkles", .cyan, nil) { actions.openPane(.cleaner); actions.close() } }
                if settings.largeFilesEnabled { row("Large Files & Duplicates", "doc.text.magnifyingglass", .purple, nil) { actions.openPane(.largeFiles); actions.close() } }
                if settings.uninstallerEnabled { row("Uninstall Apps", "trash.fill", .red, nil) { actions.openPane(.uninstall); actions.close() } }
                row("Check for Updates", "arrow.triangle.2.circlepath", .blue, nil) {
                    Task { await Updater.shared.check() }
                    actions.openPane(.about); actions.close()
                }
            }
        }
    }

    private func row(_ title: String, _ symbol: String, _ tint: Color, _ key: String?, _ action: @escaping () -> Void) -> some View {
        ToolRow(title: title, symbol: symbol, tint: tint, key: key, action: action)
    }
}

private struct ToolRow: View {
    let title: String
    let symbol: String
    let tint: Color
    let key: String?
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.gradient))
                Text(title).font(.system(size: 11.5, weight: .medium))
                Spacer()
                if let key { Text(key).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(hovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Power

private struct PowerCard: View {
    var body: some View {
        PanelCard {
            ColumnGrid(columns: 3, rowSpacing: 8) {
                PowerTile("Lock", "lock.fill", .gray) { QuickToggles.shared.lockScreen() }
                PowerTile("Screen Off", "display", .indigo) { QuickToggles.shared.sleepDisplay() }
                PowerTile("Sleep", "moon.zzz.fill", .blue) { Power.send("slep") }
                PowerTile("Restart…", "arrow.clockwise", .orange) { Power.send("rrst") }
                PowerTile("Shut Down…", "power", .red) { Power.send("rsdn") }
                PowerTile("Log Out…", "rectangle.portrait.and.arrow.right", .gray) { Power.send("logo") }
            }
            Text("Restart, Shut Down and Log Out ask macOS first, so nothing happens until you confirm.")
                .font(.system(size: 9)).foregroundStyle(.secondary)
        }
    }
}

private struct PowerTile: View {
    let title: String
    let symbol: String
    let tint: Color
    let action: () -> Void
    @State private var hovering = false
    init(_ title: String, _ symbol: String, _ tint: Color, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.tint = tint; self.action = action
    }
    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(hovering ? .white : tint)
                Text(title).font(.system(size: 10, weight: .semibold))
            }
            .frame(maxWidth: .infinity).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hovering ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color.primary.opacity(0.06))))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// Sleep, and the system's own Restart / Shut Down / Log Out dialogs, through loginwindow.
enum Power {
    static func send(_ code: String) {
        let script: String
        switch code {
        case "slep": script = "tell application \"System Events\" to sleep"
        default: script = "tell application \"loginwindow\" to «event aevt\(code)»"
        }
        DispatchQueue.global().async {
            var err: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&err)
        }
    }
}
