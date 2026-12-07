import AppKit
import Carbon.HIToolbox

/// One shared global + local mouse monitor that fans out to subscribers.
/// Moving the mouse needs no special permission to be observed.
@MainActor
final class MouseHub {
    static let shared = MouseHub()
    private var handlers: [(NSPoint, Bool) -> Void] = []
    private var monitors: [Any] = []

    func subscribe(_ handler: @escaping (NSPoint, Bool) -> Void) {
        handlers.append(handler)
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { e in
            let dragging = e.type == .leftMouseDragged
            MainActor.assumeIsolated { MouseHub.shared.emit(dragging) }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in
            let dragging = e.type == .leftMouseDragged
            MainActor.assumeIsolated { MouseHub.shared.emit(dragging) }
            return e
        }) { monitors.append(l) }
    }

    private func emit(_ dragging: Bool) {
        let p = NSEvent.mouseLocation
        for h in handlers { h(p, dragging) }
    }
}

/// System-wide hotkey through Carbon. Needs no Accessibility permission.
final class GlobalHotKey {
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var installed = false
    private var ref: EventHotKeyRef?

    init(id: UInt32, keyCode: Int, modifiers: Int, handler: @escaping () -> Void) {
        Self.handlers[id] = handler
        if !Self.installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                let id = hk.id
                DispatchQueue.main.async { GlobalHotKey.handlers[id]?() }
                return noErr
            }, 1, &spec, nil, nil)
            Self.installed = true
        }
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers),
                            EventHotKeyID(signature: OSType(0x4842_5242), id: id),
                            GetApplicationEventTarget(), 0, &ref)
    }

    deinit { if let ref { UnregisterEventHotKey(ref) } }
}

/// Opens the launcher when the pointer rests in the chosen screen corner.
@MainActor
final class HotCornerWatcher {
    private let action: () -> Void
    private var armed = false
    private var fired = false

    init(action: @escaping () -> Void) {
        self.action = action
        MouseHub.shared.subscribe { [weak self] p, _ in self?.check(p) }
    }

    private func inCorner(_ p: NSPoint) -> Bool {
        let corner = AppSettings.shared.hotCorner
        guard corner != .none,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) else { return false }
        let f = screen.frame, t: CGFloat = 3
        switch corner {
        case .none: return false
        case .topLeft: return p.x <= f.minX + t && p.y >= f.maxY - t
        case .topRight: return p.x >= f.maxX - t && p.y >= f.maxY - t
        case .bottomLeft: return p.x <= f.minX + t && p.y <= f.minY + t
        case .bottomRight: return p.x >= f.maxX - t && p.y <= f.minY + t
        }
    }

    private func check(_ p: NSPoint) {
        guard inCorner(p) else { armed = false; fired = false; return }
        guard !armed, !fired else { return }
        armed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.armed, !self.fired, self.inCorner(NSEvent.mouseLocation) else { return }
            self.fired = true
            self.action()
        }
    }
}
