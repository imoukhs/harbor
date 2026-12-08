import AppKit
import SwiftUI

/// Harbor's home page: what's going on with the Mac, and one-click access to every feature.
struct HomeView: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var cleaner: CleanerModel
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var cleanerSettings = CleanerSettings.shared
    @ObservedObject var keepAwake = KeepAwake.shared
    var actions: HarborActions
    var go: (SettingsPane) -> Void

    private let columns = [GridItem(.adaptive(minimum: 260), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                UpdateBanner()
                VStack(alignment: .leading, spacing: 4) {
                    Text(greeting).font(.system(size: 28, weight: .bold))
                    Text(Date().formatted(date: .complete, time: .omitted)).foregroundStyle(.secondary)
                }

                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    if settings.homeShowStorage { storageCard }
                    if battery.hasBattery && settings.homeShowBattery { batteryCard }
                    if settings.homeShowNowPlaying { nowPlayingCard }
                }

                Text("Features").font(.system(size: 15, weight: .semibold)).padding(.top, 4)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14)], spacing: 14) {
                    FeatureTile(pane: .notch, subtitle: "Music, lyrics, battery and shelf in the notch",
                                isOn: $settings.notchEnabled, open: actions.openNotch, go: go)
                    FeatureTile(pane: .dock, subtitle: "Window previews when hovering the Dock",
                                isOn: $settings.dockPreviewsEnabled, open: nil, go: go)
                    FeatureTile(pane: .switcher, subtitle: settings.switcherShortcut == .commandTab ? "⌘ Tab between every window" : "⌥ Tab between every window",
                                isOn: $settings.switcherEnabled, open: nil, go: go)
                    FeatureTile(pane: .launcher, subtitle: settings.launcherOptionTab ? "⌥ Tab to open your apps" : "⌥⌘L to open your apps",
                                isOn: $settings.launcherEnabled, open: actions.openLauncher, go: go)
                    FeatureTile(pane: .cleaner, subtitle: cleanerSettings.schedule == .off ? "Free up space on your Mac" : "Checks \(cleanerSettings.schedule.label.lowercased())",
                                isOn: $settings.cleanerEnabled, open: { go(.cleaner) }, go: go)
                    FeatureTile(pane: .uninstall, subtitle: "Remove apps and the files they leave behind",
                                isOn: $settings.uninstallerEnabled, open: { go(.uninstall) }, go: go)
                    FeatureTile(pane: .largeFiles, subtitle: "Find big files and duplicate copies",
                                isOn: $settings.largeFilesEnabled, open: { go(.largeFiles) }, go: go)
                    FeatureTile(pane: .general, title: "Keep Awake", symbol: "cup.and.saucer.fill", color: .brown,
                                subtitle: keepAwake.isOn ? "On · \(keepAwake.remaining)" : "Stop your Mac from sleeping",
                                isOn: $settings.keepAwakeEnabled,
                                open: settings.keepAwakeEnabled ? { keepAwake.toggle() } : nil, openTitle: keepAwake.isOn ? "Turn Off" : "Turn On", go: go)
                    FeatureTile(pane: .launcher, title: "Clipboard History", symbol: "doc.on.clipboard.fill", color: .yellow,
                                subtitle: "⌥⌘V for everything you copied",
                                isOn: $settings.clipboardEnabled, open: actions.openClipboard, go: go)
                }
            }
            .padding(28)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .task { if cleaner.phase == .idle { await cleaner.scan() } }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }

    // MARK: Cards

    private var storageCard: some View {
        HomeCard(title: "Storage", symbol: "internaldrive.fill", color: .teal) {
            VStack(alignment: .leading, spacing: 10) {
                DiskSummary()
                HStack {
                    switch cleaner.phase {
                    case .scanning: ProgressView().controlSize(.small); Text("Looking for junk…").foregroundStyle(.secondary)
                    case .ready:
                        let total = cleaner.results.values.reduce(0) { $0 + $1.bytes }
                        Text("\(formatBytes(total)) can be cleaned").fontWeight(.medium)
                    case .done(let freed): Text("Freed \(formatBytes(freed))").fontWeight(.medium)
                    default: Text("Not scanned yet").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if settings.cleanerEnabled { Button("Clean…") { go(.cleaner) }.buttonStyle(.borderedProminent).tint(.teal) }
                }
                .font(.system(size: 13))
            }
        }
    }

    private var batteryCard: some View {
        HomeCard(title: "Battery", symbol: battery.charging ? "bolt.fill" : "battery.75", color: .green) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.1), lineWidth: 7)
                    Circle().trim(from: 0, to: CGFloat(battery.level) / 100)
                        .stroke((battery.level <= 20 && !battery.pluggedIn ? Color.red : .green).gradient,
                                style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(battery.level)%").font(.system(size: 14, weight: .bold).monospacedDigit())
                }
                .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(battery.charging ? "Charging" : battery.pluggedIn ? "Plugged in" : "On battery").fontWeight(.medium)
                    Text(battery.level <= 20 && !battery.pluggedIn ? "Low — plug in soon" : "Healthy level")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var nowPlayingCard: some View {
        HomeCard(title: "Now Playing", symbol: player.platform?.symbol ?? "music.note", color: player.platform?.color ?? .pink) {
            if player.title.isEmpty {
                Text("Nothing playing").foregroundStyle(.secondary).frame(height: 64)
            } else {
                HStack(spacing: 12) {
                    Group {
                        if let art = player.artwork {
                            Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            ZStack {
                                Rectangle().fill((player.platform?.color ?? .pink).gradient)
                                Image(systemName: "music.note").foregroundStyle(.white)
                            }
                        }
                    }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(player.title).fontWeight(.semibold).lineLimit(1)
                        Text(player.isBrowser ? (player.player ?? "") : player.artist)
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing: 14) {
                            Button { player.send("previous track") } label: { Image(systemName: "backward.fill") }
                            Button { player.send("playpause") } label: { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill") }
                            Button { player.send("next track") } label: { Image(systemName: "forward.fill") }
                        }
                        .buttonStyle(.plain).font(.system(size: 14)).padding(.top, 4)
                    }
                }
            }
        }
    }
}

