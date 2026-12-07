import AppKit
import SwiftUI

// MARK: - Dock watcher

/// Watches which Dock icon the pointer is over, using the Dock's AX "selected children".
@MainActor
final class DockWatcher {
    var onHover: ((NSRunningApplication?, CGRect, AXUIElement?) -> Void)?
    private var observer: AXObserver?
    private var list: AXUIElement?
    private var retry: Timer?
    private var launchObserver: Any?

    func start() {
        attach()
        retry = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in
                if self?.observer == nil { self?.attach() }
            }
        }
        // The Dock restarts now and then (e.g. after changing its settings); re-attach.
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.dock" else { return }
            MainActor.assumeIsolated { [weak self] in
                self?.detach()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.attach() }
            }
        }
    }

    func stop() {
        retry?.invalidate(); retry = nil
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        launchObserver = nil
        detach()
    }

    private func detach() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        list = nil
    }

    private func attach() {
        guard observer == nil, AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return }
        let app = AX.app(dock.processIdentifier)
        guard let list = AX.elements(app, "AXChildren").first(where: { AX.string($0, "AXRole") == "AXList" }) else { return }
        var obs: AXObserver?
        guard AXObserverCreate(dock.processIdentifier, dockSelectionCallback, &obs) == .success, let obs else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard AXObserverAddNotification(obs, list, "AXSelectedChildrenChanged" as CFString, refcon) == .success else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
        self.list = list
    }

    fileprivate func selectionChanged() {
        guard let list,
              let item = AX.elements(list, "AXSelectedChildren").first,
              AX.string(item, "AXSubrole") == "AXApplicationDockItem"
        else { onHover?(nil, .zero, nil); return }

        let frame = CGRect(origin: AX.point(item) ?? .zero, size: AX.size(item) ?? .zero)
        let running = NSWorkspace.shared.runningApplications
        var app: NSRunningApplication?
        if let url = AX.value(item, "AXURL") as? URL {
            app = running.first { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
        }
        if app == nil, let title = AX.string(item, "AXTitle") {
            app = running.first { $0.localizedName == title }
        }
        onHover?(app, frame, item)
    }
}

private func dockSelectionCallback(_ observer: AXObserver, _ element: AXUIElement,
                                   _ notification: CFString, _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let watcher = Unmanaged<DockWatcher>.fromOpaque(refcon).takeUnretainedValue()
    MainActor.assumeIsolated { watcher.selectionChanged() }
}

// MARK: - Model

@MainActor
final class PreviewModel: ObservableObject {
    @Published var appName = ""
    @Published var icon = NSImage()
    @Published var windows: [WindowInfo] = []
    @Published var thumbnails: [CGWindowID: NSImage] = [:]

    func load(app: NSRunningApplication, windows: [WindowInfo]) {
        appName = app.localizedName ?? ""
        icon = app.icon ?? NSImage()
        self.windows = windows
        thumbnails = thumbnails.filter { id, _ in windows.contains { $0.id == id } }
        for w in windows where !w.isMinimized && !w.onOtherSpace {
            Task {
                if let cg = await Thumbnailer.shared.image(for: w.id, maxWidth: CGFloat(AppSettings.shared.previewWidth)) {
                    self.thumbnails[w.id] = NSImage(cgImage: cg, size: .zero)
                }
            }
        }
    }
}

// MARK: - Controller

@MainActor
final class DockPreviewController {
    private let watcher = DockWatcher()
    private let panel = FloatingPanel(level: .popUpMenu)
    private let model = PreviewModel()
    private var hoverApp: NSRunningApplication?
    private var hoverItem: AXUIElement?
    private var shownApp: NSRunningApplication?
    private var itemFrame = CGRect.zero
    /// Area between the hovered Dock icon and the card where the pointer keeps the card open.
    private var keepZone = CGRect.zero
    private var pollTimer: Timer?
    private var lastInside = Date()
    private var enabled = false

