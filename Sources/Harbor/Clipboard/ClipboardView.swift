import AppKit
import SwiftUI

/// The launcher's Clipboard tab: what you copied, newest first, pinned items on top.
struct ClipboardList: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject var history = ClipboardHistory.shared
    var onPick: (ClipItem) -> Void

    var body: some View {
        let items = history.search(model.query)
        VStack(spacing: 0) {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 30, weight: .light))
                    Text(model.query.isEmpty ? "Nothing copied yet" : "Nothing copied matches “\(model.query)”")
                        .font(.system(size: 16, weight: .medium))
                    if model.query.isEmpty {
                        Text("Text, links, images and files you copy show up here.")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                .foregroundStyle(.white.opacity(0.75))
                .padding(.top, 60)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                                ClipRow(item: item, selected: i == model.clipSelection)
                                    .id(item.id)
                                    .onHover { if $0 { model.clipSelection = i } }
                                    .onTapGesture { onPick(item) }
                                    .contextMenu {
                                        Button("Paste") { onPick(item) }
                                        Button("Copy") { history.copy(item) }
                                        Button(item.pinned ? "Unpin" : "Pin") { history.togglePin(item) }
                                        Divider()
                                        Button("Delete", role: .destructive) { history.delete(item) }
                                    }
                            }
                        }
                        .padding(.bottom, 20)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: model.clipSelection) { _, i in
                        guard items.indices.contains(i) else { return }
                        proxy.scrollTo(items[i].id)
                    }
                }
                footer
            }
        }
        .frame(width: 680)
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: model.query) { model.clipSelection = 0 }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Text(AppSettings.shared.clipboardPaste ? "↩ Paste" : "↩ Copy")
            Text("↑↓ Choose")
            Text("Right-click to pin or delete")
            Spacer()
            Button("Clear History") { history.clear() }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.8))
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(0.5))
        .padding(.horizontal, 14)
        .padding(.vertical, 18)
    }
}

private struct ClipRow: View {
    let item: ClipItem
    let selected: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            sourceIcon
            content
            Spacer(minLength: 8)
            if item.pinned {
                Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(.orange)
            }
            Text(item.date, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.white.opacity(selected ? 0.16 : 0.06)))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var sourceIcon: some View {
        if let id = item.sourceBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 26, height: 26)
        } else {
            Image(systemName: item.symbol)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 26, height: 26)
        }
    }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .image:
            HStack(spacing: 10) {
                if let img = ClipboardHistory.shared.image(item) {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 160, maxHeight: 70)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                Text("Image · \(item.text)").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
            }
        case .files:
            HStack(spacing: 8) {
                if let first = item.files.first {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: first)).resizable().frame(width: 22, height: 22)
                }
                Text(item.preview).font(.system(size: 14)).foregroundStyle(.white).lineLimit(1)
            }
        case .link:
            Text(item.text).font(.system(size: 14)).foregroundStyle(Color(red: 0.55, green: 0.75, blue: 1)).lineLimit(1)
        case .text:
            Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 14))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
    }
}
