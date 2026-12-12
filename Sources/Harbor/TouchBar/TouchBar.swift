import AppKit
import SwiftUI

/// Harbor on the Touch Bar (13" MacBook Pro 2016–2022): a Harbor button in the Control Strip that opens
/// Harbor's own bar with the player, Keep Awake, live stats and shortcuts, over any app.
/// Uses the same private DFRFoundation calls other Touch Bar tools rely on; does nothing on Macs without one.
@MainActor
final class TouchBarController: NSObject, NSTouchBarDelegate {
    static let trayID = NSTouchBarItem.Identifier("local.harbor.touchbar.tray")
    static let mainID = NSTouchBarItem.Identifier("local.harbor.touchbar.main")

    struct Actions {
        var clipboard: () -> Void = {}
        var launcher: () -> Void = {}
        var notch: () -> Void = {}
    }

    private let player: NowPlaying
    private let actions: Actions
    private var tray: NSCustomTouchBarItem?
    private var shown = false
    private lazy var bar: NSTouchBar = {
        let b = NSTouchBar()
        b.delegate = self
        b.defaultItemIdentifiers = [Self.mainID]
        return b
    }()

    init(player: NowPlaying, actions: Actions) {
        self.player = player
        self.actions = actions
    }

    /// True on Macs with a Touch Bar (it reports a screen size; zero elsewhere).
    static let available: Bool = (DFR.screenSize?().width ?? 0) > 0

    func setEnabled(_ on: Bool) {
        guard Self.available else { return }
        if on { install() } else { uninstall() }
    }

    private func install() {
        guard tray == nil else { return }
        let item = NSCustomTouchBarItem(identifier: Self.trayID)
        let icon = NSImage(named: NSImage.applicationIconName) ?? NSApp.applicationIconImage!
        let button = NSButton(image: Self.trayIcon(icon), target: self, action: #selector(toggleBar))
        button.bezelColor = .clear
        item.view = button
        tray = item
        _ = (NSTouchBarItem.self as AnyObject).perform(Selector(("addSystemTrayItem:")), with: item)
        DFR.closeBox?(true)
        // The icon only sits in the Control Strip while Harbor's bar is minimized, so open it once and tuck it away.
        present()
        minimize()
    }

    private func uninstall() {
        guard let item = tray else { return }
        dismiss()
        DFR.setPresence?(Self.trayID.rawValue as NSString, false)
        _ = (NSTouchBarItem.self as AnyObject).perform(Selector(("removeSystemTrayItem:")), with: item)
        tray = nil
    }

    @objc private func toggleBar() { present() }

    func present() {
        guard tray != nil else { return }
        _ = (NSTouchBar.self as AnyObject).perform(Selector(("presentSystemModalTouchBar:systemTrayItemIdentifier:")),
                                                   with: bar, with: Self.trayID.rawValue as NSString)
        DFR.setPresence?(Self.trayID.rawValue as NSString, true)
    }

    /// Back to the normal Touch Bar, keeping the Harbor icon in the Control Strip.
    func minimize() {
        _ = (NSTouchBar.self as AnyObject).perform(Selector(("minimizeSystemModalTouchBar:")), with: bar)
        DFR.setPresence?(Self.trayID.rawValue as NSString, true)
    }

    func dismiss() {
        _ = (NSTouchBar.self as AnyObject).perform(Selector(("dismissSystemModalTouchBar:")), with: bar)
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard id == Self.mainID else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        let host = TouchBarHost(rootView: HarborTouchBar(player: player, actions: actions, close: { [weak self] in self?.minimize() }))
        host.onShow = { [weak self] visible in self?.visibilityChanged(visible) }
        item.view = host
        return item
    }

    /// Live stats only sample while the bar is on screen.
    private func visibilityChanged(_ visible: Bool) {
        guard visible != shown else { return }
        shown = visible
        visible ? SystemStats.shared.start() : SystemStats.shared.stop()
        // Closing with × can take the Harbor icon out of the Control Strip; put it back.
        if !visible { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.keepIcon() } }
    }

    private func keepIcon() {
        guard tray != nil else { return }
        DFR.setPresence?(Self.trayID.rawValue as NSString, true)
    }

    private static func trayIcon(_ icon: NSImage) -> NSImage {
        let size = NSSize(width: 22, height: 22)
        return NSImage(size: size, flipped: false) { r in icon.draw(in: r); return true }
    }
}

private enum DFR {
    static let handle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)
    typealias Presence = @convention(c) (NSString, Bool) -> Void
    typealias CloseBox = @convention(c) (Bool) -> Void
    typealias ScreenSize = @convention(c) () -> CGSize
    static let screenSize: ScreenSize? = handle.flatMap { dlsym($0, "DFRGetScreenSize") }
        .map { unsafeBitCast($0, to: ScreenSize.self) }
    static let setPresence: Presence? = handle.flatMap { dlsym($0, "DFRElementSetControlStripPresenceForIdentifier") }
        .map { unsafeBitCast($0, to: Presence.self) }
    static let closeBox: CloseBox? = handle.flatMap { dlsym($0, "DFRSystemModalShowsCloseBoxWhenFrontMost") }
        .map { unsafeBitCast($0, to: CloseBox.self) }
}

