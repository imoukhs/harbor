import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Black island with small concave "ears" at the top, like a hardware notch that grew.
struct NotchShape: Shape {
    var ear: CGFloat
    var corner: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, corner) }
        set { ear = newValue.first; corner = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = min(corner, (r.height - ear) / 1.2)
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + ear, y: r.minY + ear), control: CGPoint(x: r.minX + ear, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + ear, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.minX + ear + c, y: r.maxY), control: CGPoint(x: r.minX + ear, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - ear - c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - ear, y: r.maxY - c), control: CGPoint(x: r.maxX - ear, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - ear, y: r.minY + ear))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - ear, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchRootView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var keepAwake = KeepAwake.shared
    @ObservedObject var player: NowPlaying
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var timer: NotchTimer
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var shelf: Shelf
    var openLauncher: () -> Void
    var openSettings: () -> Void

    var body: some View {
        let size = model.size
        let ear = model.earRadius
        ZStack(alignment: .top) {
            NotchShape(ear: ear, corner: model.cornerRadius)
                .fill(Color.black)
                .frame(width: size.width + ear * 2, height: size.height)
                .shadow(color: .black.opacity(model.isOpen ? 0.45 : 0), radius: 18, y: 8)

            Group {
                if model.isOpen {
                    openContent
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                } else {
                    VStack(spacing: 0) {
                        ClosedActivityView(model: model, player: player, battery: battery, timer: timer)
                        if model.lyricStrip && model.activity == .music {
                            LyricStrip(player: player, lyrics: player.lyrics)
                                .frame(height: NotchModel.stripHeight)
                                .transition(.opacity)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .environment(\.colorScheme, .dark)
        .onDrop(of: [.fileURL], isTargeted: $model.dropTargeted) { providers in
            model.tab = .shelf
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in shelf.add([url]) }
                }
            }
            return true
        }
    }

    private var visibleTabs: [NotchTab] { settings.orderedTabs.filter { settings.isShown($0) } }
    @Namespace private var tabSpace

    private var openContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                HeaderButton(symbol: model.showPages ? "chevron.left" : "square.grid.2x2.fill") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        model.showPages.toggle()
                        model.editPages = false
                    }
                }
                .help(model.showPages ? "Back" : "All pages")
                if model.showPages {
                    Text(model.editPages ? "Choose your pages" : "All pages")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.leading, 4)
                        .transition(.opacity)
                } else {
                    TabBar(tabs: visibleTabs, selected: $model.tab, space: tabSpace)
                        .transition(.opacity)
                }
                Spacer()
                if model.showPages {
                    Button(model.editPages ? "Done" : "Edit") {
                        withAnimation(.easeOut(duration: 0.2)) { model.editPages.toggle() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 11).padding(.vertical, 4)
                    .background(Capsule().fill(model.editPages ? Color.accentColor : Color.white.opacity(0.13)))
                    .padding(.trailing, 4)
                }
                if settings.keepAwakeEnabled {
                    HeaderButton(symbol: keepAwake.isOn ? "cup.and.heat.waves.fill" : "cup.and.saucer", action: { keepAwake.toggle() })
                        .foregroundStyle(keepAwake.isOn ? Color.orange : Color.white)
                        .help(keepAwake.isOn ? "Keeping your Mac awake (\(keepAwake.remaining)). Click to stop, right-click for how long." : "Keep your Mac awake. Right-click for how long.")
                        .contextMenu {
                            ForEach(KeepAwake.durations, id: \.label) { d in Button(d.label) { keepAwake.start(d.seconds) } }
                            if keepAwake.isOn { Divider(); Button("Turn Off") { keepAwake.stop() } }
                        }
                }
                if settings.launcherEnabled { HeaderButton(symbol: "square.grid.3x3.fill", action: openLauncher) }
                HeaderButton(symbol: "gearshape.fill", action: openSettings)
            }
            .padding(.horizontal, 20)
            .frame(height: max(model.notchSize.height, 30))

            Group {
                if model.showPages {
                    PagesGrid(model: model)
                } else {
                switch model.tab {
                case .home: HomeTab(player: player, battery: battery)
                case .toggles: TogglesTab()
                case .calendar: CalendarTab()
                case .lyrics: LyricsTab(player: player, lyrics: player.lyrics)
                case .shelf: ShelfTab(shelf: shelf, targeted: model.dropTargeted)
                case .clipboard: ClipboardTab(clipboard: clipboard)
                case .timer: TimerTab(timer: timer)
                case .stats: StatsTab()
                case .ports: PortsTab()
                }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 6)
            .padding(.bottom, 16)
            .frame(maxHeight: .infinity)
        }
        .foregroundStyle(.white)
    }
}

