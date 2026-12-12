import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case home, cleaner, largeFiles, uninstall, notch, dock, switcher, launcher, general, excluded, permissions, about
    var id: String { rawValue }

    enum Group: String, CaseIterable { case harbor = "Harbor", features = "Features", settings = "Settings" }

    var group: Group {
        switch self {
        case .home, .cleaner, .largeFiles, .uninstall: .harbor
        case .notch, .dock, .switcher, .launcher: .features
        default: .settings
        }
    }

    /// Turned-off features leave the sidebar; switch them back on in General or on Home.
    var isVisible: Bool {
        let s = AppSettings.shared
        switch self {
        case .notch: return s.notchEnabled
        case .dock: return s.dockPreviewsEnabled
        case .switcher: return s.switcherEnabled
        case .launcher: return s.launcherEnabled || s.clipboardEnabled
        case .cleaner: return s.cleanerEnabled
        case .uninstall: return s.uninstallerEnabled
        case .largeFiles: return s.largeFilesEnabled
        default: return true
        }
    }

    var title: String {
        switch self {
        case .home: "Home"
        case .cleaner: "Cleaner"
        case .uninstall: "Uninstall Apps"
        case .largeFiles: "Large Files"
        case .general: "General"
        case .notch: "Notch Island"
        case .dock: "Dock Previews"
        case .switcher: "Window Switcher"
        case .launcher: "Launcher"
        case .excluded: "Excluded Apps"
        case .permissions: "Permissions"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .cleaner: "sparkles"
        case .uninstall: "trash.fill"
        case .largeFiles: "doc.text.magnifyingglass"
        case .general: "gearshape.fill"
        case .notch: "capsule.fill"
        case .dock: "dock.rectangle"
        case .switcher: "rectangle.on.rectangle"
        case .launcher: "square.grid.3x3.fill"
        case .excluded: "eye.slash.fill"
        case .permissions: "lock.shield.fill"
        case .about: "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .home: .blue
        case .cleaner: .teal
        case .uninstall: .pink
        case .largeFiles: .purple
        case .general: .gray
        case .notch: .black
        case .dock: .blue
        case .switcher: .indigo
        case .launcher: .orange
        case .excluded: .red
        case .permissions: .green
        case .about: .gray
        }
    }
}

/// Actions the main window can trigger elsewhere in Harbor.
struct HarborActions {
    var resetLauncher: () -> Void = {}
    var previewLockWidgets: () -> Void = {}
    var openLauncher: () -> Void = {}
    var openClipboard: () -> Void = {}
    var openNotch: () -> Void = {}
    var showTouchBar: () -> Void = {}
    var enableCleanerReminders: () -> Void = {}
}

