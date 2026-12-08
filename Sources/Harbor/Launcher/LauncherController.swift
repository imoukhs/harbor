import AppKit
import SwiftUI

final class LauncherWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class LauncherController {
    let model = LauncherModel()
    private var window: LauncherWindow?
    private var previousApp: NSRunningApplication?
    private var monitors: [Any] = []
    private var scrollAccum: CGFloat = 0
    private var scrollLocked = false
    private var lastWheelPage = Date.distantPast

    var isVisible: Bool { window?.isVisible == true }

    func toggle() { isVisible ? hide() : show() }

    private func makeWindow() -> LauncherWindow {
        let w = LauncherWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.isReleasedWhenClosed = false
        w.acceptsMouseMovedEvents = true

        let container = NSView()
        let blur = NSVisualEffectView()
        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.autoresizingMask = [.width, .height]
        container.addSubview(blur)

        let root = LauncherView(model: model, onLaunch: { [weak self] p in self?.launch(p) },
                                onDismiss: { [weak self] in self?.hide() },
                                onPickClip: { [weak self] item in self?.pick(item) })
        let host = NSHostingView(rootView: root)
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        w.contentView = container
        return w
    }

    /// Opens the launcher on the Clipboard tab, or closes it if it's already showing that.
    func toggleClipboard() {
        if isVisible {
            if model.filter == .clipboard { hide() } else { model.filter = .clipboard; model.clipSelection = 0 }
        } else {
            show(clipboard: true)
        }
    }

    func show(clipboard: Bool = false) {
        guard !isVisible else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        model.reload()
        model.query = ""
        model.filter = clipboard ? .clipboard : .all
        model.clipSelection = 0
        model.page = 0
        model.openFolder = nil
        model.presented = false

        let w = window ?? makeWindow()
        window = w
        let frame = (NSScreen.underMouse() ?? NSScreen.main)?.frame ?? .zero
        w.setFrame(frame, display: true)
        w.contentView?.subviews.forEach { $0.frame = CGRect(origin: .zero, size: frame.size) }
        w.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; w.animator().alphaValue = 1 }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { model.presented = true }
        model.focusToken += 1
        installMonitors()
    }

    func hide(launched: Bool = false) {
        guard let w = window, w.isVisible else { return }
        removeMonitors()
        withAnimation(.easeIn(duration: 0.15)) { model.presented = false }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; w.animator().alphaValue = 0 }) {
            MainActor.assumeIsolated { w.orderOut(nil) }
        }
        if !launched { previousApp?.activate() }
    }

    /// Puts a clipboard item back on the clipboard, then pastes it into the app you came from.
    private func pick(_ item: ClipItem) {
        ClipboardHistory.shared.copy(item)
        hide()
        guard AppSettings.shared.clipboardPaste, previousApp != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ClipboardHistory.pasteIntoFrontApp() }
    }

    private func launch(_ path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
        hide(launched: true)
    }

    // MARK: Keyboard + trackpad paging

    private var pageCount: Int {
        model.pages(perPage: AppSettings.shared.columns * AppSettings.shared.rows).count
    }

    private func turnPage(_ delta: Int) {
        let next = min(max(0, model.page + delta), pageCount - 1)
        if next != model.page { model.page = next }
    }

    private func installMonitors() {
        removeMonitors()
        if let k = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.key(e) ?? e }
        }) { monitors.append(k) }
        if let s = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.scroll(e) }
            return e
        }) { monitors.append(s) }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
    }

    private func key(_ e: NSEvent) -> NSEvent? {
        let browsing = !model.isFiltering && model.openFolder == nil
        if model.filter == .clipboard {
            let items = ClipboardHistory.shared.search(model.query)
            switch e.keyCode {
            case 125: model.clipSelection = min(model.clipSelection + 1, max(0, items.count - 1)); return nil
            case 126: model.clipSelection = max(model.clipSelection - 1, 0); return nil
            case 36, 76:
                if items.indices.contains(model.clipSelection) { pick(items[model.clipSelection]) }
                return nil
            default: break
            }
        }
        switch e.keyCode {
        case 53: // Esc
            if model.openFolder != nil { withAnimation(.spring(response: 0.3)) { model.openFolder = nil } }
            else if !model.query.isEmpty { model.query = "" }
            else if model.filter != .all { model.filter = .all }
            else { hide() }
            return nil
        case 123 where browsing: turnPage(-1); return nil
        case 124 where browsing: turnPage(1); return nil
        case 36, 76:
            if let first = model.searchResults.first { launch(first.path); return nil }
            return e
        default:
            return e
        }
    }

    private func scroll(_ e: NSEvent) {
        guard !model.isFiltering, model.openFolder == nil else { return }
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        let delta = abs(dx) > abs(dy) ? -dx : -dy

        if e.phase.isEmpty && e.momentumPhase.isEmpty {
            // Classic mouse wheel: one notch per page, with a short cool-down.
            guard abs(delta) > 0.5, Date().timeIntervalSince(lastWheelPage) > 0.35 else { return }
            lastWheelPage = Date()
            turnPage(delta > 0 ? 1 : -1)
            return
        }
        if e.phase == .began { scrollAccum = 0; scrollLocked = false }
        guard !e.phase.isEmpty, !scrollLocked else { return }
        scrollAccum += delta
        if abs(scrollAccum) > 50 {
            turnPage(scrollAccum > 0 ? 1 : -1)
            scrollLocked = true
        }
    }
}
