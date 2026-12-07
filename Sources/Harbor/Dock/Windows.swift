import AppKit
import ScreenCaptureKit

struct WindowInfo: Identifiable, Hashable {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    let appName: String
    let isMinimized: Bool
    var onOtherSpace = false
}

/// Lists, focuses, closes and minimizes windows through Accessibility,
/// filling in windows on other Spaces (which AX can't see) from CoreGraphics.
@MainActor
enum WindowService {
    private struct CGWin { let id: CGWindowID; let title: String; let onscreen: Bool; let alpha: Double }

    /// Front-to-back order of on-screen windows, used to sort results.
    private static func zOrder() -> [CGWindowID: Int] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var order: [CGWindowID: Int] = [:]
        for (i, w) in list.enumerated() {
            if let n = w[kCGWindowNumber as String] as? CGWindowID { order[n] = i }
        }
        return order
    }

    /// Normal-layer windows of every app, on every Space, grouped by pid.
    private static func systemWindows() -> [pid_t: [CGWin]] {
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out: [pid_t: [CGWin]] = [:]
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  (b["Width"] as? Double ?? 0) >= 200, (b["Height"] as? Double ?? 0) >= 150
            else { continue }
            let title = w[kCGWindowName as String] as? String ?? ""
            out[pid, default: []].append(CGWin(id: id, title: title,
                                               onscreen: w[kCGWindowIsOnscreen as String] as? Bool ?? false,
                                               alpha: w[kCGWindowAlpha as String] as? Double ?? 1))
        }
        return out
    }

    private static func collect(pid: pid_t, appName: String, system: [pid_t: [CGWin]],
                                minimized: Bool, otherSpaces: Bool) -> [WindowInfo] {
        let cg = Dictionary((system[pid] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [WindowInfo] = AX.elements(AX.app(pid), "AXWindows").compactMap { el in
            guard let id = AX.windowID(el) else { return nil }
            if let sub = AX.string(el, "AXSubrole"), sub != "AXStandardWindow", sub != "AXDialog" { return nil }
            if let s = AX.size(el), s.width < 80 || s.height < 60 { return nil }
            let isMin = AX.bool(el, "AXMinimized") ?? false
            if isMin && !minimized { return nil }
            let axTitle = AX.string(el, "AXTitle") ?? ""
            if !isMin {
                // Hidden helper windows (fully transparent, or untitled and never on screen)
                // show up in AX but have nothing to look at.
                if let c = cg[id], c.alpha <= 0 { return nil }
                if cg[id]?.onscreen != true && axTitle.isEmpty && (cg[id]?.title ?? "").isEmpty { return nil }
            }
            return WindowInfo(id: id, pid: pid, title: axTitle.isEmpty ? appName : axTitle, appName: appName,
                              isMinimized: isMin)
        }
        guard otherSpaces else { return result }
        // Windows on other Spaces: titled, visible, off-screen, not already known through AX.
        let known = Set(result.map(\.id))
        for w in system[pid] ?? [] where !known.contains(w.id) && !w.onscreen && !w.title.isEmpty && w.alpha > 0 {
            result.append(WindowInfo(id: w.id, pid: pid, title: w.title, appName: appName,
                                     isMinimized: false, onOtherSpace: true))
        }
        return result
    }

    private static func sorted(_ wins: [WindowInfo], _ order: [CGWindowID: Int]) -> [WindowInfo] {
        func rank(_ w: WindowInfo) -> Int {
            if w.isMinimized { return Int.max }
            if w.onOtherSpace { return Int.max - 1 }
            return order[w.id] ?? Int.max - 2
        }
        return wins.sorted { rank($0) < rank($1) }
    }

    static func windows(for app: NSRunningApplication) -> [WindowInfo] {
        let st = AppSettings.shared
        return sorted(collect(pid: app.processIdentifier, appName: app.localizedName ?? "", system: systemWindows(),
                              minimized: true, otherSpaces: st.previewOtherSpaces), zOrder())
    }

    /// Every window of every regular app, on all Spaces (plus minimized ones).
    static func allWindows() -> [WindowInfo] {
        let me = ProcessInfo.processInfo.processIdentifier
        let st = AppSettings.shared
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != me && !$0.isTerminated && !st.isExcluded($0)
        }
        let system = systemWindows()
        let all = apps.flatMap {
            collect(pid: $0.processIdentifier, appName: $0.localizedName ?? "", system: system,
                    minimized: st.switcherMinimized, otherSpaces: st.switcherOtherSpaces)
        }
        return sorted(all, zOrder())
    }

    private static func element(for w: WindowInfo) -> AXUIElement? {
        AX.elements(AX.app(w.pid), "AXWindows").first { AX.windowID($0) == w.id }
    }

    private static func raise(_ w: WindowInfo) {
        guard let el = element(for: w) else { return }
        if AX.bool(el, "AXMinimized") == true { AX.set(el, "AXMinimized", kCFBooleanFalse) }
        AX.set(el, "AXMain", kCFBooleanTrue)
        AX.perform(el, "AXRaise")
    }

    static func focus(_ w: WindowInfo) {
        let app = NSRunningApplication(processIdentifier: w.pid)
        raise(w)
        if app?.isHidden == true { app?.unhide() }
        app?.activate()
        AX.set(AX.app(w.pid), "AXFrontmost", kCFBooleanTrue)
        if w.onOtherSpace {
            // Activating switches Spaces; once there, AX can see and raise the exact window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { raise(w) }
        }
    }

    static func close(_ w: WindowInfo) {
        guard let el = element(for: w), let button = AX.element(el, "AXCloseButton") else { return }
        AX.perform(button, "AXPress")
    }

    /// Brings the window forward and fills the usable area of its screen.
    static func expand(_ w: WindowInfo) {
        focus(w)
        DispatchQueue.main.asyncAfter(deadline: .now() + (w.onOtherSpace ? 0.7 : 0.1)) {
            guard let el = element(for: w), let primary = NSScreen.screens.first else { return }
            let center = AX.point(el).map { p -> CGPoint in
                let s = AX.size(el) ?? .zero
                return CGPoint(x: p.x + s.width / 2, y: primary.frame.maxY - (p.y + s.height / 2))
            } ?? NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main ?? primary
            let v = screen.visibleFrame
            // AX uses top-left origin coordinates relative to the primary screen.
            var origin = CGPoint(x: v.minX, y: primary.frame.maxY - v.maxY)
            var size = v.size
            if let pos = AXValueCreate(.cgPoint, &origin) { AX.set(el, "AXPosition", pos) }
            if let sz = AXValueCreate(.cgSize, &size) { AX.set(el, "AXSize", sz) }
        }
    }

    static func minimize(_ w: WindowInfo) {
        guard let el = element(for: w) else { return }
        AX.set(el, "AXMinimized", kCFBooleanTrue)
    }
}

