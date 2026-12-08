import AppKit
import SwiftUI

enum SwitcherFilter: String, CaseIterable, Identifiable {
    case all, thisDesktop, otherDesktops, minimized
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: "All"
        case .thisDesktop: "This Desktop"
        case .otherDesktops: "Other Desktops"
        case .minimized: "Minimized"
        }
    }
    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .thisDesktop: "macwindow"
        case .otherDesktops: "rectangle.split.3x1"
        case .minimized: "dock.arrow.down.rectangle"
        }
    }
    func matches(_ w: WindowInfo) -> Bool {
        switch self {
        case .all: true
        case .thisDesktop: !w.onOtherSpace && !w.isMinimized
        case .otherDesktops: w.onOtherSpace
        case .minimized: w.isMinimized
        }
    }
}

@MainActor
final class SwitcherModel: ObservableObject {
    /// Every window found when the switcher opened.
    var all: [WindowInfo] = [] { didSet { apply() } }
    /// The windows shown: `all` narrowed by the filter and search text.
    @Published private(set) var windows: [WindowInfo] = []
    @Published var query = "" { didSet { if query != oldValue { apply(); selected = 0 } } }
    @Published var filter: SwitcherFilter = .all { didSet { if filter != oldValue { apply(); selected = 0 } } }
    @Published var selected = 0
    @Published var thumbnails: [CGWindowID: NSImage] = [:]
    var icons: [pid_t: NSImage] = [:]

    private func apply() {
        let q = query.trimmingCharacters(in: .whitespaces)
        windows = all.filter { w in
            filter.matches(w) && (q.isEmpty || w.title.localizedCaseInsensitiveContains(q)
                                  || w.appName.localizedCaseInsensitiveContains(q))
        }
        selected = min(selected, max(0, windows.count - 1))
    }

    /// Filters that have at least one window, so empty chips never show.
    var availableFilters: [SwitcherFilter] {
        SwitcherFilter.allCases.filter { f in f == .all || all.contains(where: f.matches) }
    }

    func replace(_ w: WindowInfo, with new: WindowInfo?) {
        if let i = all.firstIndex(where: { $0.id == w.id }) {
            if let new { all[i] = new } else { all.remove(at: i) }
        }
    }

    func advance(_ step: Int) {
        guard !windows.isEmpty else { return }
        selected = (selected + step + windows.count) % windows.count
    }

    func cycleFilter() {
        let list = availableFilters
        let i = list.firstIndex(of: filter) ?? 0
        filter = list[(i + 1) % list.count]
    }
}

/// Window switcher (⌘Tab or ⌥Tab), driven by a keyboard event tap (needs Accessibility).
/// While it's open, typing searches, ` cycles the filters, ⌫ on an empty search closes the window.
@MainActor
final class SwitcherController {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var retry: Timer?
    private let panel = FloatingPanel(level: .popUpMenu)
    private let model = SwitcherModel()
    private var visible = false
    /// Set once the user types or clicks a filter: releasing the modifier no longer switches.
    private var sticky = false
    private var bag: [Any] = []
    /// Called for ⌥Tab when the switcher itself lives on ⌘Tab.
    var onLauncherShortcut: (() -> Void)?

    /// The per-row setting, capped so a row always fits on the screen under the pointer.
    static var columns: Int {
        let st = AppSettings.shared
        let screenWidth = (NSScreen.underMouse() ?? NSScreen.main)?.visibleFrame.width ?? 1440
        let fit = Int((screenWidth - 140) / (st.switcherWidth + 54))
        return max(1, min(st.switcherMaxColumns, fit))
    }

    init() {
        let view = SwitcherView(model: model, onPick: { [weak self] i in
            self?.model.selected = i
            self?.commit()
        }, onExpand: { [weak self] i in
            guard let self, self.model.windows.indices.contains(i) else { return }
            let w = self.model.windows[i]
            self.hidePanel()
            WindowService.expand(w)
        }, onMinimize: { [weak self] i in
            guard let self, self.model.windows.indices.contains(i) else { return }
            let w = self.model.windows[i]
            WindowService.minimize(w)
            self.model.replace(w, with: WindowInfo(id: w.id, pid: w.pid, title: w.title, appName: w.appName, isMinimized: true))
            self.model.thumbnails[w.id] = nil
            self.relayout()
        }, onFilter: { [weak self] f in
            self?.sticky = true
            self?.model.filter = f
            self?.relayout()
        })
        panel.contentView = FirstMouseHostingView(rootView: view)
    }