private struct HeaderButton: View {
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(hovering ? 1 : 0.55))
                .frame(width: 26, height: 24)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Closed state live activities

struct ClosedActivityView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var player: NowPlaying
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var timer: NotchTimer

    var body: some View {
        HStack(spacing: 0) {
            left.frame(width: NotchModel.wing)
            Spacer(minLength: 0)
            right.frame(width: NotchModel.wing)
        }
        .frame(height: model.notchSize.height)
        .opacity(model.activity == .none ? 0 : 1)
    }

    @ViewBuilder private var left: some View {
        switch model.activity {
        case .music:
            Group {
                if let art = player.artwork {
                    Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note").foregroundStyle(.pink)
                }
            }
            .frame(width: 22, height: 22)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        case .charging:
            Image(systemName: "bolt.fill").foregroundStyle(.green).font(.system(size: 13, weight: .bold))
        case .timer:
            Image(systemName: "timer").foregroundStyle(.orange).font(.system(size: 13, weight: .bold))
        case .timerDone:
            Image(systemName: "bell.fill").foregroundStyle(.orange).font(.system(size: 13, weight: .bold))
                .symbolEffect(.pulse)
        case .meeting:
            Image(systemName: CalendarService.shared.soon?.meeting != nil ? "video.fill" : "calendar")
                .foregroundStyle(CalendarService.shared.soon?.color ?? .red).font(.system(size: 13, weight: .bold))
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder private var right: some View {
        switch model.activity {
        case .music:
            MusicBars(playing: player.isPlaying)
        case .charging:
            Text("\(battery.level)%").font(.system(size: 12, weight: .semibold)).foregroundStyle(.green)
        case .timer:
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(formatClock(timer.remaining(at: ctx.date)))
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.orange)
            }
        case .timerDone:
            Text("Done").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
        case .meeting:
            TimelineView(.periodic(from: .now, by: 15)) { ctx in
                Text(meetingShort(ctx.date)).font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(CalendarService.shared.soon?.isNow(ctx.date) == true ? .green : .orange)
            }
        case .none:
            EmptyView()
        }
    }
}

@MainActor private func meetingShort(_ now: Date) -> String {
    guard let e = CalendarService.shared.soon else { return "" }
    if e.isNow(now) { return "Now" }
    return "\(max(1, Int(ceil(e.start.timeIntervalSince(now) / 60))))m"
}

struct MusicBars: View {
    let playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<4) { i in
                    let h = playing ? 5 + 9 * abs(sin(t * (3.1 + Double(i) * 0.9) + Double(i))) : 4
                    Capsule().fill(Color.pink.gradient).frame(width: 3, height: h)
                }
            }
            .frame(height: 16)
        }
    }
}

// MARK: - Home

struct HomeTab: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        HStack(spacing: 20) {
            NowPlayingCard(player: player).frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1)
            InfoColumn(battery: battery).frame(width: 178)
        }
    }
}

struct NowPlayingCard: View {
    @ObservedObject var player: NowPlaying

    var body: some View {
        if player.hasTrack {
            HStack(spacing: 14) {
                Group {
                    if let art = player.artwork {
                        Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            LinearGradient(colors: [player.platform?.color ?? .pink, .purple.opacity(0.8)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                            Image(systemName: player.platform?.symbol ?? "music.note").font(.system(size: 30, weight: .semibold))
                        }
                    }
                }
                .frame(width: 92, height: 92)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: (player.platform?.color ?? .pink).opacity(0.3), radius: 12)

                VStack(alignment: .leading, spacing: 3) {
                    PlatformBadge(player: player)
                    Text(player.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if player.isBrowser {
                        Text(player.platform?.isVideo == true ? "Watching in \(player.player ?? "your browser")"
                                                              : "Listening in \(player.player ?? "your browser")")
                            .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    } else {
                        Text(player.artist).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        ProgressScrubber(player: player).padding(.top, 4)
                    }
                    HStack(spacing: 26) {
                        ControlButton(symbol: "backward.fill", size: 15) { player.send("previous track") }
                        ControlButton(symbol: player.isBrowser ? "playpause.fill" : (player.isPlaying ? "pause.fill" : "play.fill"),
                                      size: 22) { player.send("playpause") }
                        ControlButton(symbol: "forward.fill", size: 15) { player.send("next track") }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
                }
            }
        } else {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.08))
                    Image(systemName: "music.note").font(.system(size: 28)).foregroundStyle(.white.opacity(0.4))
                }
                .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Nothing playing").font(.system(size: 15, weight: .semibold))
                    Text("Play something in Music, Spotify or a browser.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                    HStack {
                        PillButton(title: "Music") { open("com.apple.Music") }
                        PillButton(title: "Spotify") { open("com.spotify.client") }
                    }
                }
            }
        }
    }

    private func open(_ bundleID: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}