private struct HomeCard<Content: View>: View {
    let title: String
    let symbol: String
    let color: Color
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: symbol).foregroundStyle(color)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}

private struct FeatureTile: View {
    let pane: SettingsPane
    var title: String? = nil
    var symbol: String? = nil
    var color: Color? = nil
    let subtitle: String
    var isOn: Binding<Bool>?
    var open: (() -> Void)?
    var openTitle = "Open"
    var go: (SettingsPane) -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: symbol ?? pane.symbol)
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill((color ?? pane.color).gradient))
                Spacer()
                if let isOn { Toggle("", isOn: isOn).toggleStyle(.switch).labelsHidden().controlSize(.small) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? pane.title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if let open { Button(openTitle, action: open).controlSize(.small) }
                Button("Settings") { go(pane) }.controlSize(.small).buttonStyle(.borderless)
            }
            .disabled(isOn?.wrappedValue == false)
        }
        .opacity(isOn?.wrappedValue == false ? 0.55 : 1)
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(hovering ? 0.08 : 0.05)))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// Free and used space on the startup disk.
struct DiskSummary: View {
    @State private var total: Int64 = 0
    @State private var free: Int64 = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(formatBytes(free)).font(.system(size: 22, weight: .bold))
                Text("free of \(formatBytes(total))").foregroundStyle(.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(LinearGradient(colors: [.teal, .blue], startPoint: .leading, endPoint: .trailing))
                        .frame(width: total > 0 ? g.size.width * CGFloat(total - free) / CGFloat(total) : 0)
                }
            }
            .frame(height: 7)
        }
        .onAppear(perform: refresh)
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in refresh() }
    }

    private func refresh() {
        if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            total = Int64(v.volumeTotalCapacity ?? 0)
            free = v.volumeAvailableCapacityForImportantUsage ?? 0
        }
    }
}