    init() {
        let view = PreviewStripView(
            model: model,
            onSelect: { [weak self] w in self?.hide(); WindowService.focus(w) },
            onClose: { [weak self] w in WindowService.close(w); self?.refreshSoon() },
            onMinimize: { [weak self] w in WindowService.minimize(w); self?.refreshSoon() }
        )
        panel.contentView = FirstMouseHostingView(rootView: view)
        watcher.onHover = { [weak self] app, frame, item in self?.hover(app, axFrame: frame, item: item) }
    }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on { watcher.start() } else { watcher.stop(); hide() }
    }

    private func hover(_ app: NSRunningApplication?, axFrame: CGRect, item: AXUIElement?) {
        hoverApp = app
        hoverItem = item
        guard let app else { return } // leaving: the poll timer hides us after a short grace period
        if AppSettings.shared.isExcluded(app) { hide(); return }
        itemFrame = AX.toCocoa(axFrame)
        if app != shownApp || !panel.isVisible { show(app) } else { layout() }
    }

    private func show(_ app: NSRunningApplication) {
        shownApp = app
        model.load(app: app, windows: WindowService.windows(for: app))
        lastInside = Date()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.shownApp == app else { return }
            self.layout()
            self.panel.orderFrontRegardless()
        }
        if pollTimer == nil {
            pollTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated { [weak self] in self?.poll() }
            }
        }
    }

    private func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, let app = self.shownApp, self.panel.isVisible else { return }
            self.model.load(app: app, windows: WindowService.windows(for: app))
            DispatchQueue.main.async { self.layout() }
        }
    }

    private func layout() {
        guard let host = panel.contentView else { return }
        let size = host.fittingSize
        let screen = NSScreen.screens.first { $0.frame.intersects(itemFrame) } ?? NSScreen.main
        let bounds = screen?.frame ?? .zero
        let orientation = UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") ?? "bottom"
        // An auto-hidden Dock can report stale icon positions, so never place the card
        // inside the band the Dock occupies once it is shown (icon size + margin).
        let dockDefaults = UserDefaults(suiteName: "com.apple.dock")
        let tile = CGFloat(dockDefaults?.double(forKey: "tilesize") ?? 0)
        // With magnification on, icons grow as the pointer moves; size the band for the
        // largest icon so the card stays put instead of following every frame of it.
        let magnified = dockDefaults?.bool(forKey: "magnification") == true
            ? CGFloat(dockDefaults?.double(forKey: "largesize") ?? 0) : 0
        let band = max(tile, magnified, 48) + 14
        var origin: CGPoint
        switch orientation {
        case "left":
            origin = CGPoint(x: bounds.minX + band - 10, y: itemFrame.midY - size.height / 2)
        case "right":
            origin = CGPoint(x: bounds.maxX - band - size.width + 10, y: itemFrame.midY - size.height / 2)
        default:
            origin = CGPoint(x: itemFrame.midX - size.width / 2, y: bounds.minY + band - 10)
        }
        origin.x = min(max(origin.x, bounds.minX), bounds.maxX - size.width)
        origin.y = min(max(origin.y, bounds.minY), bounds.maxY - size.height)
        origin = CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
        let frame = CGRect(origin: origin, size: size)
        let old = panel.frame
        if panel.isVisible, old.size == frame.size, abs(old.minX - frame.minX) < 3, abs(old.minY - frame.minY) < 3 {
            // Ignore tiny shifts (magnified icons wobbling) so the card stays still.
        } else if panel.isVisible, old.size == frame.size {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
        let card = frame.insetBy(dx: 20, dy: 20)
        switch orientation {
        case "left":
            keepZone = CGRect(x: bounds.minX, y: itemFrame.minY - 8, width: card.minX - bounds.minX + 10, height: itemFrame.height + 16)
        case "right":
            keepZone = CGRect(x: card.maxX - 10, y: itemFrame.minY - 8, width: bounds.maxX - card.maxX + 10, height: itemFrame.height + 16)
        default:
            keepZone = CGRect(x: itemFrame.minX - 8, y: bounds.minY, width: itemFrame.width + 16, height: card.minY - bounds.minY + 10)
        }
    }

    private func poll() {
        // An auto-hiding Dock is still sliding in when we first read the icon; follow it.
        if let item = hoverItem, let p = AX.point(item), let s = AX.size(item) {
            let fresh = AX.toCocoa(CGRect(origin: p, size: s))
            if abs(fresh.midX - itemFrame.midX) > 2 || abs(fresh.minY - itemFrame.minY) > 2 {
                itemFrame = fresh
                layout()
            }
        }
        let m = NSEvent.mouseLocation
        let card = panel.frame.insetBy(dx: 14, dy: 14) // the view has 20pt of shadow padding
        // The Dock does not always report the pointer leaving an icon, so trust the
        // pointer's position, not just the last hover event.
        let overIcon = hoverApp != nil && itemFrame.insetBy(dx: -4, dy: -4).contains(m)
        if hoverApp != nil && !overIcon { hoverApp = nil; hoverItem = nil }
        let inside = overIcon || card.insetBy(dx: -6, dy: -6).contains(m) || keepZone.contains(m)
        if inside { lastInside = Date() } else if Date().timeIntervalSince(lastInside) > AppSettings.shared.previewHideDelay { hide() }
    }

    func hide() {
        pollTimer?.invalidate(); pollTimer = nil
        panel.orderOut(nil)
        shownApp = nil
    }
}