/// Window snapshots through ScreenCaptureKit (needs Screen Recording permission).
actor Thumbnailer {
    static let shared = Thumbnailer()
    private var content: SCShareableContent?
    private var fetchedAt = Date.distantPast

    func image(for id: CGWindowID, maxWidth: CGFloat) async -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        if content == nil || Date().timeIntervalSince(fetchedAt) > 1.5 {
            content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            fetchedAt = Date()
        }
        guard let win = content?.windows.first(where: { $0.windowID == id }), win.frame.width > 1 else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: win)
        let config = SCStreamConfiguration()
        let scale = min(2, (maxWidth * 2) / win.frame.width)
        config.width = max(1, Int(win.frame.width * scale))
        config.height = max(1, Int(win.frame.height * scale))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        guard let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
              !Self.isBlank(img) else { return nil }
        return img
    }

    /// Apps that block capture (and windows macOS isn't drawing) come back empty; treat those as no image.
    private static func isBlank(_ img: CGImage) -> Bool {
        let n = 12
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        var lo = 255, hi = 0, opaque = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Int(px[i + 3])
            if a > 20 { opaque += 1 }
            let l = (Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2])) / 3
            lo = min(lo, l); hi = max(hi, l)
        }
        return opaque < n * n / 10 || hi - lo < 3
    }
}
