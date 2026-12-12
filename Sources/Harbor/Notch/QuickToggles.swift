import AppKit
import CoreAudio
import IOBluetooth
import SwiftUI

/// One-tap system switches for the notch: appearance, Night Shift, mic, headphones, Finder, screen.
@MainActor
final class QuickToggles: ObservableObject {
    static let shared = QuickToggles()

    @Published private(set) var darkMode = false
    @Published private(set) var nightShift = false
    @Published private(set) var nightShiftAvailable = false
    @Published private(set) var micMuted = false
    @Published private(set) var headphones: (name: String, connected: Bool)?
    @Published private(set) var desktopHidden = false
    @Published private(set) var hiddenFiles = false
    @Published private(set) var busy: String?

    func refresh() {
        darkMode = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let finder = UserDefaults(suiteName: "com.apple.finder")
        desktopHidden = (finder?.object(forKey: "CreateDesktop") as? Bool).map { !$0 } ?? false
        hiddenFiles = finder?.bool(forKey: "AppleShowAllFiles") ?? false
        micMuted = Mic.isMuted
        let ns = NightShift.status
        nightShiftAvailable = ns != nil
        nightShift = ns ?? false
        headphones = Headphones.best.map { (Headphones.shortName($0.nameOrAddress ?? "Headphones"), $0.isConnected()) }
    }

    // MARK: Actions

    func toggleDarkMode() {
        let want = !darkMode
        darkMode = want
        run("System Events") {
            var err: NSDictionary?
            NSAppleScript(source: "tell application \"System Events\" to tell appearance preferences to set dark mode to \(want)")?
                .executeAndReturnError(&err)
        }
    }

    func toggleNightShift() {
        nightShift.toggle()
        NightShift.set(nightShift)
    }

    func toggleMic() {
        Mic.setMuted(!micMuted)
        micMuted = Mic.isMuted
    }

    func toggleHeadphones() {
        guard let d = Headphones.best else { return }
        busy = "headphones"
        let wasConnected = d.isConnected()
        Task.detached {
            _ = wasConnected ? d.closeConnection() : d.openConnection()
            await MainActor.run { self.busy = nil; self.refresh() }
        }
    }

    /// Both Finder settings take effect when Finder restarts (its windows come back).
    func toggleDesktopIcons() {
        desktopHidden.toggle()
        finderDefault("CreateDesktop", !desktopHidden)
    }

    func toggleHiddenFiles() {
        hiddenFiles.toggle()
        finderDefault("AppleShowAllFiles", hiddenFiles)
    }

    func lockScreen() {
        typealias Fn = @convention(c) () -> Void
        if let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let sym = dlsym(h, "SACLockScreenImmediate") {
            unsafeBitCast(sym, to: Fn.self)()
        }
    }

    func sleepDisplay() { shell("/usr/bin/pmset", ["displaysleepnow"]) }

    private func finderDefault(_ key: String, _ value: Bool) {
        shell("/usr/bin/defaults", ["write", "com.apple.finder", key, "-bool", value ? "true" : "false"])
        shell("/usr/bin/killall", ["Finder"])
    }

    private func run(_ what: String, _ work: @escaping @Sendable () -> Void) {
        busy = what
        Task.detached { work(); await MainActor.run { self.busy = nil; self.refresh() } }
    }

    private func shell(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
        p.waitUntilExit()
    }
}

// MARK: - Microphone (default input device)

enum Mic {
    private static var savedVolume: Float32 = 0.75

