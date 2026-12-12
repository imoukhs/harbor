import AppKit
import Combine
import SwiftUI

enum NotchTab: String, CaseIterable {
    case home, toggles, calendar, lyrics, shelf, clipboard, timer, stats, ports
    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .toggles: "switch.2"
        case .calendar: "calendar"
        case .lyrics: "quote.bubble.fill"
        case .shelf: "tray.full.fill"
        case .clipboard: "doc.on.clipboard.fill"
        case .timer: "timer"
        case .stats: "gauge.with.dots.needle.33percent"
        case .ports: "point.3.connected.trianglepath.dotted"
        }
    }

    var title: String {
        switch self {
        case .home: "Home"
        case .toggles: "Controls"
        case .calendar: "Calendar"
        case .lyrics: "Lyrics"
        case .shelf: "Shelf"
        case .clipboard: "Clipboard"
        case .timer: "Timer"
        case .stats: "System"
        case .ports: "Ports"
        }
    }

    var tint: Color {
        switch self {
        case .home: .white
        case .toggles: .indigo
        case .calendar: .red
        case .lyrics: .pink
        case .shelf: .teal
        case .clipboard: .yellow
        case .timer: .orange
        case .stats: .green
        case .ports: .blue
        }
    }

    var blurb: String {
        switch self {
        case .home: "Music, time, battery"
        case .toggles: "Dark mode, mic, AirPods"
        case .calendar: "Your week and meetings"
        case .lyrics: "Synced song lyrics"
        case .shelf: "Files and screenshots"
        case .clipboard: "What you copied"
        case .timer: "Countdowns"
        case .stats: "CPU, memory, network"
        case .ports: "Local dev servers"
        }
    }
}

@MainActor
extension AppSettings {
    func isShown(_ tab: NotchTab) -> Bool {
        switch tab {
        case .home: true
        case .toggles: notchShowToggles
        case .calendar: notchShowCalendar
        case .lyrics: lyricsEnabled
        case .shelf: notchShowShelf
        case .clipboard: notchShowClipboard
        case .timer: notchShowTimer
        case .stats: notchShowStats
        case .ports: notchShowPorts
        }
    }

    func setShown(_ tab: NotchTab, _ on: Bool) {
        switch tab {
        case .home: break
        case .toggles: notchShowToggles = on
        case .calendar: notchShowCalendar = on
        case .lyrics: lyricsEnabled = on
        case .shelf: notchShowShelf = on
        case .clipboard: notchShowClipboard = on
        case .timer: notchShowTimer = on
        case .stats: notchShowStats = on
        case .ports: notchShowPorts = on
        }
    }

    /// Every page in the user's order (Home always first).
    var orderedTabs: [NotchTab] {
        let saved = notchTabOrder.compactMap(NotchTab.init(rawValue:)).filter { $0 != .home }
        let rest = NotchTab.allCases.filter { $0 != .home && !saved.contains($0) }
        return [.home] + saved + rest
    }

    func moveTab(_ tab: NotchTab, before target: NotchTab) {
        guard tab != target, tab != .home, target != .home else { return }
        var list = orderedTabs.filter { $0 != .home }
        list.removeAll { $0 == tab }
        let i = list.firstIndex(of: target) ?? list.endIndex
        list.insert(tab, at: i)
        notchTabOrder = list.map(\.rawValue)
    }
}

enum NotchActivity: Equatable { case none, music, charging, timer, timerDone, meeting }

@MainActor
final class NotchModel: ObservableObject {
    @Published var isOpen = false { didSet { if !isOpen { showPages = false; editPages = false } } }
    @Published var tab: NotchTab = .home
    /// The grid of every page, opened from the grid button.
    @Published var showPages = false
    @Published var editPages = false
    @Published var notchSize = CGSize(width: 190, height: 32)
    @Published var hasNotch = true
    @Published var activity: NotchActivity = .none
    @Published var dropTargeted = false
    /// The closed island grows a line underneath for the current lyric.
    @Published var lyricStrip = false
    static let stripHeight: CGFloat = 26

    static let openSize = CGSize(width: 640, height: 210)
    static let wing: CGFloat = 44