// MARK: - Views

struct PreviewStripView: View {
    @ObservedObject var model: PreviewModel
    @ObservedObject var settings = AppSettings.shared
    var onSelect: (WindowInfo) -> Void
    var onClose: (WindowInfo) -> Void
    var onMinimize: (WindowInfo) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: model.icon).resizable().frame(width: 20, height: 20)
                Text(model.appName).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 12)
                if !model.windows.isEmpty {
                    Text(model.windows.count == 1 ? "1 window" : "\(model.windows.count) windows")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            if model.windows.isEmpty {
                Text("No open windows")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                HStack(spacing: 12) {
                    ForEach(model.windows.prefix(8)) { w in
                        let controls = settings.previewShowControls && !w.onOtherSpace
                        WindowCard(window: w, image: model.thumbnails[w.id], icon: model.icon,
                                   width: CGFloat(settings.previewWidth), onSelect: { onSelect(w) },
                                   onClose: controls ? { onClose(w) } : nil,
                                   onMinimize: controls ? { onMinimize(w) } : nil)
                    }
                }
            }
        }
        .padding(14)
        .background(TintedGlass(cornerRadius: 18, tint: settings.glassTint))
        .padding(20)
        .tinted(settings.glassTint)
        .fixedSize()
    }
}

struct WindowCard: View {
    let window: WindowInfo
    let image: NSImage?
    let icon: NSImage
    var width: CGFloat = 200
    var selected = false
    var onSelect: () -> Void
    var onClose: (() -> Void)? = nil
    var onMinimize: (() -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06))
                    if let image {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).padding(4)
                    } else {
                        VStack(spacing: 6) {
                            Image(nsImage: icon).resizable().frame(width: 44, height: 44)
                            if window.isMinimized {
                                Text("Minimized").font(.system(size: 10)).foregroundStyle(.secondary)
                            } else if window.onOtherSpace {
                                Text("On another desktop").font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(width: width, height: width * 0.62)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                if hovering, onClose != nil || onMinimize != nil {
                    HStack(spacing: 6) {
                        if let onMinimize { CircleButton(symbol: "minus", tint: .yellow, action: onMinimize) }
                        if let onClose { CircleButton(symbol: "xmark", tint: .red, action: onClose) }
                    }
                    .padding(6)
                }
            }
            Text(window.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .frame(width: width, alignment: .leading)
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(selected ? 0.14 : (hovering ? 0.08 : 0)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.white.opacity(selected ? 0.5 : 0), lineWidth: 2)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onSelect)
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

struct CircleButton: View {
    let symbol: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.black.opacity(0.7))
                .frame(width: 18, height: 18)
                .background(Circle().fill(tint))
        }
        .buttonStyle(.plain)
    }
}