    private static var device: AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr && id != 0 ? id : nil
    }

    private static func address(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    }

    static var isMuted: Bool {
        guard let d = device else { return false }
        var addr = address(kAudioDevicePropertyMute)
        var mute: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectHasProperty(d, &addr), AudioObjectGetPropertyData(d, &addr, 0, nil, &size, &mute) == noErr, mute == 1 { return true }
        return volume(d).map { $0 < 0.01 } ?? false
    }

    /// Uses the device's mute switch when it has one, otherwise turns input volume to 0 and back.
    static func setMuted(_ on: Bool) {
        guard let d = device else { return }
        var addr = address(kAudioDevicePropertyMute)
        var settable: DarwinBoolean = false
        if AudioObjectHasProperty(d, &addr), AudioObjectIsPropertySettable(d, &addr, &settable) == noErr, settable.boolValue {
            var v: UInt32 = on ? 1 : 0
            AudioObjectSetPropertyData(d, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v)
            if !on, let vol = volume(d), vol < 0.01 { setVolume(d, savedVolume) }
            return
        }
        if on {
            if let v = volume(d), v > 0.01 { savedVolume = v }
            setVolume(d, 0)
        } else {
            setVolume(d, savedVolume)
        }
    }

    private static func volume(_ d: AudioDeviceID) -> Float32? {
        var addr = address(kAudioDevicePropertyVolumeScalar)
        guard AudioObjectHasProperty(d, &addr) else { return nil }
        var v: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(d, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    private static func setVolume(_ d: AudioDeviceID, _ v: Float32) {
        var addr = address(kAudioDevicePropertyVolumeScalar)
        var value = v
        AudioObjectSetPropertyData(d, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    }
}

// MARK: - Headphones (paired Bluetooth audio)

enum Headphones {
    /// "Sam's AirPods Pro" → "AirPods Pro".
    static func shortName(_ name: String) -> String {
        for mark in ["’s ", "'s "] {
            if let r = name.range(of: mark) { return String(name[r.upperBound...]) }
        }
        return name
    }

    /// AirPods first, then any other paired headphones; a connected one wins.
    static var best: IOBluetoothDevice? {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let audio = paired.filter {
            $0.deviceClassMajor == UInt32(kBluetoothDeviceClassMajorAudio)
                || ($0.name ?? "").localizedCaseInsensitiveContains("airpods")
                || ($0.name ?? "").localizedCaseInsensitiveContains("beats")
        }
        return audio.first { $0.isConnected() }
            ?? audio.first { ($0.name ?? "").localizedCaseInsensitiveContains("airpods") }
            ?? audio.first
    }
}

// MARK: - Night Shift (private CoreBrightness)

enum NightShift {
    private static let client: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let cls = NSClassFromString("CBBlueLightClient") as? NSObject.Type else { return nil }
        return cls.init()
    }()

    /// nil when this Mac has no Night Shift.
    static var status: Bool? {
        guard let c = client else { return nil }
        let sel = NSSelectorFromString("getBlueLightStatus:")
        guard c.responds(to: sel), let imp = c.method(for: sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool
        let buf = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 8)
        defer { buf.deallocate() }
        buf.initializeMemory(as: UInt8.self, repeating: 0, count: 64)
        guard unsafeBitCast(imp, to: Fn.self)(c, sel, buf) else { return nil }
        // Layout starts { BOOL active; BOOL enabled; … }
        return buf.load(fromByteOffset: 1, as: Bool.self)
    }

    static func set(_ on: Bool) {
        guard let c = client else { return }
        let sel = NSSelectorFromString("setEnabled:")
        guard c.responds(to: sel), let imp = c.method(for: sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Bool
        _ = unsafeBitCast(imp, to: Fn.self)(c, sel, on)
    }
}

// MARK: - The switches

enum QuickToggle: String, CaseIterable, Identifiable {
    case darkMode, nightShift, mic, headphones, desktop, hiddenFiles, lock, screenOff
    var id: String { rawValue }

    /// Lock and Screen Off are actions, not switches, so they never stay lit.
    @MainActor func available(_ t: QuickToggles) -> Bool {
        switch self {
        case .nightShift: t.nightShiftAvailable
        case .headphones: t.headphones != nil
        default: true
        }
    }

    @MainActor func title(_ t: QuickToggles) -> String {
        switch self {
        case .darkMode: "Dark Mode"
        case .nightShift: "Night Shift"
        case .mic: t.micMuted ? "Mic Off" : "Mic On"
        case .headphones: t.headphones?.connected == true ? "Connected" : "Connect"
        case .desktop: "Desktop"
        case .hiddenFiles: "Hidden Files"
        case .lock: "Lock"
        case .screenOff: "Screen Off"
        }
    }

    @MainActor func sub(_ t: QuickToggles) -> String? {
        switch self {
        case .headphones: t.headphones?.name
        case .desktop: t.desktopHidden ? "Icons hidden" : "Icons shown"
        case .hiddenFiles: t.hiddenFiles ? "Shown" : "Hidden"
        default: nil
        }
    }

    @MainActor func symbol(_ t: QuickToggles) -> String {
        switch self {
        case .darkMode: t.darkMode ? "moon.fill" : "sun.max.fill"
        case .nightShift: "sun.haze.fill"
        case .mic: t.micMuted ? "mic.slash.fill" : "mic.fill"
        case .headphones: "airpods.gen3"
        case .desktop: t.desktopHidden ? "eye.slash.fill" : "menubar.dock.rectangle"
        case .hiddenFiles: "doc.badge.ellipsis"
        case .lock: "lock.fill"
        case .screenOff: "display"
        }
    }

    @MainActor func isOn(_ t: QuickToggles) -> Bool {
        switch self {
        case .darkMode: t.darkMode
        case .nightShift: t.nightShift
        case .mic: t.micMuted
        case .headphones: t.headphones?.connected ?? false
        case .desktop: t.desktopHidden
        case .hiddenFiles: t.hiddenFiles
        case .lock, .screenOff: false
        }
    }

    @MainActor func busy(_ t: QuickToggles) -> Bool {
        switch self {
        case .darkMode: t.busy == "System Events"
        case .headphones: t.busy == "headphones"
        default: false
        }
    }

    var tint: Color {
        switch self {
        case .darkMode: .indigo
        case .nightShift: .orange
        case .mic: .red
        case .headphones: .blue
        case .desktop: .teal
        case .hiddenFiles: .purple
        case .lock, .screenOff: .gray
        }
    }

    @MainActor func run(_ t: QuickToggles) {
        switch self {
        case .darkMode: t.toggleDarkMode()
        case .nightShift: t.toggleNightShift()
        case .mic: t.toggleMic()
        case .headphones: t.toggleHeadphones()
        case .desktop: t.toggleDesktopIcons()
        case .hiddenFiles: t.toggleHiddenFiles()
        case .lock: t.lockScreen()
        case .screenOff: t.sleepDisplay()
        }
    }
}

@MainActor
private func pinMenu(_ k: QuickToggle) -> some View {
    let settings = AppSettings.shared
    let pinned = settings.homeToggles.contains(k.rawValue)
    return Group {
        if pinned {
            Button("Unpin from Home") { settings.homeToggles.removeAll { $0 == k.rawValue } }
        } else {
            Button(settings.homeToggles.count >= 4 ? "Pin to Home (replaces the first)" : "Pin to Home") {
                var list = settings.homeToggles
                if list.count >= 4 { list.removeFirst() }
                list.append(k.rawValue)
                settings.homeToggles = list
            }
        }
    }
}

// MARK: - Notch tab

struct TogglesTab: View {
    @ObservedObject var t = QuickToggles.shared
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                ForEach(QuickToggle.allCases.filter { $0.available(t) }) { k in
                    Tile(k.title(t), k.symbol(t), on: k.isOn(t), tint: k.tint, busy: k.busy(t), sub: k.sub(t),
                         pinned: settings.homeToggles.contains(k.rawValue)) { k.run(t) }
                        .contextMenu { pinMenu(k) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("Right-click a switch to pin it to Home.")
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.35))
        }
        .onAppear { t.refresh() }
    }
}

