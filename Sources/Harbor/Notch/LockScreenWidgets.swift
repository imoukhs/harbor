import AppKit
import SwiftUI

/// Widgets on the lock screen (now playing with lyrics, battery, timer), display-only.
@MainActor
final class LockScreenWidgetsController {
    private let panel = FloatingPanel(level: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2))
    private var locked = false

    init(player: NowPlaying, battery: BatteryMonitor, timer: NotchTimer) {
        panel.contentView = NSHostingView(rootView: LockWidgetsView(player: player, battery: battery, timer: timer))
        // Takes clicks so the player's buttons work on the lock screen.
        panel.ignoresMouseEvents = false
        panel.alphaValue = 0
        panel.setFrame(CGRect(x: 0, y: 0, width: 10, height: 10), display: false)
        panel.orderFrontRegardless()
        LockScreenSpace.attach(panel)
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in self?.setLocked(true) }
        }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in self?.setLocked(false) }
        }
    }

    private func setLocked(_ on: Bool) {
        locked = on
        guard on, AppSettings.shared.lockWidgetsEnabled else {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 }) {
                MainActor.assumeIsolated { if !self.locked { self.panel.setFrame(CGRect(x: 0, y: 0, width: 10, height: 10), display: false) } }
            }
            return
        }
        // Fetch weather and Bluetooth batteries first (a second or two), then lay out, size, place and show.
        Task { @MainActor [weak self] in
            let s = AppSettings.shared
            if s.lockWidgetWeather { await WeatherService.shared.refreshIfStale() }
            if s.lockWidgetDevices { await BluetoothBatteries.shared.refresh() }
            guard let self, self.locked, let screen = NSScreen.main, let host = self.panel.contentView else { return }
            let size = host.fittingSize
            let f = screen.frame
            // Just under the lock screen clock; how far down is adjustable in Settings.
            let top = f.height * AppSettings.shared.lockWidgetsTop
            self.panel.setFrame(CGRect(x: f.midX - size.width / 2, y: f.maxY - top - size.height,
                                       width: size.width, height: size.height), display: true)
            self.panel.alphaValue = 0
            self.panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; self.panel.animator().alphaValue = 1 }, completionHandler: nil)
        }
    }

    /// Shows the widgets on the desktop for a few seconds (Settings preview and testing).
    func preview() {
        locked = true
        setLocked(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.setLocked(false) }
    }
}

/// Apple's widget sizes on the lock screen: a small square, and a medium one two squares wide.
enum LockSize {
    static let unit: CGFloat = 158
    static let gap: CGFloat = 16
    static var wide: CGFloat { unit * 2 + gap }
}

struct LockWidgetsView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var timer: NotchTimer
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        HStack(alignment: .top, spacing: LockSize.gap) {
            if settings.lockWidgetMusic && player.hasTrack {
                LockNowPlaying(player: player, lyrics: player.lyrics)
            }
            if settings.lockWidgetWeather { LockWeather() }
            LockBatteries(battery: battery,
                          showMac: settings.lockWidgetBattery && battery.hasBattery,
                          showDevices: settings.lockWidgetDevices)
            if timer.isRunning { LockTimer(timer: timer) }
        }
        .padding(24)
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }
}

/// Frosted glass widget, like the ones macOS puts on the lock screen.
struct LockCard<Content: View>: View {
    var width: CGFloat = LockSize.unit
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        content
            .padding(15)
            .frame(width: width, height: LockSize.unit, alignment: .topLeading)
            .foregroundStyle(.white)
            .background(
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.white.opacity(0.07)))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
            )
            .clipShape(shape)
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
    }
}

/// Secondary text the way Apple's widgets dim it.
private extension View {
    func secondary() -> some View { foregroundStyle(.white.opacity(0.62)) }
}

