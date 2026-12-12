import AppKit
import Combine
import ServiceManagement

enum HotCorner: String, CaseIterable, Identifiable {
    case none, topLeft, topRight, bottomLeft, bottomRight
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: "Off"
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        }
    }
}

enum SwitcherShortcut: String, CaseIterable, Identifiable {
    case optionTab, commandTab
    var id: String { rawValue }
    var label: String { self == .optionTab ? "⌥ Tab" : "⌘ Tab (replaces the app switcher)" }
    var short: String { self == .optionTab ? "⌥" : "⌘" }
}

enum FullScreenHide: String, CaseIterable, Identifiable {
    case never, video, always
    var id: String { rawValue }
    var label: String {
        switch self {
        case .never: "Never"
        case .video: "Videos and browsers"
        case .always: "Any full-screen app"
        }
    }
}

enum GlassTint: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// Every user preference, persisted in UserDefaults.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private static let d = UserDefaults.standard

    // General
    @Published var showMenuBarIcon: Bool { didSet { save(showMenuBarIcon, "showMenuBarIcon") } }
    /// Clicking the menu bar icon opens the panel (tools in tabs); off gives the plain menu.
    @Published var menuBarPanel: Bool { didSet { save(menuBarPanel, "menuBarPanel") } }
    @Published var glassTint: GlassTint { didSet { save(glassTint.rawValue, "glassTint") } }
    @Published var excludedBundleIDs: [String] { didSet { save(excludedBundleIDs, "excludedBundleIDs") } }

    // Notch
    @Published var notchEnabled: Bool { didSet { save(notchEnabled, "notchEnabled") } }
    @Published var notchOpenOnHover: Bool { didSet { save(notchOpenOnHover, "notchOpenOnHover") } }
    @Published var notchHoverDelay: Double { didSet { save(notchHoverDelay, "notchHoverDelay") } }
    @Published var notchCloseDelay: Double { didSet { save(notchCloseDelay, "notchCloseDelay") } }
    @Published var notchOpenOnDrag: Bool { didSet { save(notchOpenOnDrag, "notchOpenOnDrag") } }
    @Published var notchShowMusic: Bool { didSet { save(notchShowMusic, "notchShowMusic") } }
    @Published var notchShowCharging: Bool { didSet { save(notchShowCharging, "notchShowCharging") } }
    @Published var notchShowShelf: Bool { didSet { save(notchShowShelf, "notchShowShelf") } }
    @Published var notchShowClipboard: Bool { didSet { save(notchShowClipboard, "notchShowClipboard") } }
    @Published var notchShowTimer: Bool { didSet { save(notchShowTimer, "notchShowTimer") } }
    @Published var notchShowStats: Bool { didSet { save(notchShowStats, "notchShowStats") } }
    @Published var notchShowPorts: Bool { didSet { save(notchShowPorts, "notchShowPorts") } }
    @Published var notchShowToggles: Bool { didSet { save(notchShowToggles, "notchShowToggles") } }
    @Published var notchShowCalendar: Bool { didSet { save(notchShowCalendar, "notchShowCalendar") } }
    @Published var notchShowMeetings: Bool { didSet { save(notchShowMeetings, "notchShowMeetings") } }
    @Published var calendarPopOpen: Bool { didSet { save(calendarPopOpen, "calendarPopOpen") } }
    @Published var shelfScreenshots: Bool { didSet { save(shelfScreenshots, "shelfScreenshots") } }
    @Published var shelfScreenshotsOpen: Bool { didSet { save(shelfScreenshotsOpen, "shelfScreenshotsOpen") } }
    @Published var calendarHidden: [String] { didSet { save(calendarHidden, "calendarHidden") } }
    /// Order of the notch's pages (NotchTab raw values); missing ones go at the end.
    @Published var notchTabOrder: [String] { didSet { save(notchTabOrder, "notchTabOrder") } }
    /// Quick toggles pinned to the notch's main page (QuickToggle raw values), at most 4.
    @Published var homeToggles: [String] { didSet { save(homeToggles, "homeToggles") } }
    @Published var lyricsEnabled: Bool { didSet { save(lyricsEnabled, "lyricsEnabled") } }
    @Published var lyricsInClosedNotch: Bool { didSet { save(lyricsInClosedNotch, "lyricsInClosedNotch") } }
    @Published var browserMedia: Bool { didSet { save(browserMedia, "browserMedia") } }
    @Published var fullScreenHide: FullScreenHide { didSet { save(fullScreenHide.rawValue, "fullScreenHide") } }
    @Published var notchOnLockScreen: Bool { didSet { save(notchOnLockScreen, "notchOnLockScreen") } }
    @Published var lockWidgetsEnabled: Bool { didSet { save(lockWidgetsEnabled, "lockWidgetsEnabled") } }
    @Published var lockWidgetMusic: Bool { didSet { save(lockWidgetMusic, "lockWidgetMusic") } }
    @Published var lockWidgetBattery: Bool { didSet { save(lockWidgetBattery, "lockWidgetBattery") } }
    /// Top of the lock screen widgets, as a share of the screen height from the top.
    @Published var lockWidgetsTop: Double { didSet { save(lockWidgetsTop, "lockWidgetsTop") } }
    @Published var lockWidgetWeather: Bool { didSet { save(lockWidgetWeather, "lockWidgetWeather") } }
    @Published var lockWidgetDevices: Bool { didSet { save(lockWidgetDevices, "lockWidgetDevices") } }

    // Dock previews
    @Published var dockPreviewsEnabled: Bool { didSet { save(dockPreviewsEnabled, "dockPreviewsEnabled") } }
    @Published var previewWidth: Double { didSet { save(previewWidth, "previewWidth") } }
    @Published var previewShowControls: Bool { didSet { save(previewShowControls, "previewShowControls") } }
    @Published var previewOtherSpaces: Bool { didSet { save(previewOtherSpaces, "previewOtherSpaces") } }
    @Published var previewHideDelay: Double { didSet { save(previewHideDelay, "previewHideDelay") } }

    // Switcher
    @Published var switcherEnabled: Bool { didSet { save(switcherEnabled, "switcherEnabled") } }
    @Published var switcherShortcut: SwitcherShortcut { didSet { save(switcherShortcut.rawValue, "switcherShortcut") } }
    @Published var switcherWidth: Double { didSet { save(switcherWidth, "switcherWidth") } }
    @Published var switcherMinimized: Bool { didSet { save(switcherMinimized, "switcherMinimized") } }
    @Published var switcherOtherSpaces: Bool { didSet { save(switcherOtherSpaces, "switcherOtherSpaces") } }
    @Published var switcherMaxColumns: Int { didSet { save(switcherMaxColumns, "switcherMaxColumns") } }

    // Launcher
    @Published var launcherHotKey: Bool { didSet { save(launcherHotKey, "launcherHotKey") } }
    @Published var launcherOptionTab: Bool { didSet { save(launcherOptionTab, "launcherOptionTab") } }
    @Published var hotCorner: HotCorner { didSet { save(hotCorner.rawValue, "hotCorner") } }
    @Published var columns: Int { didSet { save(columns, "columns") } }
    @Published var rows: Int { didSet { save(rows, "rows") } }
    @Published var iconSize: Double { didSet { save(iconSize, "iconSize") } }

    // Clipboard history
    // Features you can switch off entirely (hidden from the sidebar, Home and menus)
    @Published var launcherEnabled: Bool { didSet { save(launcherEnabled, "launcherEnabled") } }
    @Published var cleanerEnabled: Bool { didSet { save(cleanerEnabled, "cleanerEnabled") } }
    @Published var uninstallerEnabled: Bool { didSet { save(uninstallerEnabled, "uninstallerEnabled") } }
    @Published var largeFilesEnabled: Bool { didSet { save(largeFilesEnabled, "largeFilesEnabled") } }
    @Published var keepAwakeEnabled: Bool { didSet { save(keepAwakeEnabled, "keepAwakeEnabled") } }
    @Published var keepAwakeDisplay: Bool { didSet { save(keepAwakeDisplay, "keepAwakeDisplay") } }
    @Published var keepAwakeBatteryStop: Bool { didSet { save(keepAwakeBatteryStop, "keepAwakeBatteryStop") } }
    @Published var touchBarEnabled: Bool { didSet { save(touchBarEnabled, "touchBarEnabled") } }
    @Published var touchBarMusic: Bool { didSet { save(touchBarMusic, "touchBarMusic") } }
    @Published var touchBarKeepAwake: Bool { didSet { save(touchBarKeepAwake, "touchBarKeepAwake") } }
    @Published var touchBarStats: Bool { didSet { save(touchBarStats, "touchBarStats") } }
    @Published var touchBarShortcuts: Bool { didSet { save(touchBarShortcuts, "touchBarShortcuts") } }
    @Published var homeShowStorage: Bool { didSet { save(homeShowStorage, "homeShowStorage") } }
    @Published var homeShowBattery: Bool { didSet { save(homeShowBattery, "homeShowBattery") } }
    @Published var homeShowNowPlaying: Bool { didSet { save(homeShowNowPlaying, "homeShowNowPlaying") } }

    @Published var clipboardEnabled: Bool { didSet { save(clipboardEnabled, "clipboardEnabled") } }
    @Published var clipboardHotKey: Bool { didSet { save(clipboardHotKey, "clipboardHotKey") } }
    @Published var clipboardPaste: Bool { didSet { save(clipboardPaste, "clipboardPaste") } }
    @Published var clipboardLimit: Int { didSet { save(clipboardLimit, "clipboardKeep") } }

    private func save(_ value: Any, _ key: String) { Self.d.set(value, forKey: key) }
    private static func get<T>(_ key: String, _ fallback: T) -> T { d.object(forKey: key) as? T ?? fallback }

    private init() {
        showMenuBarIcon = Self.get("showMenuBarIcon", true)
        menuBarPanel = Self.get("menuBarPanel", true)
        glassTint = GlassTint(rawValue: Self.get("glassTint", "auto")) ?? .auto
        excludedBundleIDs = Self.get("excludedBundleIDs", ["com.electron.wispr-flow"])

        notchEnabled = Self.get("notchEnabled", true)
        notchOpenOnHover = Self.get("notchOpenOnHover", true)
        notchHoverDelay = Self.get("notchHoverDelay", 0.0)
        notchCloseDelay = Self.get("notchCloseDelay", 0.3)
        notchOpenOnDrag = Self.get("notchOpenOnDrag", true)
        notchShowMusic = Self.get("notchShowMusic", true)
        notchShowCharging = Self.get("notchShowCharging", true)
        notchShowShelf = Self.get("notchShowShelf", true)
        notchShowClipboard = Self.get("notchShowClipboard", true)
        notchShowTimer = Self.get("notchShowTimer", true)
        notchShowStats = Self.get("notchShowStats", true)
        notchShowPorts = Self.get("notchShowPorts", true)
        notchShowToggles = Self.get("notchShowToggles", true)
        notchShowCalendar = Self.get("notchShowCalendar", true)
        notchShowMeetings = Self.get("notchShowMeetings", true)
        calendarPopOpen = Self.get("calendarPopOpen", true)
        shelfScreenshots = Self.get("shelfScreenshots", true)
        shelfScreenshotsOpen = Self.get("shelfScreenshotsOpen", true)
        calendarHidden = Self.get("calendarHidden", [String]())
        notchTabOrder = Self.get("notchTabOrder", [String]())
        homeToggles = Self.get("homeToggles", ["darkMode", "mic", "headphones", "nightShift"])
        lyricsEnabled = Self.get("lyricsEnabled", true)
        lyricsInClosedNotch = Self.get("lyricsInClosedNotch", true)
        browserMedia = Self.get("browserMedia", true)
        fullScreenHide = FullScreenHide(rawValue: Self.get("fullScreenHide", "video")) ?? .video
        notchOnLockScreen = Self.get("notchOnLockScreen", true)
        lockWidgetsEnabled = Self.get("lockWidgetsEnabled", true)
        lockWidgetMusic = Self.get("lockWidgetMusic", true)
        lockWidgetBattery = Self.get("lockWidgetBattery", true)
        lockWidgetWeather = Self.get("lockWidgetWeather", true)
        lockWidgetsTop = Self.get("lockWidgetsTop", 0.3)
        lockWidgetDevices = Self.get("lockWidgetDevices", true)

        dockPreviewsEnabled = Self.get("dockPreviewsEnabled", true)
        previewWidth = Self.get("previewWidth", 200.0)
        previewShowControls = Self.get("previewShowControls", true)
        previewOtherSpaces = Self.get("previewOtherSpaces", true)
        previewHideDelay = Self.get("previewHideDelay", 0.3)

        switcherEnabled = Self.get("switcherEnabled", true)
        switcherShortcut = SwitcherShortcut(rawValue: Self.get("switcherShortcut", "commandTab")) ?? .optionTab
        switcherWidth = Self.get("switcherWidth", 220.0)
        switcherMinimized = Self.get("switcherMinimized", true)
        switcherOtherSpaces = Self.get("switcherOtherSpaces", true)
        switcherMaxColumns = Self.get("switcherMaxColumns", 6)

        launcherHotKey = Self.get("launcherHotKey", true)
        launcherOptionTab = Self.get("launcherOptionTab", true)
        hotCorner = HotCorner(rawValue: Self.get("hotCorner", "none")) ?? .none
        columns = Self.get("columns", 7)
        rows = Self.get("rows", 5)
        iconSize = Self.get("iconSize", 76.0)
        clipboardEnabled = Self.get("clipboardEnabled", true)
        launcherEnabled = Self.get("launcherEnabled", true)
        cleanerEnabled = Self.get("cleanerEnabled", true)
        uninstallerEnabled = Self.get("uninstallerEnabled", true)
        largeFilesEnabled = Self.get("largeFilesEnabled", true)
        homeShowStorage = Self.get("homeShowStorage", true)
        touchBarEnabled = Self.get("touchBarEnabled", true)
        touchBarMusic = Self.get("touchBarMusic", true)
        touchBarKeepAwake = Self.get("touchBarKeepAwake", true)
        touchBarStats = Self.get("touchBarStats", true)
        touchBarShortcuts = Self.get("touchBarShortcuts", true)
        keepAwakeEnabled = Self.get("keepAwakeEnabled", true)
        keepAwakeDisplay = Self.get("keepAwakeDisplay", true)
        keepAwakeBatteryStop = Self.get("keepAwakeBatteryStop", true)
        homeShowBattery = Self.get("homeShowBattery", true)
        homeShowNowPlaying = Self.get("homeShowNowPlaying", true)
        clipboardHotKey = Self.get("clipboardHotKey", true)
        clipboardPaste = Self.get("clipboardPaste", true)
        clipboardLimit = Self.get("clipboardKeep", 200)
    }

    /// Clears every stored preference (used by "Reset all settings").
    static func resetAll() {
        if let id = Bundle.main.bundleIdentifier {
            let keep = d.object(forKey: "launcher.layout")
            d.removePersistentDomain(forName: id)
            if let keep { d.set(keep, forKey: "launcher.layout") }
            d.set(true, forKey: "didOnboard")
        }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        }
    }

    func isExcluded(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return excludedBundleIDs.contains(id)
    }
}

enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        open("Privacy_Accessibility")
    }

    static func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() { open("Privacy_ScreenCapture") }
    }

    static func openAutomation() { open("Privacy_Automation") }

    private static func open(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