/// Up to four switches beside the battery on the main page.
struct PinnedToggles: View {
    @ObservedObject var t = QuickToggles.shared
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        HStack(spacing: 5) {
            ForEach(settings.homeToggles.compactMap(QuickToggle.init(rawValue:)).filter { $0.available(t) }) { k in
                MiniToggle(k: k)
            }
        }
        .onAppear { t.refresh() }
    }
}

private struct MiniToggle: View {
    let k: QuickToggle
    @ObservedObject var t = QuickToggles.shared
    @State private var hovering = false

    var body: some View {
        let on = k.isOn(t)
        Button { k.run(t) } label: {
            ZStack {
                Circle().fill(on ? AnyShapeStyle(k.tint.gradient) : AnyShapeStyle(Color.white.opacity(hovering ? 0.2 : 0.11)))
                if k.busy(t) { ProgressView().controlSize(.mini) }
                else { Image(systemName: k.symbol(t)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white) }
            }
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(k.title(t) + (k.sub(t).map { " · \($0)" } ?? ""))
        .contextMenu { pinMenu(k) }
        .animation(.easeOut(duration: 0.15), value: on)
    }
}

private struct Tile: View {
    let title: String
    let symbol: String
    let on: Bool
    let tint: Color
    var busy = false
    var sub: String?
    var pinned = false
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, _ symbol: String, on: Bool, tint: Color, busy: Bool = false, sub: String? = nil,
         pinned: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.on = on; self.tint = tint; self.busy = busy; self.sub = sub
        self.pinned = pinned; self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(on ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color.white.opacity(hovering ? 0.18 : 0.11)))
                    if busy { ProgressView().controlSize(.small) }
                    else { Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white) }
                }
                .frame(width: 44, height: 44)
                .shadow(color: on ? tint.opacity(0.5) : .clear, radius: 6)
                .overlay(alignment: .topTrailing) {
                    if pinned {
                        Image(systemName: "pin.circle.fill").font(.system(size: 12))
                            .foregroundStyle(.white, Color.accentColor).offset(x: 4, y: -3)
                    }
                }
                VStack(spacing: 1) {
                    Text(title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                    if let sub { Text(sub).font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.45)).lineLimit(1) }
                }
            }
            .frame(width: 70)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: on)
    }
}