    var closedSize: CGSize {
        if activity == .none { return notchSize }
        let wide = CGSize(width: notchSize.width + Self.wing * 2, height: notchSize.height)
        guard lyricStrip, activity == .music else { return wide }
        return CGSize(width: max(wide.width, 360), height: wide.height + Self.stripHeight)
    }
    var size: CGSize { isOpen ? Self.openSize : closedSize }
    var earRadius: CGFloat { isOpen ? 14 : 6 }
    var cornerRadius: CGFloat { isOpen ? 30 : 10 }
}

/// The island that lives in (or simulates) the MacBook notch.
@MainActor
final class NotchController {
    let model = NotchModel()
    let player: NowPlaying
    let battery: BatteryMonitor
    let timer: NotchTimer
    let clipboard: ClipboardHistory
    let shelf: Shelf
    private let panel = FloatingPanel(level: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3))
    private static let panelSize = CGSize(width: 740, height: 270)
    private var screen: NSScreen?
    private var closeWork: DispatchWorkItem?
    private var openWork: DispatchWorkItem?
    private var enabled = false
    private var hiddenForFullScreen = false
    private var locked = false
    private var fullScreenTimer: Timer?
    private var bag = Set<AnyCancellable>()

    init(player: NowPlaying, battery: BatteryMonitor, timer: NotchTimer, clipboard: ClipboardHistory, shelf: Shelf,
         openLauncher: @escaping () -> Void, openSettings: @escaping () -> Void) {
        self.player = player
        self.battery = battery
        self.timer = timer
        self.clipboard = clipboard
        self.shelf = shelf

        let root = NotchRootView(model: model, player: player, battery: battery, timer: timer,
                                 clipboard: clipboard, shelf: shelf,
                                 openLauncher: { [weak self] in self?.close(); openLauncher() },
                                 openSettings: { [weak self] in self?.close(); openSettings() })
            .frame(width: Self.panelSize.width, height: Self.panelSize.height, alignment: .top)
        panel.contentView = FirstMouseHostingView(rootView: root)
        panel.ignoresMouseEvents = true

        Publishers.CombineLatest(
            Publishers.CombineLatest4(player.$isPlaying, battery.$justPluggedIn, timer.$endDate, timer.$finished),
            CalendarService.shared.$soon.map { $0 != nil }.removeDuplicates())
            .map { base, meeting -> NotchActivity in
                let (playing, plugged, end, finished) = base
                let st = AppSettings.shared
                if finished { return .timerDone }
                if end != nil { return .timer }
                if meeting && st.notchShowMeetings && st.notchShowCalendar { return .meeting }
                if plugged && st.notchShowCharging { return .charging }
                return playing && st.notchShowMusic ? .music : .none
            }
            .removeDuplicates()
            .sink { [weak self] a in
                withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { self?.model.activity = a }
            }
            .store(in: &bag)

        timer.onFinish = { [weak self] in self?.open(tab: .timer, autoClose: 4) }
        CalendarService.shared.onMeetingSoon = { [weak self] _ in
            guard AppSettings.shared.notchShowCalendar else { return }
            self?.open(tab: .calendar, autoClose: 10)
        }
        CalendarService.shared.start()

        // A lyric strip under the closed island while a song with synced lyrics plays.
        Publishers.CombineLatest4(player.$isPlaying, player.lyrics.$lines, AppSettings.shared.$lyricsInClosedNotch,
                                  AppSettings.shared.$lyricsEnabled)
            .map { playing, lines, closed, on in playing && !lines.isEmpty && closed && on }
            .removeDuplicates()
            .sink { [weak self] show in
                withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { self?.model.lyricStrip = show }
            }
            .store(in: &bag)

        // Lock screen: move the island above the login window and make it display-only.
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in self?.setLocked(true) }
        }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in self?.setLocked(false) }
        }

        fullScreenTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.checkFullScreen() }
        }

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.reposition() }
            .store(in: &bag)

        MouseHub.shared.subscribe { [weak self] p, dragging in self?.mouse(p, dragging: dragging) }
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        if on {
            reposition()
            panel.orderFrontRegardless()
            if AppSettings.shared.notchOnLockScreen { LockScreenSpace.attach(panel) }
        } else {
            model.isOpen = false
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
        }
    }

    private func reposition() {
        let s = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
        guard let s else { return }
        screen = s
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            model.hasNotch = true
            model.notchSize = CGSize(width: s.frame.width - l.width - r.width, height: s.safeAreaInsets.top)
        } else {
            model.hasNotch = false
            let bar = s.frame.maxY - s.visibleFrame.maxY
            model.notchSize = CGSize(width: 180, height: bar > 10 ? bar : 26)
        }
        let size = Self.panelSize
        panel.setFrame(CGRect(x: s.frame.midX - size.width / 2, y: s.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    private func rect(for size: CGSize) -> CGRect {
        guard let f = screen?.frame else { return .zero }
        return CGRect(x: f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height)
    }

    private func setLocked(_ on: Bool) {
        locked = on
        guard enabled else { return }
        if on {
            close()
            if AppSettings.shared.notchOnLockScreen {
                LockScreenSpace.attach(panel)
                setHidden(false)
                panel.orderFrontRegardless()
            } else {
                setHidden(true)
            }
        } else {
            checkFullScreen()
            if !hiddenForFullScreen { setHidden(false) }
        }
    }

    /// Hides the island while a video (or, if chosen, any app) is full screen on the notch's display.
    private func checkFullScreen() {
        guard enabled, !locked, let s = screen else { return }
        let mode = AppSettings.shared.fullScreenHide
        var hide = false
        if mode != .never, let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let id = app.bundleIdentifier ?? ""
            let video = Browsers.all.contains(id) || Browsers.videoPlayers.contains(id)
            if mode == .always || video { hide = Self.coversScreen(pid: app.processIdentifier, screen: s) }
        }
        if hide != hiddenForFullScreen { setHidden(hide) }
    }

    private static func coversScreen(pid: pid_t, screen: NSScreen) -> Bool {
        guard let primary = NSScreen.screens.first else { return false }
        let f = screen.frame
        let target = CGRect(x: f.minX, y: primary.frame.maxY - f.maxY, width: f.width, height: f.height)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let b = w[kCGWindowBounds as String] as? [String: Any],
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { continue }
            if abs(r.minX - target.minX) < 2, abs(r.minY - target.minY) < 2,
               abs(r.width - target.width) < 2, abs(r.height - target.height) < 2 { return true }
        }
        return false
    }

    private func setHidden(_ hide: Bool) {
        hiddenForFullScreen = hide && !locked
        if hide { close() }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = hide ? 0 : 1
        }
    }

    private func mouse(_ p: NSPoint, dragging: Bool) {
        guard enabled, !hiddenForFullScreen, !locked else { return }
        let st = AppSettings.shared
        if !model.isOpen {
            let hot = rect(for: model.closedSize).insetBy(dx: -6, dy: -4)
            guard hot.contains(p) else { openWork?.cancel(); openWork = nil; return }
            let wantsOpen = dragging ? (st.notchOpenOnDrag && st.notchShowShelf) : st.notchOpenOnHover
            guard wantsOpen, openWork == nil else { return }
            let tab: NotchTab? = dragging ? .shelf : nil
            if st.notchHoverDelay <= 0 || dragging { open(tab: tab); return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.openWork = nil
                if self.rect(for: self.model.closedSize).insetBy(dx: -6, dy: -4).contains(NSEvent.mouseLocation) { self.open(tab: tab) }
            }
            openWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + st.notchHoverDelay, execute: work)
        } else {
            let keep = rect(for: NotchModel.openSize).insetBy(dx: -18, dy: -18)
            if keep.contains(p) {
                closeWork?.cancel(); closeWork = nil
            } else if closeWork == nil {
                let work = DispatchWorkItem { [weak self] in self?.close() }
                closeWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + AppSettings.shared.notchCloseDelay, execute: work)
            }
        }
    }

    func open(tab: NotchTab? = nil, autoClose: TimeInterval? = nil) {
        guard enabled, !hiddenForFullScreen, !locked else { return }
        closeWork?.cancel(); closeWork = nil
        openWork?.cancel(); openWork = nil
        if let tab { model.tab = tab }
        panel.ignoresMouseEvents = false
        withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { model.isOpen = true }
        if let autoClose {
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.rect(for: NotchModel.openSize).contains(NSEvent.mouseLocation) else { return }
                self.close()
            }
            closeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + autoClose, execute: work)
        }
    }

    func close() {
        closeWork?.cancel(); closeWork = nil
        panel.ignoresMouseEvents = true
        withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) { model.isOpen = false }
    }
}
