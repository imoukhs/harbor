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
        let meeting = settings.notchShowCalendar ? cal.soon.flatMap { $0.meeting != nil ? $0 : nil } : nil
        HStack(spacing: 6) {
            if let m = meeting { join(m) }
            if settings.touchBarMusic && player.hasTrack { music }
            if settings.touchBarKeepAwake && settings.keepAwakeEnabled { keepAwake }
            // A call's Join button needs the room; stats come back after.
            if settings.touchBarStats && meeting == nil { statsView }
            if settings.touchBarShortcuts { shortcuts }
        }
        .frame(height: 30)
        .fixedSize()
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: awake.isOn)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: player.hasTrack)
    }

    // MARK: Join

    private func join(_ m: CalEvent) -> some View {
        Button { cal.join(m) } label: {
            HStack(spacing: 6) {
                Image(systemName: "video.fill").font(.system(size: 12, weight: .bold))
                VStack(alignment: .leading, spacing: -1) {
                    Text("Join").font(.system(size: 11, weight: .bold))
                    Text(m.service ?? "Call").font(.system(size: 8.5, weight: .medium)).opacity(0.8)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .island(LinearGradient(colors: [Color(red: 0.2, green: 0.8, blue: 0.4), Color(red: 0.1, green: 0.6, blue: 0.3)],
                                   startPoint: .top, endPoint: .bottom))
        }
        .buttonStyle(Press())
    }

    // MARK: Music

    private var music: some View {
        let tint = ArtworkColor.of(player.artwork) ?? Color(white: 0.35)
        return HStack(spacing: 6) {
            Group {
                if let art = player.artwork {
                    Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(width: 24, height: 24)
            .background(Color.white.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: -1) {
                MarqueeText(text: player.title, font: .system(size: 11, weight: .semibold))
                MarqueeText(text: player.artist.isEmpty ? (player.player ?? "") : player.artist,
                            font: .system(size: 9, weight: .medium), speed: 20)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .frame(width: 88, alignment: .leading)
            HStack(spacing: 0) {
                Glyph(symbol: "backward.fill", size: 11) { player.send("previous track") }
                Glyph(symbol: player.isBrowser ? "playpause.fill" : (player.isPlaying ? "pause.fill" : "play.fill"), size: 15, width: 32) {
                    player.send("playpause")
                }
                Glyph(symbol: "forward.fill", size: 11) { player.send("next track") }
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 3).padding(.trailing, 2)
        .island(LinearGradient(colors: [tint.opacity(0.85), tint.opacity(0.45)], startPoint: .leading, endPoint: .trailing))
        .overlay(alignment: .bottom) {
            if !player.isBrowser && player.duration > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    GeometryReader { g in
                        Capsule().fill(Color.white.opacity(0.85))
                            .frame(width: max(2, g.size.width * min(1, player.elapsed(at: ctx.date) / player.duration)), height: 2)
                    }
                    .frame(height: 2)
                    .padding(.horizontal, 8)
                }
                .padding(.bottom, 1)
            }
        }
    }

    // MARK: Keep Awake

    private var keepAwake: some View {
        let on = awake.isOn
        return HStack(spacing: 2) {
            Glyph(symbol: on ? "cup.and.heat.waves.fill" : "cup.and.saucer", size: 13, width: 30) { awake.toggle() }
                .symbolEffect(.pulse, options: .repeating, isActive: on)
            if on && awake.until != .distantFuture {
                TimelineView(.periodic(from: .now, by: 15)) { _ in
                    Text(short(awake.remaining)).font(.system(size: 11, weight: .bold)).monospacedDigit()
                        .frame(minWidth: 32)
                }
            }
            ForEach([("1h", 3600.0 as TimeInterval?), ("2h", 7200), ("∞", nil)], id: \.0) { c in
                let lit = on && awake.picked == c.1
                Button { awake.start(c.1) } label: {
                    Text(c.0).font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(lit ? Color.orange : Color.white.opacity(on ? 0.95 : 0.8))
                        .frame(width: 26, height: 20)
                        .background(Capsule().fill(lit ? Color.white : Color.white.opacity(on ? 0.18 : 0.1)))
                }
                .buttonStyle(Press())
            }
        }
        .foregroundStyle(.white)
        .padding(.trailing, 5)
        .island(on ? LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.2), Color(red: 0.85, green: 0.38, blue: 0.1)],
                                    startPoint: .top, endPoint: .bottom)
                   : LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.09)], startPoint: .top, endPoint: .bottom))
    }

    private func short(_ s: String) -> String {
        s.replacingOccurrences(of: " left", with: "").replacingOccurrences(of: " min", with: "m").replacingOccurrences(of: " h", with: "h")
    }

    // MARK: Stats

    private var statsView: some View {
        HStack(spacing: 10) {
            ring("CPU", stats.cpu, [.mint, .green])
            ring("RAM", stats.memoryTotal > 0 ? Double(stats.memoryUsed) / Double(stats.memoryTotal) : 0, [.cyan, .blue])
        }
        .padding(.horizontal, 9)
        .island(LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.09)], startPoint: .top, endPoint: .bottom))
    }

    private func ring(_ name: String, _ value: Double, _ colors: [Color]) -> some View {
        let v = min(1, max(0, value))
        let hot = v > 0.85
        return HStack(spacing: 5) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.15), lineWidth: 3)
                Circle().trim(from: 0, to: max(0.02, v))
                    .stroke(hot ? AnyShapeStyle(Color.red) : AnyShapeStyle(AngularGradient(colors: colors, center: .center)),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 17, height: 17)
            .animation(.easeOut(duration: 0.6), value: v)
            VStack(alignment: .leading, spacing: -2) {
                Text(name).font(.system(size: 7.5, weight: .heavy)).foregroundStyle(.white.opacity(0.5))
                Text("\(Int((v * 100).rounded()))%").font(.system(size: 11, weight: .bold)).monospacedDigit()
                    .foregroundStyle(hot ? .red : .white)
            }
            .frame(width: 30, alignment: .leading)
        }
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        HStack(spacing: 0) {
            if settings.clipboardEnabled {
                Glyph(symbol: "doc.on.clipboard.fill", size: 12, width: 32, tint: .teal) { actions.clipboard() }
            }
            if settings.launcherEnabled {
                Glyph(symbol: "square.grid.3x3.fill", size: 12, width: 32, tint: .orange) { actions.launcher() }
            }
            if settings.notchEnabled {
                Glyph(symbol: "capsule.fill", size: 11, width: 32, tint: .white) { actions.notch() }
            }
        }
        .padding(.horizontal, 2)
        .island(LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.09)], startPoint: .top, endPoint: .bottom))
    }
}

