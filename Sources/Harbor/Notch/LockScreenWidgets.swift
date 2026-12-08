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

struct LockWidgetsView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var timer: NotchTimer
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if settings.lockWidgetMusic && player.hasTrack {
                LockNowPlaying(player: player, lyrics: player.lyrics)
            }
            VStack(spacing: 14) {
                if settings.lockWidgetWeather { LockWeather() }
                if settings.lockWidgetDevices { LockDevices() }
            }
            VStack(spacing: 14) {
                if settings.lockWidgetBattery && battery.hasBattery { LockBattery(battery: battery) }
                if timer.isRunning { LockTimer(timer: timer) }
            }
        }
        .padding(24)
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }
}

struct LockCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.black.opacity(0.18)))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
            )
            .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
    }
}

private struct LockControl: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(hovering ? 1 : 0.85))
                .frame(width: size + 14, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct LockNowPlaying: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var lyrics: LyricsService

    var body: some View {
        LockCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Group {
                        if let art = player.artwork {
                            Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            ZStack {
                                Rectangle().fill((player.platform?.color ?? .pink).gradient)
                                Image(systemName: player.platform?.symbol ?? "music.note").font(.system(size: 26, weight: .semibold))
                            }
                        }
                    }
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        PlatformBadge(player: player)
                        Text(player.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        Text(player.isBrowser ? (player.player ?? "") : player.artist)
                            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    }
                    .frame(width: 150, alignment: .leading)
                    HStack(spacing: 4) {
                        LockControl(symbol: "backward.fill", size: 14) { player.send("previous track") }
                        LockControl(symbol: player.isBrowser ? "playpause.fill" : (player.isPlaying ? "pause.fill" : "play.fill"),
                                    size: 22) { player.send("playpause") }
                        LockControl(symbol: "forward.fill", size: 14) { player.send("next track") }
                    }
                    .frame(width: 80)
                }
                if !player.isBrowser && player.duration > 0 {
                    TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                        let e = player.elapsed(at: ctx.date)
                        VStack(alignment: .leading, spacing: 8) {
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.18))
                                    Capsule().fill(Color.white).frame(width: max(4, g.size.width * e / player.duration))
                                }
                            }
                            .frame(height: 5)
                            if let line = lyrics.line(at: e) {
                                Text(line)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .lineLimit(2)
                                    .id(line)
                                    .transition(.opacity)
                                    .animation(.easeOut(duration: 0.25), value: line)
                            }
                        }
                    }
                    .frame(width: 316)
                }
            }
            .foregroundStyle(.white)
        }
    }
}

private struct LockBattery: View {
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        LockCard {
            let color: Color = battery.level <= 20 && !battery.pluggedIn ? .red : .green
            ZStack {
                Circle().stroke(Color.white.opacity(0.15), lineWidth: 7)
                Circle().trim(from: 0, to: CGFloat(battery.level) / 100)
                    .stroke(color.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 1) {
                    Image(systemName: battery.charging ? "bolt.fill" : (battery.pluggedIn ? "powerplug.fill" : "battery.75"))
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(color)
                    Text("\(battery.level)%").font(.system(size: 15, weight: .bold).monospacedDigit())
                }
                .foregroundStyle(.white)
            }
            .frame(width: 70, height: 70)
        }
    }
}

private struct LockTimer: View {
    @ObservedObject var timer: NotchTimer

    var body: some View {
        LockCard {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(spacing: 4) {
                    Image(systemName: "timer").font(.system(size: 14, weight: .bold)).foregroundStyle(.orange)
                    Text(formatClock(timer.remaining(at: ctx.date)))
                        .font(.system(size: 16, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                }
                .frame(width: 70, height: 70)
            }
        }
    }
}
