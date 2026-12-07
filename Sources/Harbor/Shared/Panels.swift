import AppKit
import SwiftUI

/// Borderless, transparent panel that floats on every Space without stealing focus.
final class FloatingPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
    }
}

/// Hosting view that reacts to the very first click, even in a non-key panel.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// NSVisualEffectView for SwiftUI.
struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        v.material = material
        v.blendingMode = blending
        v.state = .active
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        v.material = material
        v.blendingMode = blending
    }
}

/// macOS 26+ Liquid Glass (NSGlassEffectView); a frosted blur on older systems.
struct LiquidGlass: NSViewRepresentable {
    var cornerRadius: CGFloat
    var tint: NSColor? = nil

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            apply(g, context)
            return g
        }
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {
        if #available(macOS 26.0, *), let g = v as? NSGlassEffectView { apply(g, context) }
        else { v.layer?.cornerRadius = cornerRadius }
    }

    @available(macOS 26.0, *)
    private func apply(_ g: NSGlassEffectView, _ context: Context) {
        g.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        g.cornerRadius = cornerRadius
        g.tintColor = tint
        g.style = .regular
    }
}

/// Whether this Mac has Liquid Glass.
var hasLiquidGlass: Bool { if #available(macOS 26.0, *) { true } else { false } }

/// Glass card used by launcher folders.
struct GlassBackground: View {
    var cornerRadius: CGFloat = 18

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        LiquidGlass(cornerRadius: cornerRadius)
            .overlay(shape.strokeBorder(Color.white.opacity(hasLiquidGlass ? 0 : 0.12), lineWidth: 1))
            .shadow(color: .black.opacity(hasLiquidGlass ? 0.18 : 0.35), radius: 16, y: 8)
    }
}

extension NSScreen {
    static func underMouse() -> NSScreen? {
        let p = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(p, $0.frame, false) } ?? main
    }
}

/// Frosted panel that follows the Glass setting: system appearance, always light, or always dark.
struct TintedGlass: View {
    var cornerRadius: CGFloat = 22
    var tint: GlassTint
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let dark = scheme == .dark
        if hasLiquidGlass {
            LiquidGlass(cornerRadius: cornerRadius, tint: dark ? NSColor.black.withAlphaComponent(0.22) : nil)
                .shadow(color: .black.opacity(0.2), radius: 20, y: 10)
        } else {
            VisualEffect(material: .hudWindow)
                .clipShape(shape)
                .overlay(shape.fill(dark ? Color.black.opacity(0.12) : Color.white.opacity(0.35)))
                .overlay(shape.strokeBorder(Color.white.opacity(dark ? 0.16 : 0.55), lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 22, y: 10)
        }
    }
}

extension View {
    /// Applies the Glass setting's colour scheme (nothing for Auto).
    @ViewBuilder func tinted(_ tint: GlassTint) -> some View {
        switch tint {
        case .auto: self
        case .light: self.environment(\.colorScheme, .light)
        case .dark: self.environment(\.colorScheme, .dark)
        }
    }
}