/// Harbor's main window: a home dashboard, the cleaner, and every feature's settings.
struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var player: NowPlaying
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var cleaner: CleanerModel
    var actions: HarborActions
    @State private var pane: SettingsPane = .home

    var body: some View {
        NavigationSplitView {
            List(selection: $pane) {
                ForEach(SettingsPane.Group.allCases, id: \.self) { g in
                    Section(g.rawValue) {
                        ForEach(SettingsPane.allCases.filter { $0.group == g && $0.isVisible }) { p in
                            Label {
                                Text(p.title)
                            } icon: {
                                Image(systemName: p.symbol)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 22, height: 22)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.color.gradient))
                            }
                            .tag(p)
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            detail.navigationTitle(pane.title)
        }
        .frame(minWidth: 880, minHeight: 600)
        .onReceive(NotificationCenter.default.publisher(for: .harborSettingsPane)) { note in
            if let raw = note.object as? String, let p = SettingsPane(rawValue: raw) { pane = p }
        }
    }

    @ViewBuilder private var detail: some View {
        switch pane {
        case .home:
            HomeView(player: player, battery: battery, cleaner: cleaner, actions: actions, go: { pane = $0 })
        case .uninstall:
            UninstallerView()
        case .largeFiles:
            FileFinderView()
        case .cleaner:
            CleanerView(model: cleaner, embedded: true, enableReminders: actions.enableCleanerReminders)
                .task { if cleaner.phase == .idle { await cleaner.scan() } }
        default:
            Form { content }.formStyle(.grouped)
        }
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .general: general
        case .notch: notch
        case .dock: dock
        case .switcher: switcher
        case .launcher: launcher
        case .excluded: ExcludedAppsPane(settings: settings)
        case .permissions: permissions
        case .about: about
        default: EmptyView()
        }
    }

    private var resetLauncher: () -> Void { actions.resetLauncher }
    private var previewLockWidgets: () -> Void { actions.previewLockWidgets }

    // MARK: Panes

    @ViewBuilder private var general: some View {
        Section {
            Toggle("Notch island", isOn: $settings.notchEnabled)
            Toggle("Dock window previews", isOn: $settings.dockPreviewsEnabled)
            Toggle("Window switcher", isOn: $settings.switcherEnabled)
            Toggle("Launcher", isOn: $settings.launcherEnabled)
            Toggle("Clipboard history", isOn: $settings.clipboardEnabled)
            Toggle("Cleaner", isOn: $settings.cleanerEnabled)
            Toggle("Uninstall Apps", isOn: $settings.uninstallerEnabled)
            Toggle("Large Files", isOn: $settings.largeFilesEnabled)
            Toggle("Keep Awake", isOn: $settings.keepAwakeEnabled)
            if TouchBarController.available { Toggle("Touch Bar", isOn: $settings.touchBarEnabled) }
        } header: {
            Text("Features")
        } footer: {
            Note("Anything you switch off stops running and disappears from the sidebar, Home and the menu bar.")
        }
        if settings.keepAwakeEnabled {
            Section("Keep Awake") {
                KeepAwakeControls()
                Toggle("Keep the display on too", isOn: $settings.keepAwakeDisplay)
                Toggle("Stop when the battery drops to 20%", isOn: $settings.keepAwakeBatteryStop)
                Note("Stops your Mac from going to sleep, like caffeinate. Also in the menu bar icon's menu and the cup button in the notch.")
            }
        }
        if TouchBarController.available && settings.touchBarEnabled {
            Section("Touch Bar") {
                Toggle("Music controls", isOn: $settings.touchBarMusic)
                Toggle("Keep Awake", isOn: $settings.touchBarKeepAwake)
                Toggle("CPU and memory", isOn: $settings.touchBarStats)
                Toggle("Shortcuts (clipboard, launcher, notch)", isOn: $settings.touchBarShortcuts)
                HStack {
                    Note("Tap the Harbor icon in the Control Strip, on the right of the Touch Bar, to open Harbor's bar over any app. Tap × to tuck it away again.")
                    Spacer()
                    Button("Show Now") { actions.showTouchBar() }
                }
            }
        }
        Section("Home") {
            Toggle("Storage card", isOn: $settings.homeShowStorage)
            Toggle("Battery card", isOn: $settings.homeShowBattery)
            Toggle("Now playing card", isOn: $settings.homeShowNowPlaying)
        }
        Section("System") {
            Toggle("Open Harbor at login", isOn: Binding(get: { settings.launchAtLogin },
                                                         set: { settings.launchAtLogin = $0 }))
            Toggle("Show icon in the menu bar", isOn: $settings.showMenuBarIcon)
            if settings.showMenuBarIcon {
                Toggle("Click it for the Harbor panel (right-click for the menu)", isOn: $settings.menuBarPanel)
            }
            if !settings.showMenuBarIcon {
                Note("With the icon hidden, open Settings from the gear button in the notch island.")
            }
        }
        Section("Appearance") {
            Picker("Glass for previews and switcher", selection: $settings.glassTint) {
                ForEach(GlassTint.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder private var notch: some View {
        Section {
            Toggle("Show the island in the notch", isOn: $settings.notchEnabled)
        }
        Section("Opening and closing") {
            Toggle("Open when the pointer hovers the notch", isOn: $settings.notchOpenOnHover)
            SliderRow(title: "Hover delay", value: $settings.notchHoverDelay, range: 0...1, step: 0.05, unit: "s")
                .disabled(!settings.notchOpenOnHover)
            SliderRow(title: "Close after leaving", value: $settings.notchCloseDelay, range: 0.1...2, step: 0.05, unit: "s")
            Toggle("Open the shelf when dragging files to the notch", isOn: $settings.notchOpenOnDrag)
        }
        Section("Music, video and lyrics") {
            Toggle("Detect videos and music in browsers", isOn: $settings.browserMedia)
            Note("Arc, Dia, Chrome, Safari, Brave and Edge: YouTube, YouTube Music, Crunchyroll, Netflix, Twitch, SoundCloud and more. macOS asks once per browser to let Harbor read its tabs.")
            Toggle("Synced lyrics for Spotify and Apple Music", isOn: $settings.lyricsEnabled)
            Toggle("Show the current lyric under the closed notch", isOn: $settings.lyricsInClosedNotch)
                .disabled(!settings.lyricsEnabled)
            Note("Lyrics come from LRCLIB (lrclib.net): Harbor sends the song title, artist, album and length.")
        }
        Section("Full screen and lock screen") {
            Picker("Hide the island in full screen", selection: $settings.fullScreenHide) {
                ForEach(FullScreenHide.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Show the island on the lock screen", isOn: $settings.notchOnLockScreen)
            Note("On the lock screen the island shows what's playing and the current lyric. It can't be clicked there.")
        }
        Section("Lock screen widgets") {
            Toggle("Show widgets on the lock screen", isOn: $settings.lockWidgetsEnabled)
            Toggle("Now playing, with progress and lyrics", isOn: $settings.lockWidgetMusic)
                .disabled(!settings.lockWidgetsEnabled)
            Toggle("Battery", isOn: $settings.lockWidgetBattery)
                .disabled(!settings.lockWidgetsEnabled)
            Toggle("AirPods and Bluetooth batteries", isOn: $settings.lockWidgetDevices)
                .disabled(!settings.lockWidgetsEnabled)
            Toggle("Weather", isOn: $settings.lockWidgetWeather)
                .disabled(!settings.lockWidgetsEnabled)
            if settings.lockWidgetsEnabled && settings.lockWidgetWeather { WeatherPlaceRow() }
            SliderRow(title: "Distance from the top", value: Binding(get: { settings.lockWidgetsTop * 100 },
                                                                     set: { settings.lockWidgetsTop = $0 / 100 }),
                      range: 20...75, step: 1, unit: "%")
                .disabled(!settings.lockWidgetsEnabled)
            Note("A running timer also appears. The player's play, pause and skip buttons work on the lock screen.")
            Button("Preview for 6 seconds") { previewLockWidgets() }
                .disabled(!settings.lockWidgetsEnabled)
        }
        Section("Live activities (closed notch)") {
            Toggle("Now playing", isOn: $settings.notchShowMusic)
            Toggle("Charging", isOn: $settings.notchShowCharging)
            Toggle("Upcoming meetings", isOn: $settings.notchShowMeetings)
            Note("Timers always show while they are running.")
        }
        Section("Tabs") {
            Toggle("Quick toggles (dark mode, mic, AirPods, Finder…)", isOn: $settings.notchShowToggles)
            Toggle("File shelf", isOn: $settings.notchShowShelf)
            if settings.notchShowShelf {
                Toggle("Put new screenshots on the shelf", isOn: $settings.shelfScreenshots).padding(.leading, 16)
                Toggle("Open the notch when one is taken", isOn: $settings.shelfScreenshotsOpen).padding(.leading, 16)
                    .disabled(!settings.shelfScreenshots)
            }
            Toggle("Clipboard history", isOn: $settings.notchShowClipboard)
            Toggle("Timer", isOn: $settings.notchShowTimer)
            Toggle("System stats (CPU, memory, network)", isOn: $settings.notchShowStats)
            Toggle("Local servers (ports in use, with Open and Stop)", isOn: $settings.notchShowPorts)
            Toggle("Calendar", isOn: $settings.notchShowCalendar)
        }
        .disabled(!settings.notchEnabled)
        if settings.notchShowCalendar {
            CalendarSettings().disabled(!settings.notchEnabled)
        }
    }

    @ViewBuilder private var dock: some View {
        Section {
            Toggle("Show window previews when hovering Dock icons", isOn: $settings.dockPreviewsEnabled)
        }
        Section("Previews") {
            SliderRow(title: "Thumbnail width", value: $settings.previewWidth, range: 140...340, step: 10, unit: "pt")
            Toggle("Show minimize and close buttons on hover", isOn: $settings.previewShowControls)
            Toggle("Include windows on other desktops", isOn: $settings.previewOtherSpaces)
            SliderRow(title: "Hide after leaving", value: $settings.previewHideDelay, range: 0.1...1.5, step: 0.05, unit: "s")
        }
        .disabled(!settings.dockPreviewsEnabled)
    }

    @ViewBuilder private var switcher: some View {
        Section {
            Toggle("Enable the window switcher", isOn: $settings.switcherEnabled)
        }
        Section("Shortcut") {
            Picker("Hold", selection: $settings.switcherShortcut) {
                ForEach(SwitcherShortcut.allCases) { Text($0.label).tag($0) }
            }
            Note("Hold \(settings.switcherShortcut.short) and press Tab to step forward, add ⇧ to go back. Arrows move, release \(settings.switcherShortcut.short) to switch. Start typing to search (the switcher then stays open: Return switches), ` cycles filters, ⌫ on an empty search closes the selected window, Esc cancels.")
        }
        Section("Windows") {
            Toggle("Include minimized windows", isOn: $settings.switcherMinimized)
            Toggle("Include windows on other desktops", isOn: $settings.switcherOtherSpaces)
        }
        Section("Layout") {
            SliderRow(title: "Thumbnail width", value: $settings.switcherWidth, range: 130...300, step: 10, unit: "pt")
            Stepper("Up to \(settings.switcherMaxColumns) per row", value: $settings.switcherMaxColumns, in: 2...10)
        }
        .disabled(!settings.switcherEnabled)
    }

    @ViewBuilder private var launcher: some View {
        Section {
            Toggle("Launcher", isOn: $settings.launcherEnabled)
        }
        Section("Opening") {
            Toggle("Shortcut ⌥⌘L", isOn: $settings.launcherHotKey)
            Toggle("Shortcut ⌥ Tab", isOn: $settings.launcherOptionTab)
                .disabled(settings.switcherShortcut != .commandTab)
            if settings.switcherShortcut != .commandTab {
                Note("⌥ Tab is in use by the window switcher. Set the switcher to ⌘ Tab to open the launcher with ⌥ Tab.")
            }
            Picker("Hot corner", selection: $settings.hotCorner) {
                ForEach(HotCorner.allCases) { Text($0.label).tag($0) }
            }
        }
        Section("Grid") {
            Stepper("Columns: \(settings.columns)", value: $settings.columns, in: 4...10)
            Stepper("Rows: \(settings.rows)", value: $settings.rows, in: 3...7)
            SliderRow(title: "Icon size", value: $settings.iconSize, range: 48...112, step: 4, unit: "pt")
        }
        Section("Layout") {
            Button("Reset layout to A–Z", role: .destructive, action: resetLauncher)
            Note("Removes folders and custom order. Apps are sorted alphabetically again.")
        }
        Section("Clipboard history") {
            Toggle("Keep clipboard history", isOn: $settings.clipboardEnabled)
            Toggle("Shortcut ⌥⌘V", isOn: $settings.clipboardHotKey)
                .disabled(!settings.clipboardEnabled)
            Toggle("Paste when you pick an item", isOn: $settings.clipboardPaste)
                .disabled(!settings.clipboardEnabled)
            Picker("Keep", selection: $settings.clipboardLimit) {
                Text("50 items").tag(50)
                Text("200 items").tag(200)
                Text("500 items").tag(500)
                Text("1,000 items").tag(1000)
            }
            .disabled(!settings.clipboardEnabled)
            Button("Clear History", role: .destructive) { ClipboardHistory.shared.clear() }
            Note("Stays on this Mac. Copies from password managers, and anything they mark as private, are never kept. Pinned items are kept until you unpin them.")
        }
    }

    @ViewBuilder private var permissions: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                VStack(spacing: 12) {
                    PermissionRow(title: "Accessibility", detail: "Dock previews, window switcher, focusing windows",
                                  granted: Permissions.accessibility, request: Permissions.requestAccessibility)
                    Divider()
                    PermissionRow(title: "Screen Recording", detail: "Live window thumbnails and titles",
                                  granted: Permissions.screenRecording, request: Permissions.requestScreenRecording)
                    PermissionRow(title: "Calendars", detail: "Events and Join buttons in the notch",
                                  granted: CalendarService.shared.granted, request: { CalendarService.shared.requestAccess() })
                }
            }
        }
        Section("Automation") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Music and Spotify")
                    Text("Asked the first time Harbor reads what's playing").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Settings…", action: Permissions.openAutomation)
            }
        }
    }

    @ViewBuilder private var about: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Harbor").font(.title2.weight(.semibold))
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                        .foregroundStyle(.secondary)
                    Text("Notch island · Dock previews · Window switcher · Launcher")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
        }
        UpdatesSection()
        Section {
            Button("Reset all settings", role: .destructive) { AppSettings.resetAll(); NSApp.terminate(nil) }
            Note("Harbor quits after resetting. Your launcher layout is kept.")
            Button("Quit Harbor") { NSApp.terminate(nil) }
        }
    }
}