    func setEnabled(_ on: Bool) {
        if on {
            install()
            if tap == nil, retry == nil {
                retry = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
                    MainActor.assumeIsolated { [weak self] in
                        guard let self else { return }
                        self.install()
                        if self.tap != nil { self.retry?.invalidate(); self.retry = nil }
                    }
                }
            }
        } else {
            retry?.invalidate(); retry = nil
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
            tap = nil; source = nil
            hidePanel()
        }
    }

    private func install() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask), callback: switcherTapCallback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    /// Returns true when the event should be swallowed.
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let flags = event.flags
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        let st = AppSettings.shared
        // The held modifier: ⌘ when the switcher replaces the app switcher, otherwise ⌥.
        let useCommand = st.switcherShortcut == .commandTab
        let held: CGEventFlags = useCommand ? .maskCommand : .maskAlternate
        let other: CGEventFlags = useCommand ? .maskAlternate : .maskCommand
        let chord = flags.contains(held) && !flags.contains(other) && !flags.contains(.maskControl)
        let optionTab = key == 48 && flags.contains(.maskAlternate) && !flags.contains(.maskCommand)
            && !flags.contains(.maskControl) && useCommand && st.launcherOptionTab && st.launcherEnabled

        switch type {
        case .keyDown:
            if key == 48 && chord { // Tab
                let step = flags.contains(.maskShift) ? -1 : 1
                if visible { model.advance(step) } else { show(step: step) }
                return true
            }
            if optionTab && !visible {
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { onLauncherShortcut?() }
                return true
            }
            guard visible else { return false }
            switch key {
            case 53: // Esc clears the search first, then closes
                if model.query.isEmpty { hidePanel() } else { model.query = ""; relayout() }
            case 123: model.advance(-1) // ←
            case 124: model.advance(1) // →
            case 126: model.advance(-Self.columns) // ↑
            case 125: model.advance(Self.columns) // ↓
            case 36, 76: commit() // Return
            case 50: sticky = true; model.cycleFilter(); relayout() // `
            case 51: // ⌫ deletes a character, or closes the selected window when the search is empty
                if !model.query.isEmpty {
                    model.query.removeLast(); relayout()
                } else if model.windows.indices.contains(model.selected) {
                    let w = model.windows[model.selected]
                    WindowService.close(w)
                    model.replace(w, with: nil)
                    if model.all.isEmpty { hidePanel() } else { relayout() }
                }
            default:
                if let text = Self.typed(event), !text.isEmpty {
                    sticky = true
                    model.query += text
                    relayout()
                }
            }
            return true
        case .keyUp:
            return visible || (key == 48 && (chord || optionTab))
        case .flagsChanged:
            if visible && !sticky && !flags.contains(held) { commit() }
            return false
        default:
            return false
        }
    }

    /// Printable text for a key press, ignoring the held modifier.
    private static func typed(_ event: CGEvent) -> String? {
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &chars)
        guard length > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: length)
        return s.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) ? s : nil
    }

    /// Opens the switcher without the keyboard (used by the scripting hook).
    func present() { if !visible { show(step: 1) } }

    private func show(step: Int) {
        let wins = WindowService.allWindows()
        guard !wins.isEmpty else { return }
        sticky = false
        model.query = ""
        model.filter = .all
        model.all = wins
        model.icons = Dictionary(uniqueKeysWithValues: Set(wins.map(\.pid)).map {
            ($0, NSRunningApplication(processIdentifier: $0)?.icon ?? NSImage())
        })
        model.selected = wins.count > 1 ? (step > 0 ? 1 : wins.count - 1) : 0
        model.thumbnails = [:]
        visible = true
        // SwiftUI renders the new list on the next pass; measure and show after that.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.visible else { return }
            self.layout()
            self.panel.orderFrontRegardless()
        }
        for w in wins where !w.isMinimized {
            Task {
                if let cg = await Thumbnailer.shared.image(for: w.id, maxWidth: CGFloat(AppSettings.shared.switcherWidth)) {
                    self.model.thumbnails[w.id] = NSImage(cgImage: cg, size: .zero)
                }
            }
        }
    }

    private func relayout() { DispatchQueue.main.async { [weak self] in self?.layout() } }

    private func layout() {
        guard visible, let host = panel.contentView, let screen = NSScreen.underMouse() else { return }
        let size = host.fittingSize
        let f = screen.frame
        // Keep the top edge steady while the list grows and shrinks under the search bar.
        let top = panel.isVisible ? panel.frame.maxY : f.midY + size.height / 2 + f.height * 0.06
        panel.setFrame(CGRect(x: f.midX - size.width / 2, y: min(top, f.maxY) - size.height,
                              width: size.width, height: size.height), display: true)
    }

    private func commit() {
        guard visible else { return }
        let target = model.windows.indices.contains(model.selected) ? model.windows[model.selected] : nil
        hidePanel()
        if let target { WindowService.focus(target) }
    }

    private func hidePanel() {
        visible = false
        sticky = false
        panel.orderOut(nil)
    }
}

