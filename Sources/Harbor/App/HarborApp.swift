import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

@main
enum HarborMain {
    @MainActor static var delegate: AppDelegate?

    @MainActor static func main() {
        let app = NSApplication.shared
        let d = AppDelegate()
        delegate = d
        app.delegate = d
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings.shared
    private let player = NowPlaying()
    private let battery = BatteryMonitor()
    private let timer = NotchTimer()
    private let clipboard = ClipboardHistory.shared
    private let shelf = Shelf()
    private let screenshots = ScreenshotWatcher()

    private var notch: NotchController!
    private let dock = DockPreviewController()
    private let switcher = SwitcherController()
    private let launcher = LauncherController()
    private var hotCorner: HotCornerWatcher?
    private var lockWidgets: LockScreenWidgetsController?
    private var touchBar: TouchBarController?
    private let cleaner = CleanerController()
    private var hotKey: GlobalHotKey?
    private var clipHotKey: GlobalHotKey?
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var panelPopover: NSPopover?
    private var settingsWindow: NSWindow?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ note: Notification) {
        notch = NotchController(player: player, battery: battery, timer: timer, clipboard: clipboard, shelf: shelf,
                                openLauncher: { [weak self] in self?.launcher.show() },
                                openSettings: { [weak self] in self?.showSettings() })
        lockWidgets = LockScreenWidgetsController(player: player, battery: battery, timer: timer)
        player.start()
        battery.start()
        cleaner.openUI = { [weak self] in self?.showMain(pane: .cleaner) }
        cleaner.start()
        Updater.shared.startAutomaticChecks()

        settings.$notchEnabled.sink { [weak self] on in self?.notch.setEnabled(on) }.store(in: &bag)
        settings.$dockPreviewsEnabled.sink { [weak self] on in self?.dock.setEnabled(on) }.store(in: &bag)
        settings.$switcherEnabled.sink { [weak self] on in self?.switcher.setEnabled(on) }.store(in: &bag)
        touchBar = TouchBarController(player: player, actions: .init(
            clipboard: { [weak self] in self?.launcher.toggleClipboard() },
            launcher: { [weak self] in self?.launcher.toggle() },
            notch: { [weak self] in self?.notch.open() }))
        screenshots.onNew = { [weak self] urls in
            guard let self else { return }
            withAnimation { self.shelf.add(urls) }
            if self.settings.shelfScreenshotsOpen { self.notch.open(tab: .shelf, autoClose: 5) }
        }
        settings.$notchEnabled.combineLatest(settings.$notchShowShelf, settings.$shelfScreenshots)
            .sink { [weak self] a, b, c in self?.screenshots.setEnabled(a && b && c) }.store(in: &bag)
        settings.$touchBarEnabled.sink { [weak self] on in self?.touchBar?.setEnabled(on) }.store(in: &bag)

        hotCorner = HotCornerWatcher { [weak self] in
            if AppSettings.shared.launcherEnabled { self?.launcher.toggle() }
        }
        switcher.onLauncherShortcut = { [weak self] in self?.launcher.toggle() }
        settings.$launcherHotKey.combineLatest(settings.$launcherEnabled).sink { [weak self] key, on in
            guard let self else { return }
            if !on { self.launcher.hide() }
            self.hotKey = key && on ? GlobalHotKey(id: 1, keyCode: kVK_ANSI_L, modifiers: optionKey | cmdKey) { [weak self] in
                self?.launcher.toggle()
            } : nil
        }.store(in: &bag)
        settings.$clipboardEnabled.sink { on in ClipboardHistory.shared.setEnabled(on) }.store(in: &bag)
        settings.$clipboardHotKey.combineLatest(settings.$clipboardEnabled).sink { [weak self] key, on in
            guard let self else { return }
            self.clipHotKey = key && on ? GlobalHotKey(id: 2, keyCode: kVK_ANSI_V, modifiers: optionKey | cmdKey) { [weak self] in
                self?.launcher.toggleClipboard()
            } : nil
        }.store(in: &bag)
        settings.$keepAwakeEnabled.sink { on in if !on { KeepAwake.shared.stop() } }.store(in: &bag)
        settings.$keepAwakeDisplay.dropFirst().sink { _ in
            DispatchQueue.main.async { KeepAwake.shared.refresh() }
        }.store(in: &bag)
        setupStatusItem()
        settings.$showMenuBarIcon.sink { [weak self] on in self?.statusItem?.isVisible = on }.store(in: &bag)

        // Scriptable commands: post "local.harbor.command" with object launcher | notch | settings.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("local.harbor.command"), object: nil, queue: .main
        ) { note in
            let command = note.object as? String
            MainActor.assumeIsolated { [weak self] in
                switch command {
                case "launcher": self?.launcher.toggle()
                case "clipboard": self?.launcher.toggleClipboard()
                case "keep-awake": KeepAwake.shared.toggle()
                case "notch": self?.notch.open()
                case "notch-close": self?.notch.close()
                case "settings": self?.showSettings()
                case "switcher": self?.switcher.present()
                case "dump-media": self?.player.dumpBrowsers()
                case "dump-calendar": CalendarService.shared.dump()
                case "dump-ports":
                    Task.detached {
                        let out = PortScanner.scan().map { s in
                            "\(s.isApp ? "app" : "dev") pid \(s.pid) \(s.name) ports \(s.ports) project \(s.project ?? "-")"
                        }.joined(separator: "\n")
                        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Harbor-ports.txt")
                        try? out.write(to: url, atomically: true, encoding: .utf8)
                    }
                case let c? where c.hasPrefix("kill-port-pid:"):
                    if let pid = pid_t(c.dropFirst(14)), let s = PortScanner.scan().first(where: { $0.pid == pid }) {
                        PortScanner.shared.kill(s)
                    }
                case let c? where c.hasPrefix("fake-screenshot:"):
                    self?.screenshots.simulate([URL(fileURLWithPath: String(c.dropFirst(16)))])
                case let c? where c.hasPrefix("demo-title:"):
                    // Dev: shows a sample title for 15 seconds (to check scrolling), then goes back to live.
                    guard let p = self?.player else { break }
                    p.stop()
                    let sample = String(c.dropFirst(11))
                    // After any poll already under way has landed.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        p.title = sample
                        p.artist = "Sample Channel With A Long Name"
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { p.start() }
                case let c? where c.hasPrefix("dump-leftovers:"): AppUninstaller.dump(bundleID: String(c.dropFirst(15)))
                case "lock-preview": self?.lockWidgets?.preview()
                case let c? where c.hasPrefix("timer:"):
                    // Dev: starts the notch timer (minutes; 0 stops it).
                    let m = Double(c.dropFirst(6)) ?? 0
                    if m > 0 { self?.timer.start(minutes: m) } else { self?.timer.stop() }
                case "touchbar": self?.touchBar?.present()
                case "touchbar-close": self?.touchBar?.minimize()
                case "touchbar-dismiss": self?.touchBar?.dismiss()
                case "cleaner": self?.showMain(pane: .cleaner)
                case "home": self?.showMain(pane: .home)
                case let c? where c.hasPrefix("notch:"):
                    self?.notch.open(tab: NotchTab(rawValue: String(c.dropFirst(6))))
                case let c? where c.hasPrefix("snapshot-calendar:"):
                    // Dev: draws the notch Calendar tab offscreen to a PNG (works while the notch is hidden).
                    let path = String(c.dropFirst(18))
                    CalendarService.shared.start()
                    let demo = path.hasSuffix("-demo.png")
                    if demo { CalendarService.shared.showDemo(true) }
                    defer { if demo { CalendarService.shared.showDemo(false) } }
                    let r = ImageRenderer(content: CalendarTab(scrolls: false).frame(width: 600, height: 150).padding(20)
                        .background(Color.black).environment(\.colorScheme, .dark))
                    r.scale = 2
                    if let img = r.nsImage, let tiff = img.tiffRepresentation,
                       let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: path))
                    }
                case let c? where c.hasPrefix("snapshot-notch:"):
                    // Dev: snapshot-notch:<tab | pages | edit>:<path> draws the open notch offscreen.
                    guard let self else { break }
                    let parts = c.dropFirst(15).split(separator: ":", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { break }
                    let m = NotchModel()
                    m.isOpen = true
                    m.notchSize = self.notch.model.notchSize
                    if parts[0] == "pages" || parts[0] == "edit" { m.showPages = true; m.editPages = parts[0] == "edit" }
                    else { m.tab = NotchTab(rawValue: parts[0]) ?? .home }
                    QuickToggles.shared.refresh()
                    let view = NotchRootView(model: m, player: self.player, battery: self.battery, timer: self.timer,
                                             clipboard: self.clipboard, shelf: self.shelf, openLauncher: {}, openSettings: {})
                        .frame(width: NotchModel.openSize.width + 28, height: NotchModel.openSize.height)
                        .padding(24).background(Color(white: 0.32))
                    PagesGrid.snapshotting = true
                    defer { PagesGrid.snapshotting = false }
                    let r = ImageRenderer(content: view)
                    r.scale = 2
                    if let img = r.nsImage, let tiff = img.tiffRepresentation,
                       let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: parts[1]))
                    }
                case "menu-panel": self?.togglePanel()
                case let c? where c.hasPrefix("snapshot-panel:"):
                    // Dev: snapshot-panel:<tab>:<path> draws the menu bar panel offscreen.
                    guard let self else { break }
                    let parts = c.dropFirst(15).split(separator: ":", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { break }
                    UserDefaults.standard.set(parts[0], forKey: "menuPanelTab")
                    QuickToggles.shared.refresh(); PanelBattery.shared.refresh()
                    let view = MenuPanelView(actions: self.panelActions)
                        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .dark)
                    let r = ImageRenderer(content: view)
                    r.scale = 2
                    if let img = r.nsImage, let tiff = img.tiffRepresentation,
                       let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: parts[1]))
                    }
                case let c? where c.hasPrefix("snapshot-toggles:"):
                    // Dev: draws the Toggles tab offscreen to a PNG.
                    QuickToggles.shared.refresh()
                    let r = ImageRenderer(content: TogglesTab().frame(width: 600, height: 110).padding(20)
                        .background(Color.black).environment(\.colorScheme, .dark))
                    r.scale = 2
                    if let img = r.nsImage, let tiff = img.tiffRepresentation,
                       let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: String(c.dropFirst(17))))
                    }
                case "dump-toggles":
                    let t = QuickToggles.shared
                    t.refresh()
                    let out = "dark \(t.darkMode) nightShift \(t.nightShiftAvailable ? "\(t.nightShift)" : "n/a") mic muted \(t.micMuted) headphones \(t.headphones.map { "connected \($0.connected)" } ?? "none") desktopHidden \(t.desktopHidden) hiddenFiles \(t.hiddenFiles)"
                    try? out.write(to: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Harbor-toggles.txt"), atomically: true, encoding: .utf8)
                case "toggle-mic": QuickToggles.shared.toggleMic()
                case "toggle-nightshift": QuickToggles.shared.toggleNightShift()
                case let c? where c.hasPrefix("settings:"):
                    self?.showMain(pane: SettingsPane(rawValue: String(c.dropFirst(9))) ?? .general)
                default: break
                }
            }
        }

        if !UserDefaults.standard.bool(forKey: "didOnboard") {
            UserDefaults.standard.set(true, forKey: "didOnboard")
            showMain(pane: .home)
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "sailboat.fill", accessibilityDescription: "Harbor")
        statusMenu.delegate = self
        item.button?.target = self
        item.button?.action = #selector(statusClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
    }

    /// Left click: the Harbor panel. Right click (or panel switched off): the classic menu.
    @objc private func statusClicked() {
        let right = NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true
        if right || !settings.menuBarPanel { showStatusMenu() } else { togglePanel() }
    }

    private func showStatusMenu() {
        guard let item = statusItem else { return }
        panelPopover?.performClose(nil)
        item.menu = statusMenu
        item.button?.performClick(nil)
        item.menu = nil
    }

    func togglePanel() {
        guard let button = statusItem?.button else { return }
        if let p = panelPopover, p.isShown { p.performClose(nil); return }
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = NSHostingController(rootView: MenuPanelView(actions: panelActions))
        panelPopover = pop
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        pop.contentViewController?.view.window?.makeKey()
    }

    private var panelActions: MenuPanelActions {
        MenuPanelActions(
            openPane: { [weak self] pane in self?.showMain(pane: pane) },
            launcher: { [weak self] in self?.launcher.show() },
            clipboard: { [weak self] in self?.launcher.toggleClipboard() },
            close: { [weak self] in self?.panelPopover?.performClose(nil) })
    }

    /// Built each time it opens, so switched-off features don't show.
    private func fillStatusMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: "Open Harbor", action: #selector(openHome), keyEquivalent: "")
        menu.addItem(.separator())
        if settings.launcherEnabled {
            menu.addItem(withTitle: "Open Launcher", action: #selector(openLauncher), keyEquivalent: "l")
        }
        if settings.clipboardEnabled {
            menu.addItem(withTitle: "Clipboard History", action: #selector(openClipboard), keyEquivalent: "v")
                .keyEquivalentModifierMask = [.option, .command]
        }
        if settings.switcherEnabled {
            let hint = menu.addItem(withTitle: "Window switcher: \(settings.switcherShortcut == .commandTab ? "⌘" : "⌥") Tab", action: nil, keyEquivalent: "")
            hint.isEnabled = false
        }
        if settings.keepAwakeEnabled {
            let awake = KeepAwake.shared
            let item = menu.addItem(withTitle: awake.isOn ? "Keep Awake: \(awake.remaining)" : "Keep Awake", action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: awake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer", accessibilityDescription: nil)
            let sub = NSMenu()
            let off = sub.addItem(withTitle: "Off", action: #selector(keepAwakeOff), keyEquivalent: "")
            off.state = awake.isOn ? .off : .on
            for (i, d) in KeepAwake.durations.enumerated() {
                let it = sub.addItem(withTitle: d.label, action: #selector(keepAwakeFor(_:)), keyEquivalent: "")
                it.tag = i
            }
            for i in sub.items { i.target = self }
            item.submenu = sub
        }
        if settings.cleanerEnabled {
            menu.addItem(withTitle: "Clean My Mac…", action: #selector(openCleaner), keyEquivalent: "")
        }
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkUpdates), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "Quit Harbor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for i in menu.items where i.action != #selector(NSApplication.terminate(_:)) { i.target = self }
    }

    @objc private func openLauncher() { launcher.show() }
    @objc private func keepAwakeOff() { KeepAwake.shared.stop() }
    @objc private func keepAwakeFor(_ sender: NSMenuItem) { KeepAwake.shared.start(KeepAwake.durations[sender.tag].seconds) }
    @objc private func openClipboard() { launcher.toggleClipboard() }
    @objc private func openSettings() { showSettings() }
    @objc private func openCleaner() { showMain(pane: .cleaner) }
    @objc private func openHome() { showMain(pane: .home) }
    @objc private func checkUpdates() {
        showMain(pane: .about)
        Task { await Updater.shared.check() }
    }

    func showSettings() { showMain(pane: .general) }

    /// Opens Harbor's main window. While it is open Harbor gets a Dock icon and a menu bar.
    func showMain(pane: SettingsPane? = nil) {
        if settingsWindow == nil {
            var actions = HarborActions()
            actions.resetLauncher = { [weak self] in self?.launcher.model.resetToAlphabetical() }
            actions.previewLockWidgets = { [weak self] in self?.lockWidgets?.preview() }
            actions.openLauncher = { [weak self] in self?.launcher.show() }
            actions.openClipboard = { [weak self] in self?.launcher.toggleClipboard() }
            actions.openNotch = { [weak self] in self?.notch.open() }
            actions.showTouchBar = { [weak self] in self?.touchBar?.present() }
            actions.enableCleanerReminders = { [weak self] in self?.cleaner.requestNotifications() }
            let root = SettingsView(player: player, battery: battery, cleaner: cleaner.model, actions: actions)
            let w = NSWindow(contentViewController: NSHostingController(rootView: root))
            w.title = "Harbor"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 1040, height: 700))
            w.setFrameAutosaveName("HarborMain")
            w.delegate = self
            if w.frame.origin == .zero { w.center() }
            settingsWindow = w
        }
        NSApp.setActivationPolicy(.regular)
        installMainMenu()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        if let pane {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .harborSettingsPane, object: pane.rawValue)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return false
    }

    private var menuInstalled = false
    private func installMainMenu() {
        guard !menuInstalled else { return }
        menuInstalled = true
        let main = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu(title: "Harbor")
        app.addItem(withTitle: "About Harbor", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Check for Updates…", action: #selector(checkUpdates), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Harbor", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Harbor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app
        main.addItem(appItem)

        let goItem = NSMenuItem()
        let go = NSMenu(title: "Go")
        for (i, p) in SettingsPane.allCases.filter(\.isVisible).enumerated() {
            let item = go.addItem(withTitle: p.title, action: #selector(goToPane(_:)), keyEquivalent: i < 9 ? "\(i + 1)" : "")
            item.representedObject = p.rawValue
            item.target = self
        }
        go.addItem(.separator())
        if settings.launcherEnabled {
            go.addItem(withTitle: "Open Launcher", action: #selector(openLauncher), keyEquivalent: "l").target = self
        }
        goItem.submenu = go
        main.addItem(goItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = window
        main.addItem(windowItem)
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }

    @objc private func goToPane(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String { showMain(pane: SettingsPane(rawValue: raw)) }
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated { fillStatusMenu(menu) }
    }
}

extension AppDelegate: NSWindowDelegate {
    /// Back to a menu-bar-only app once the main window closes.
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }
}

extension Notification.Name {
    static let harborSettingsPane = Notification.Name("harborSettingsPane")
}