// MARK: - Excluded apps

private struct ExcludedAppsPane: View {
    @ObservedObject var settings: AppSettings

    private var candidates: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil
                && $0.bundleIdentifier != Bundle.main.bundleIdentifier
                && !settings.excludedBundleIDs.contains($0.bundleIdentifier!) }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    var body: some View {
        Section {
            Note("Excluded apps never appear in the window switcher or get Dock previews.")
        }
        Section("Excluded") {
            if settings.excludedBundleIDs.isEmpty {
                Text("No apps excluded").foregroundStyle(.secondary)
            }
            ForEach(settings.excludedBundleIDs, id: \.self) { id in
                HStack(spacing: 10) {
                    AppIconView(bundleID: id).frame(width: 22, height: 22)
                    Text(AppIconView.name(for: id))
                    Spacer()
                    Button {
                        settings.excludedBundleIDs.removeAll { $0 == id }
                    } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                    .buttonStyle(.plain)
                }
            }
        }
        Section {
            Menu("Add a running app…") {
                ForEach(candidates, id: \.processIdentifier) { app in
                    Button(app.localizedName ?? app.bundleIdentifier!) {
                        settings.excludedBundleIDs.append(app.bundleIdentifier!)
                    }
                }
            }
        }
    }
}

private struct AppIconView: View {
    let bundleID: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
        }
    }

    static func name(for id: String) -> String {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first, let n = app.localizedName { return n }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return url.deletingPathExtension().lastPathComponent
        }
        return id
    }
}

// MARK: - Rows

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String

    var body: some View {
        HStack {
            Text(title)
            Slider(value: $value, in: range, step: step)
            Text(step < 1 ? String(format: "%.2f%@", value, unit) : "\(Int(value)) \(unit)")
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
        }
    }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.caption).foregroundStyle(.secondary) }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let request: () -> Void

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title3)
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted { Text("Granted").foregroundStyle(.secondary) } else { Button("Grant…", action: request) }
        }
    }
}