/// Tells the controller when the bar appears and goes away.
final class TouchBarHost<V: View>: NSHostingView<V> {
    var onShow: (Bool) -> Void = { _ in }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onShow(window != nil)
    }
}

// MARK: - The bar

struct HarborTouchBar: View {
    @ObservedObject var player: NowPlaying
    @ObservedObject var awake = KeepAwake.shared
    @ObservedObject var stats = SystemStats.shared
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var cal = CalendarService.shared
    let actions: TouchBarController.Actions
    let close: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if settings.notchShowCalendar, let m = cal.soon, m.meeting != nil {
                Button { cal.join(m) } label: {
                    Label("Join", systemImage: "video.fill").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white).frame(height: 30).padding(.horizontal, 10)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.green))
                }
                .buttonStyle(.plain)
                divider
            }
            if settings.touchBarMusic && player.hasTrack { music; divider }
            if settings.touchBarKeepAwake && settings.keepAwakeEnabled { keepAwake; divider }
            if settings.touchBarStats { statsView; divider }
            if settings.touchBarShortcuts { shortcuts }
        }
        .frame(height: 30)
        .padding(.horizontal, 2)
        .fixedSize()
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.15)).frame(width: 1, height: 18)
    }

    // Player: artwork, title, controls.
    private var music: some View {
        HStack(spacing: 6) {
            Group {
                if let art = player.artwork {
                    Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: 26, height: 26).background(Color.white.opacity(0.1)).clipShape(RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 0) {
                Text(player.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                if !player.artist.isEmpty {
                    Text(player.artist).font(.system(size: 9)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
            }
            .frame(width: 92, alignment: .leading)
            BarButton(symbol: "backward.fill") { player.send("previous track") }
            BarButton(symbol: player.isBrowser ? "playpause.fill" : (player.isPlaying ? "pause.fill" : "play.fill"), width: 38) {
                player.send("playpause")
            }
            BarButton(symbol: "forward.fill") { player.send("next track") }
        }
        .foregroundStyle(.white)
    }

    // Keep Awake: cup toggles it, chips pick how long.
    private var keepAwake: some View {
        HStack(spacing: 4) {
            BarButton(symbol: awake.isOn ? "cup.and.heat.waves.fill" : "cup.and.saucer",
                      tint: awake.isOn ? .orange : nil) { awake.toggle() }
            if awake.isOn && awake.until != .distantFuture {
                TimelineView(.periodic(from: .now, by: 15)) { _ in
                    Text(short(awake.remaining))
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.orange)
                        .frame(minWidth: 34)
                }
            }
            ForEach([("1h", 3600.0), ("2h", 7200.0)], id: \.0) { c in
                BarChip(label: c.0, lit: awake.isOn && awake.picked == c.1) { awake.start(c.1) }
            }
            BarChip(label: "∞", lit: awake.isOn && awake.picked == nil) { awake.start(nil) }
        }
    }

    private func short(_ s: String) -> String {
        s.replacingOccurrences(of: " left", with: "").replacingOccurrences(of: " min", with: "m").replacingOccurrences(of: " h", with: "h")
    }

    // CPU and memory, stacked, with little bars.
    private var statsView: some View {
        VStack(alignment: .leading, spacing: 2) {
            meter("CPU", stats.cpu, .green)
            meter("RAM", stats.memoryTotal > 0 ? Double(stats.memoryUsed) / Double(stats.memoryTotal) : 0, .blue)
        }
        .frame(width: 84, alignment: .leading)
    }

    private func meter(_ name: String, _ value: Double, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(name).font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.55)).frame(width: 22, alignment: .leading)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15))
                Capsule().fill(value > 0.85 ? Color.red : color).frame(width: max(3, 28 * min(1, value)))
            }
            .frame(width: 28, height: 3)
            Text("\(Int((value * 100).rounded()))%").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                .foregroundStyle(.white).frame(width: 28, alignment: .trailing)
        }
    }

    private var shortcuts: some View {
        HStack(spacing: 4) {
            if settings.clipboardEnabled { BarButton(symbol: "doc.on.clipboard") { actions.clipboard() } }
            if settings.launcherEnabled { BarButton(symbol: "square.grid.3x3.fill") { actions.launcher() } }
            if settings.notchEnabled { BarButton(symbol: "rectangle.topthird.inset.filled") { actions.notch() } }
        }
    }
}

private struct BarButton: View {
    let symbol: String
    var width: CGFloat = 30
    var tint: Color?
    var plain = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint ?? .white)
                .frame(width: width, height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(plain ? 0 : (tint == nil ? 0.16 : 0.22))))
        }
        .buttonStyle(.plain)
    }
}

private struct BarChip: View {
    let label: String
    let lit: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(lit ? Color.black : Color.white)
                .frame(width: 26, height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(lit ? Color.orange : Color.white.opacity(0.16)))
        }
        .buttonStyle(.plain)
    }
}