private func switcherTapCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent,
                                 _ refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let controller = Unmanaged<SwitcherController>.fromOpaque(refcon).takeUnretainedValue()
    let swallow = MainActor.assumeIsolated { controller.handle(type, event) }
    return swallow ? nil : Unmanaged.passUnretained(event)
}

struct SwitcherView: View {
    @ObservedObject var model: SwitcherModel
    @ObservedObject var settings = AppSettings.shared
    var onPick: (Int) -> Void
    var onExpand: (Int) -> Void
    var onMinimize: (Int) -> Void
    var onFilter: (SwitcherFilter) -> Void

    var body: some View {
        let cols = min(SwitcherController.columns, max(1, model.windows.count))
        // A plain (non-lazy) grid so the hosting view reports its true size for centring.
        let rows = stride(from: 0, to: model.windows.count, by: cols).map { Array($0..<min($0 + cols, model.windows.count)) }
        VStack(spacing: 18) {
            header
            if model.windows.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 26, weight: .light))
                    Text("No windows match").font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .frame(width: max(CGFloat(settings.switcherWidth) * 2, 420), height: CGFloat(settings.switcherWidth) * 0.6 + 60)
            }
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 18) {
                    ForEach(row, id: \.self) { i in
                        let w = model.windows[i]
                        SwitcherTile(window: w, image: model.thumbnails[w.id], icon: model.icons[w.pid] ?? NSImage(),
                                     width: CGFloat(settings.switcherWidth), selected: i == model.selected,
                                     onSelect: { onPick(i) }, onExpand: { onExpand(i) },
                                     onMinimize: w.isMinimized ? nil : { onMinimize(i) })
                    }
                }
            }
        }
        .padding(24)
        .background(TintedGlass(cornerRadius: 40, tint: settings.glassTint))
        .padding(30)
        .tinted(settings.glassTint)
        .fixedSize()
    }
}

extension SwitcherView {
    /// Search text (typed straight into the switcher) and filter chips.
    var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                if model.query.isEmpty {
                    Text("Type to search windows").foregroundStyle(.tertiary)
                } else {
                    Text(model.query).foregroundStyle(.primary)
                    Rectangle().fill(Color.accentColor).frame(width: 2, height: 16)
                }
                Spacer(minLength: 0)
                if !model.query.isEmpty {
                    Text("\(model.windows.count)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 14)
            .frame(width: 280, height: 34)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(model.query.isEmpty ? 0.08 : 0.25)))

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                ForEach(model.availableFilters) { f in
                    let on = model.filter == f
                    Button { onFilter(f) } label: {
                        Label(f.label, systemImage: f.symbol)
                            .font(.system(size: 12, weight: on ? .semibold : .medium))
                            .foregroundStyle(on ? Color.white : Color.secondary)
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background(Capsule().fill(on ? Color.accentColor : Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 6)
    }
}

/// One window in the switcher: a soft card holding the thumbnail, the app icon tucked into the
/// bottom-left corner, expand and minimize buttons bottom-right, then the title and app name.
struct SwitcherTile: View {
    let window: WindowInfo
    let image: NSImage?
    let icon: NSImage
    let width: CGFloat
    let selected: Bool
    var onSelect: () -> Void
    var onExpand: () -> Void
    var onMinimize: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        let thumbHeight = width * 0.6
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
                Group {
                    if let image {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                    } else {
                        VStack(spacing: 8) {
                            Image(nsImage: icon).resizable().frame(width: 52, height: 52)
                                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                            if window.isMinimized || window.onOtherSpace {
                                Text(window.isMinimized ? "Minimized" : "On another desktop")
                                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.bottom, 22)
                    }
                }
                .frame(width: width, height: thumbHeight)
            }
            .frame(width: width + 16, height: thumbHeight + 16)
            .overlay(alignment: .bottomLeading) {
                if image != nil {
                    Image(nsImage: icon).resizable().frame(width: 38, height: 38)
                        .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                        .offset(x: -2, y: 4)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 6) {
                    TileButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Fill screen", action: onExpand)
                    if let onMinimize {
                        TileButton(symbol: "dock.arrow.down.rectangle", help: "Minimize", action: onMinimize)
                    }
                }
                .padding(14)
                .opacity(selected || hovering ? 1 : 0.75)
            }

            VStack(spacing: 2) {
                Text(window.title)
                    .font(.system(size: 15, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                Text(window.appName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(width: width)
            .padding(.top, 12)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.primary.opacity(selected ? 0.08 : (hovering ? 0.05 : 0)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: selected ? 3 : 0)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onSelect)
        .animation(.easeOut(duration: 0.1), value: selected)
        .animation(.easeOut(duration: 0.1), value: hovering)
    }
}

private struct TileButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(hovering ? 1 : 0.85))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black.opacity(hovering ? 0.7 : 0.5)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.15), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}