// MARK: - Pieces

private extension View {
    /// A rounded group on the Touch Bar, with a faint top highlight.
    func island<S: ShapeStyle>(_ fill: S) -> some View {
        frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.02)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// A borderless symbol button inside an island.
private struct Glyph: View {
    let symbol: String
    var size: CGFloat = 12
    var width: CGFloat = 26
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint ?? .white)
                .frame(width: width, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(Press())
    }
}

/// Dims and shrinks a little while a finger is down.
private struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The average color of the album art, kept saturated enough to tint the music island.
@MainActor
enum ArtworkColor {
    private static var cache: (ObjectIdentifier, Color)?

    static func of(_ image: NSImage?) -> Color? {
        guard let image else { return nil }
        if let c = cache, c.0 == ObjectIdentifier(image) { return c.1 }
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        // Shrink to 1×1 pixel: that's the average.
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let ns = NSColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ns.usingColorSpace(.deviceRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let color = Color(hue: Double(h), saturation: Double(min(1, max(0.35, s * 1.3))), brightness: Double(min(0.62, max(0.38, b))))
        cache = (ObjectIdentifier(image), color)
        return color
    }
}

/// One line of text that scrolls sideways when it doesn't fit: waits a moment, glides through, loops.
/// Short text stays still. Restarts from the beginning when the text changes.
struct MarqueeText: View {
    let text: String
    var font: Font = .system(size: 11, weight: .semibold)
    var speed: CGFloat = 24      // points per second
    var gap: CGFloat = 32        // space before the text repeats
    var pause: Double = 1.6      // seconds held at the start of each loop

    @State private var fullWidth: CGFloat = 0
    @State private var started = Date()

    var body: some View {
        // The hidden copy sets the height and takes whatever width it's given.
        Text(text).font(font).lineLimit(1).hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay { GeometryReader { box in scrolling(in: box.size.width) } }
            .background(
                Text(text).font(font).fixedSize().hidden()
                    .background(GeometryReader { p in
                        Color.clear
                            .onAppear { fullWidth = p.size.width }
                            .onChange(of: p.size.width) { _, w in fullWidth = w }
                    })
            )
            .onChange(of: text) { _, _ in started = Date() }
    }

    private func scrolling(in width: CGFloat) -> some View {
        let overflow = fullWidth > width + 1
        return TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !overflow)) { ctx in
            HStack(spacing: gap) {
                Text(text).font(font).fixedSize()
                if overflow { Text(text).font(font).fixedSize() }
            }
            .offset(x: overflow ? Self.offset(elapsed: ctx.date.timeIntervalSince(started), cycle: fullWidth + gap,
                                              speed: speed, pause: pause) : 0)
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width, alignment: .leading)
        .clipped()
        .mask(
            LinearGradient(stops: overflow
                           ? [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                              .init(color: .black, location: 0.9), .init(color: .clear, location: 1)]
                           : [.init(color: .black, location: 0), .init(color: .black, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        )
    }

    /// How far left the text has moved: still for `pause`, then one full cycle, then again.
    static func offset(elapsed: Double, cycle: CGFloat, speed: CGFloat, pause: Double) -> CGFloat {
        let travel = Double(cycle / speed)
        let t = elapsed.truncatingRemainder(dividingBy: travel + pause)
        return t <= pause ? 0 : -CGFloat(t - pause) * speed
    }
}