struct ProgressScrubber: View {
    @ObservedObject var player: NowPlaying

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let elapsed = player.elapsed(at: ctx.date)
            let fraction = player.duration > 0 ? elapsed / player.duration : 0
            VStack(spacing: 3) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.15))
                        Capsule().fill(Color.white).frame(width: max(4, geo.size.width * fraction))
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                        player.seek(to: v.location.x / geo.size.width)
                    })
                }
                .frame(height: 5)
                HStack {
                    Text(formatClock(elapsed))
                    Spacer()
                    Text("-" + formatClock(max(0, player.duration - elapsed)))
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.5))
            }
        }
    }
}

private struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 30, height: 26)
                .scaleEffect(hovering ? 1.12 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.25), value: hovering)
    }
}

struct PillButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.13)))
        }
        .buttonStyle(.plain)
    }
}

struct InfoColumn: View {
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TimelineView(.everyMinute) { ctx in
                VStack(alignment: .leading, spacing: 1) {
                    Text(ctx.date.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                    Text(ctx.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                }
            }
            if AppSettings.shared.notchShowCalendar && CalendarService.shared.upNext != nil {
                UpNextRow()
            } else {
                WeekStrip()
            }
            HStack(spacing: 6) {
                if battery.hasBattery {
                    Image(systemName: battery.charging ? "battery.100percent.bolt" : batterySymbol)
                        .foregroundStyle(battery.level <= 20 && !battery.pluggedIn ? .red : .green)
                    Text("\(battery.level)%").font(.system(size: 12, weight: .semibold).monospacedDigit()).fixedSize()
                    if battery.charging && AppSettings.shared.homeToggles.isEmpty {
                        Text("Charging").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                    }
                }
                Spacer(minLength: 4)
                if AppSettings.shared.notchShowToggles { PinnedToggles() }
            }
        }
    }

    private var batterySymbol: String {
        switch battery.level {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

struct WeekStrip: View {
    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let start = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        HStack(spacing: 2) {
            ForEach(0..<7, id: \.self) { i in
                let day = cal.date(byAdding: .day, value: i, to: start) ?? today
                let isToday = cal.isDate(day, inSameDayAs: today)
                VStack(spacing: 2) {
                    Text(day.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                    Text("\(cal.component(.day, from: day))")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(isToday ? Color.pink : Color.clear))
                }
            }
        }
    }
}

// MARK: - Shelf

struct ShelfTab: View {
    @ObservedObject var shelf: Shelf
    let targeted: Bool

    var body: some View {
        let border = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Group {
            if shelf.files.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 26))
                    Text("Drop files here to keep them handy").font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(.white.opacity(targeted ? 0.9 : 0.45))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(border.strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(.white.opacity(targeted ? 0.7 : 0.25)))
            } else {
                HStack(alignment: .top, spacing: 12) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(shelf.files, id: \.self) { url in ShelfItem(shelf: shelf, url: url) }
                        }
                        .padding(4)
                    }
                    .scrollIndicators(.never)
                    VStack(spacing: 8) {
                        PillButton(title: "AirDrop") { shelf.airDrop() }
                        PillButton(title: "Clear") { withAnimation { shelf.clear() } }
                    }
                }
                .frame(maxHeight: .infinity)
                .background(border.fill(Color.white.opacity(targeted ? 0.08 : 0)))
            }
        }
    }
}

/// A real thumbnail for images (screenshots), the file's icon for everything else.
private struct ShelfThumb: View {
    let url: URL
    @State private var thumb: NSImage?

    var body: some View {
        Group {
            if let thumb {
                Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 72, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.white.opacity(0.18)))
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 54, height: 54)
            }
        }
        .frame(height: 54)
        .task(id: url) {
            let u = url
            thumb = await Task.detached { () -> NSImage? in
                let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceThumbnailMaxPixelSize: 220,
                            kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
                guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts) else { return nil }
                return NSImage(cgImage: cg, size: .zero)
            }.value
        }
    }
}

private struct ShelfItem: View {
    @ObservedObject var shelf: Shelf
    let url: URL
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 6) {
            ShelfThumb(url: url)
            Text(url.lastPathComponent)
                .font(.system(size: 10.5, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                .frame(width: 78)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(hovering ? 0.1 : 0)))
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button { withAnimation { shelf.remove(url) } } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
            }
        }
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Remove from Shelf") { shelf.remove(url) }
        }
    }
}