private struct LockControl: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.white.opacity(hovering ? 1 : 0.9))
                .frame(width: size + 22, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Now playing (medium)

private struct LockNowPlaying: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var lyrics: LyricsService

    var body: some View {
        LockCard(width: LockSize.wide) {
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                let e = player.elapsed(at: ctx.date)
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Spacer(minLength: 0)
                    if !player.isBrowser && player.duration > 0 {
                        if let line = lyrics.line(at: e) {
                            Text(line)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(1)
                                .id(line)
                                .transition(.opacity)
                                .animation(.easeOut(duration: 0.25), value: line)
                                .padding(.bottom, 6)
                        }
                        progress(e)
                        Spacer(minLength: 0)
                    }
                    controls
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Group {
                if let art = player.artwork {
                    Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Rectangle().fill(Color.white.opacity(0.14))
                        Image(systemName: "music.note").font(.system(size: 20, weight: .medium)).secondary()
                    }
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(player.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(player.isBrowser ? (player.player ?? "") : player.artist)
                    .font(.system(size: 13)).secondary().lineLimit(1)
            }
            Spacer(minLength: 0)
            if let id = player.sourceBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 20, height: 20)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(height: 48)
    }

    private func progress(_ e: Double) -> some View {
        VStack(spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.2))
                    Capsule().fill(Color.white.opacity(0.9))
                        .frame(width: max(4, g.size.width * min(1, e / player.duration)))
                }
            }
            .frame(height: 4)
            HStack {
                Text(formatClock(e))
                Spacer()
                Text("-" + formatClock(max(0, player.duration - e)))
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .secondary()
        }
    }

    private var controls: some View {
        HStack(spacing: 18) {
            LockControl(symbol: "backward.fill", size: 17) { player.send("previous track") }
            LockControl(symbol: player.isBrowser ? "playpause.fill" : (player.isPlaying ? "pause.fill" : "play.fill"),
                        size: 24) { player.send("playpause") }
            LockControl(symbol: "forward.fill", size: 17) { player.send("next track") }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Weather (small)

struct LockWeather: View {
    @ObservedObject var weather = WeatherService.shared

    var body: some View {
        if let w = weather.now {
            LockCard {
                VStack(alignment: .leading, spacing: 0) {
                    Text(w.place.components(separatedBy: ",").first ?? w.place)
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("\(Int(w.temperature.rounded()))°")
                        .font(.system(size: 42, weight: .regular))
                        .padding(.top, -2)
                    Spacer(minLength: 0)
                    Image(systemName: WeatherService.symbol(w.code, day: w.isDay))
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 15))
                        .padding(.bottom, 3)
                    Text(WeatherService.condition(w.code)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Text("H:\(Int(w.high.rounded()))° L:\(Int(w.low.rounded()))°")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                }
            }
        }
    }
}

// MARK: - Batteries (small for the Mac alone, medium with devices)

private struct LockBatteries: View {
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var bluetooth = BluetoothBatteries.shared
    let showMac: Bool
    let showDevices: Bool

    struct Item: Identifiable {
        let id: String
        let symbol: String
        let level: Int
        let charging: Bool
    }

    private var items: [Item] {
        var out: [Item] = []
        if showMac { out.append(Item(id: "mac", symbol: "laptopcomputer", level: battery.level, charging: battery.charging)) }
        if showDevices {
            for d in bluetooth.devices {
                let buds = [d.left, d.right].compactMap { $0 }
                if let low = buds.min() { out.append(Item(id: d.name, symbol: d.symbol, level: low, charging: false)) }
                if let c = d.caseLevel {
                    let pro = d.name.lowercased().contains("pro")
                    out.append(Item(id: d.name + " case",
                                    symbol: pro ? "airpodspro.chargingcase.wireless.fill" : "airpods.chargingcase.fill",
                                    level: c, charging: false))
                }
                if let m = d.main { out.append(Item(id: d.name, symbol: d.symbol, level: m, charging: false)) }
            }
        }
        return Array(out.prefix(4))
    }

    var body: some View {
        let list = items
        if list.count == 1, let one = list.first {
            LockCard {
                VStack(spacing: 6) {
                    BatteryRing(item: one, size: 88, line: 8, icon: 30)
                    percent(one, size: 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if !list.isEmpty {
            LockCard(width: LockSize.wide) {
                HStack(spacing: 0) {
                    ForEach(list) { item in
                        VStack(spacing: 8) {
                            BatteryRing(item: item, size: 58, line: 5.5, icon: 21)
                            percent(item, size: 14)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func percent(_ item: Item, size: CGFloat) -> some View {
        HStack(spacing: 2) {
            if item.charging { Image(systemName: "bolt.fill").font(.system(size: size * 0.7, weight: .bold)) }
            Text("\(item.level)%")
        }
        .font(.system(size: size, weight: .semibold).monospacedDigit())
    }
}

private struct BatteryRing: View {
    let item: LockBatteries.Item
    let size: CGFloat
    let line: CGFloat
    let icon: CGFloat

    var body: some View {
        let color: Color = item.level <= 20 && !item.charging ? .red : .green
        ZStack {
            Circle().stroke(Color.white.opacity(0.16), lineWidth: line)
            Circle().trim(from: 0, to: CGFloat(item.level) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil) == nil ? "battery.100" : item.symbol)
                .font(.system(size: icon, weight: .regular))
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Timer (small)

private struct LockTimer: View {
    @ObservedObject var timer: NotchTimer

    var body: some View {
        LockCard {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let left = timer.remaining(at: ctx.date)
                let text = formatClock(left)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Image(systemName: "timer")
                        Text("Timer")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
                    Spacer(minLength: 0)
                    ZStack {
                        Circle().stroke(Color.orange.opacity(0.22), lineWidth: 7)
                        Circle().trim(from: 0, to: timer.total > 0 ? CGFloat(left / timer.total) : 1)
                            .stroke(Color.orange, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(text)
                            .font(.system(size: text.count > 5 ? 15 : 20, weight: .semibold).monospacedDigit())
                    }
                    .frame(width: 92, height: 92)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}
