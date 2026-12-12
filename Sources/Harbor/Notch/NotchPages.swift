import SwiftUI
import UniformTypeIdentifiers

/// The notch's tab row: icons, with the open page's name in a pill that slides between them.
struct TabBar: View {
    let tabs: [NotchTab]
    @Binding var selected: NotchTab
    let space: Namespace.ID
    @State private var hovered: NotchTab?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.self) { tab in
                let on = selected == tab
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { selected = tab }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol).font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(on ? (tab == .home ? .white : tab.tint) : .white.opacity(hovered == tab ? 0.75 : 0.42))
                        if on {
                            Text(tab.title).font(.system(size: 12, weight: .semibold)).fixedSize()
                                .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                        }
                    }
                    .padding(.horizontal, on ? 10 : 7)
                    .frame(height: 24)
                    .background {
                        if on {
                            Capsule().fill(Color.white.opacity(0.14))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08)))
                                .matchedGeometryEffect(id: "tab", in: space)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? tab : (hovered == tab ? nil : hovered) }
                .help(tab.title)
            }
        }
    }
}

/// Every page as a tile. Tap to open; in Edit, tap to show or hide it in the tab row and drag to reorder.
struct PagesGrid: View {
    /// Dev snapshots: the offscreen renderer can't draw drag-and-drop, so leave it out there.
    nonisolated(unsafe) static var snapshotting = false
    @ObservedObject var model: NotchModel
    @ObservedObject var settings = AppSettings.shared
    @State private var dragging: NotchTab?

    private let perRow = 5

    var body: some View {
        let tabs = settings.orderedTabs
        let rows = stride(from: 0, to: tabs.count, by: perRow).map { Array(tabs[$0..<min($0 + perRow, tabs.count)]) }
        VStack(spacing: 8) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 8) {
                    ForEach(rows[r], id: \.self) { tile($0) }
                    ForEach(0..<(perRow - rows[r].count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 70) }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private func tile(_ tab: NotchTab) -> some View {
        if Self.snapshotting { plainTile(tab) } else {
            plainTile(tab)
                .onDrag {
                    dragging = tab
                    return NSItemProvider(object: tab.rawValue as NSString)
                }
                .onDrop(of: [.text], delegate: PageDrop(target: tab, dragging: $dragging, settings: settings))
        }
    }

    private func plainTile(_ tab: NotchTab) -> some View {
                PageTile(tab: tab, shown: settings.isShown(tab), editing: model.editPages, lifted: dragging == tab) {
                    if model.editPages {
                        guard tab != .home else { return }
                        withAnimation(.easeOut(duration: 0.15)) { settings.setShown(tab, !settings.isShown(tab)) }
                    } else {
                        if !settings.isShown(tab) { settings.setShown(tab, true) }
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            model.tab = tab
                            model.showPages = false
                        }
                    }
                }
    }
}

private struct PageDrop: DropDelegate {
    let target: NotchTab
    @Binding var dragging: NotchTab?
    let settings: AppSettings

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target else { return }
        MainActor.assumeIsolated {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { settings.moveTab(d, before: target) }
        }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}

private struct PageTile: View {
    let tab: NotchTab
    let shown: Bool
    let editing: Bool
    let lifted: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tab == .home ? .white : tab.tint)
                    .frame(height: 24)
                Text(tab.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                Text(tab.blurb).font(.system(size: 9)).foregroundStyle(.white.opacity(0.42)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 70)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(hovering ? 0.12 : 0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(editing && shown ? tab.tint.opacity(tab == .home ? 0.35 : 0.7) : Color.white.opacity(0.06),
                                  lineWidth: editing && shown ? 1.5 : 1)
            )
            .overlay(alignment: .topTrailing) {
                if editing {
                    Image(systemName: shown ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(shown ? Color.accentColor : .white.opacity(0.35))
                        .padding(6)
                        .opacity(tab == .home ? 0.4 : 1)
                }
            }
            .opacity(editing && !shown ? 0.55 : 1)
            .scaleEffect(lifted ? 1.05 : (hovering ? 1.02 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(editing ? (tab == .home ? "Home is always shown" : (shown ? "Hide from the tab row" : "Show in the tab row")) : "Open \(tab.title)")
    }
}