// MARK: - Clipboard

struct ClipboardTab: View {
    @ObservedObject var clipboard: ClipboardHistory
    @State private var copied: UUID?

    var body: some View {
        if clipboard.items.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 24))
                Text("Things you copy will show up here").font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(clipboard.search("").prefix(40)) { item in
                        Button {
                            clipboard.copy(item)
                            copied = item.id
                        } label: {
                            HStack {
                                if item.kind == .image || item.kind == .files {
                                    Image(systemName: item.symbol).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                                }
                                Text(item.preview.replacingOccurrences(of: "\n", with: " "))
                                    .font(.system(size: 11.5)).lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if item.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.orange) }
                                if copied == item.id { Image(systemName: "checkmark").foregroundStyle(.green) }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

// MARK: - Timer

struct TimerTab: View {
    @ObservedObject var timer: NotchTimer
    private let presets: [Double] = [1, 3, 5, 10, 15, 25, 45, 60]

    var body: some View {
        if timer.isRunning {
            HStack(spacing: 24) {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(formatClock(timer.remaining(at: ctx.date)))
                        .font(.system(size: 48, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.orange)
                }
                VStack(spacing: 8) {
                    PillButton(title: "+1 min") { timer.add(minutes: 1) }
                    PillButton(title: "Stop") { timer.stop() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 10) {
                Text(timer.finished ? "Time's up!" : "Start a timer")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(timer.finished ? .orange : .white)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(presets, id: \.self) { m in
                        Button { timer.start(minutes: m) } label: {
                            Text(m < 60 ? "\(Int(m)) min" : "1 hr")
                                .font(.system(size: 12.5, weight: .semibold))
                                .frame(maxWidth: .infinity).padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.18)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

// MARK: - Platform badge and lyrics

/// "Spotify", "YouTube · Arc" and so on, with the app's icon.
struct PlatformBadge: View {
    @ObservedObject var player: NowPlaying

    var body: some View {
        if let p = player.platform {
            HStack(spacing: 5) {
                if let id = player.sourceBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 13, height: 13)
                }
                Text(player.isBrowser ? "\(p.name) · \(player.player ?? "")" : p.name)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(p.color == .white ? .white : p.color)
            }
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(Capsule().fill(p.color.opacity(0.16)))
        }
    }
}

/// The current lyric, shown in a strip under the closed island.
struct LyricStrip: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var lyrics: LyricsService

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            let line = lyrics.line(at: player.elapsed(at: ctx.date)) ?? "♪"
            Text(line)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 14)
                .id(line)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                        removal: .move(edge: .top).combined(with: .opacity)))
                .animation(.easeOut(duration: 0.25), value: line)
                .frame(maxWidth: .infinity)
        }
        .clipped()
    }
}

/// Scrolling synced lyrics, the current line large and bright.
struct LyricsTab: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var lyrics: LyricsService

    var body: some View {
        if !player.hasTrack || player.isBrowser {
            placeholder("Lyrics show for songs playing in Spotify or Apple Music.")
        } else if lyrics.loading {
            placeholder("Finding lyrics…")
        } else if lyrics.hasSynced {
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                let current = lyrics.index(at: player.elapsed(at: ctx.date)) ?? -1
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(lyrics.lines) { l in
                                Text(l.text.isEmpty ? "♪" : l.text)
                                    .font(.system(size: l.id == current ? 17 : 14, weight: l.id == current ? .bold : .medium))
                                    .foregroundStyle(.white.opacity(l.id == current ? 1 : (l.id < current ? 0.3 : 0.45)))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(l.id)
                                    .onTapGesture {
                                        if player.duration > 0 { player.seek(to: l.time / player.duration) }
                                    }
                            }
                        }
                        .padding(.vertical, 50)
                    }
                    .scrollIndicators(.never)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.25),
                                                 .init(color: .black, location: 0.75), .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .onChange(of: current) {
                        withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(current, anchor: .center) }
                    }
                    .onAppear { proxy.scrollTo(max(current, 0), anchor: .center) }
                }
            }
        } else if let plain = lyrics.plain {
            ScrollView { Text(plain).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)) }
                .scrollIndicators(.never)
        } else {
            placeholder("No lyrics found for “\(player.title)”.")
        }
    }

    private func placeholder(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "quote.bubble").font(.system(size: 24)).foregroundStyle(.white.opacity(0.35))
            Text(text).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
