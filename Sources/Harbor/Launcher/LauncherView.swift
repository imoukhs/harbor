import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LauncherView: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject var settings = AppSettings.shared
    var onLaunch: (String) -> Void
    var onDismiss: () -> Void
    var onPickClip: (ClipItem) -> Void = { _ in }
    @FocusState private var searchFocused: Bool

    var body: some View {
        GeometryReader { geo in
            let iconSize = CGFloat(settings.iconSize)
            let gridWidth = min(geo.size.width - 160, CGFloat(settings.columns) * (iconSize + 70))
            let cellWidth = gridWidth / CGFloat(settings.columns)

            ZStack {
                Color.black.opacity(0.22)
                    .contentShape(Rectangle())
                    .onTapGesture { onDismiss() }

                VStack(spacing: 0) {
                    VStack(spacing: 14) {
                        searchField
                        filterChips(maxWidth: geo.size.width - 160)
                    }
                    .padding(.top, max(40, geo.size.height * 0.05))
                    .padding(.bottom, 30)

                    if model.filter == .clipboard {
                        ClipboardList(model: model, onPick: onPickClip)
                    } else if !model.isFiltering {
                        pagedGrid(width: geo.size.width, cellWidth: cellWidth, iconSize: iconSize)
                        pageDots.padding(.vertical, 28)
                    } else {
                        searchGrid(cellWidth: cellWidth, iconSize: iconSize)
                    }
                }
                .scaleEffect(model.presented ? 1 : 1.06)
                .opacity(model.presented ? 1 : 0)

                if let id = model.openFolder, let folder = model.folder(id) {
                    FolderOverlay(model: model, folder: folder, iconSize: iconSize, cellWidth: cellWidth, onLaunch: onLaunch)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: model.focusToken) { searchFocused = true }
        .onChange(of: model.query) { model.page = 0 }
        .onChange(of: model.filter) { model.page = 0 }
        .onAppear { searchFocused = true }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            TextField(model.filter == .clipboard ? "Search clipboard" : "Search apps", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .focused($searchFocused)
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: 440, height: 42)
        .background(LiquidGlass(cornerRadius: 21).environment(\.colorScheme, .dark))
        .overlay(Capsule().strokeBorder(Color.white.opacity(searchFocused ? 0.3 : (hasLiquidGlass ? 0 : 0.18))))
    }

    private func filterChips(maxWidth: CGFloat) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(model.filters, id: \.self) { f in
                    let on = model.filter == f
                    Button { withAnimation(.easeOut(duration: 0.15)) { model.filter = f } } label: {
                        Text(f.label)
                            .font(.system(size: 13, weight: on ? .semibold : .medium))
                            .foregroundStyle(on ? Color.black : Color.white.opacity(0.85))
                            .padding(.horizontal, 14)
                            .frame(height: 30)
                            .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
        }
        .scrollIndicators(.never)
        .frame(maxWidth: maxWidth)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func pagedGrid(width: CGFloat, cellWidth: CGFloat, iconSize: CGFloat) -> some View {
        let pages = model.pages(perPage: settings.columns * settings.rows)
        return HStack(spacing: 0) {
            ForEach(pages.indices, id: \.self) { i in
                grid(pages[i], cellWidth: cellWidth, iconSize: iconSize)
                    .frame(width: width, alignment: .top)
            }
        }
        .offset(x: -CGFloat(model.page) * width)
        .frame(width: width, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: model.page)
    }

    private func columns(_ cellWidth: CGFloat) -> [GridItem] {
        Array(repeating: GridItem(.fixed(cellWidth), spacing: 0), count: settings.columns)
    }

    private func grid(_ entries: [LauncherEntry], cellWidth: CGFloat, iconSize: CGFloat) -> some View {
        LazyVGrid(columns: columns(cellWidth), spacing: 26) {
            ForEach(entries) { entry in
                Group {
                    switch entry {
                    case .app(let path):
                        AppCell(model: model, path: path, iconSize: iconSize, width: cellWidth,
                                onLaunch: { onLaunch(path) }) { appMenu(path) }
                    case .folder(let f):
                        FolderCell(model: model, folder: f, iconSize: iconSize, width: cellWidth)
                    }
                }
                .onDrag {
                    model.draggingID = entry.id
                    return NSItemProvider(object: entry.id as NSString)
                }
                .onDrop(of: [.text], delegate: ReorderDropDelegate(target: entry.id, model: model))
            }
        }
    }

    @ViewBuilder
    private func appMenu(_ path: String) -> some View {
        Button("Open") { onLaunch(path) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        Divider()
        Menu("Add to Folder") {
            ForEach(model.folders, id: \.id) { f in
                Button(f.name) { withAnimation(.spring(response: 0.35)) { model.add(path, to: f.id) } }
            }
            if !model.folders.isEmpty { Divider() }
            Button("New Folder…") { withAnimation(.spring(response: 0.35)) { model.newFolder(with: path) } }
        }
    }

    private var pageDots: some View {
        let count = model.pages(perPage: settings.columns * settings.rows).count
        return HStack(spacing: 10) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(Color.white.opacity(i == model.page ? 0.95 : 0.35))
                    .frame(width: 8, height: 8)
                    .contentShape(Rectangle().inset(by: -6))
                    .onTapGesture { model.page = i }
            }
        }
        .opacity(count > 1 ? 1 : 0)
    }

    private func searchGrid(cellWidth: CGFloat, iconSize: CGFloat) -> some View {
        let results = model.searchResults
        return Group {
            if results.isEmpty {
                Text(model.query.isEmpty ? "No \(model.filter.label.lowercased()) apps" : "No apps match “\(model.query)”")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 60)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: columns(cellWidth), spacing: 26) {
                        ForEach(Array(results.enumerated()), id: \.element.path) { i, app in
                            AppCell(model: model, path: app.path, iconSize: iconSize, width: cellWidth,
                                    highlighted: i == 0 && !model.query.isEmpty, onLaunch: { onLaunch(app.path) }) { appMenu(app.path) }
                        }
                    }
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.never)
            }
        }
    }
}

struct AppCell<MenuContent: View>: View {
    @ObservedObject var model: LauncherModel
    let path: String
    let iconSize: CGFloat
    let width: CGFloat
    var highlighted = false
    var onLaunch: () -> Void
    @ViewBuilder var menu: () -> MenuContent
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: IconCache.shared.icon(path))
                .resizable()
                .interpolation(.high)
                .frame(width: iconSize, height: iconSize)
                .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
            Text(model.name(path))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .shadow(color: .black.opacity(0.5), radius: 2)
                .frame(maxWidth: width - 10)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(highlighted ? 0.16 : 0))
        )
        .scaleEffect(hovering ? 1.04 : 1)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .frame(width: width)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onLaunch)
        .contextMenu { menu() }
    }
}

struct FolderCell: View {
    @ObservedObject var model: LauncherModel
    let folder: LauncherFolder
    let iconSize: CGFloat
    let width: CGFloat
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 8) {
            let mini = (iconSize - 22) / 3
            ZStack {
                RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                    .fill(Color.white.opacity(0.2))
                    .overlay(RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.15)))
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(mini), spacing: 4), count: 3), spacing: 4) {
                    ForEach(folder.apps.prefix(9), id: \.self) { p in
                        Image(nsImage: IconCache.shared.icon(p)).resizable().frame(width: mini, height: mini)
                    }
                }
                .frame(width: iconSize - 14, height: iconSize - 14, alignment: .top)
            }
            .frame(width: iconSize, height: iconSize)
            Text(folder.name)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: width - 10)
        }
        .padding(8)
        .scaleEffect(hovering ? 1.04 : 1)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .frame(width: width)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { model.openFolder = folder.id } }
        .contextMenu {
            Button("Open Folder") { model.openFolder = folder.id }
            Button("Ungroup") { withAnimation(.spring(response: 0.35)) { model.ungroup(folder.id) } }
        }
    }
}

struct FolderOverlay: View {
    @ObservedObject var model: LauncherModel
    let folder: LauncherFolder
    let iconSize: CGFloat
    let cellWidth: CGFloat
    var onLaunch: (String) -> Void
    @State private var name = ""

    var body: some View {
        let cols = min(6, max(3, folder.apps.count))
        ZStack {
            Color.black.opacity(0.3)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.spring(response: 0.3)) { model.openFolder = nil } }

            VStack(spacing: 22) {
                TextField("Folder name", text: $name)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 300)
                    .onSubmit { model.rename(folder.id, to: name) }

                LazyVGrid(columns: Array(repeating: GridItem(.fixed(cellWidth), spacing: 0), count: cols), spacing: 22) {
                    ForEach(folder.apps, id: \.self) { p in
                        AppCell(model: model, path: p, iconSize: iconSize, width: cellWidth, onLaunch: { onLaunch(p) }) {
                            Button("Open") { onLaunch(p) }
                            Button("Remove from Folder") {
                                withAnimation(.spring(response: 0.35)) { model.remove(p, from: folder.id) }
                            }
                        }
                    }
                }
            }
            .padding(30)
            .background(GlassBackground(cornerRadius: 30))
        }
        .onAppear { name = folder.name }
        .onDisappear { if name != folder.name { model.rename(folder.id, to: name) } }
    }
}

struct ReorderDropDelegate: DropDelegate {
    let target: String
    let model: LauncherModel

    func dropEntered(info: DropInfo) {
        guard let dragging = model.draggingID, dragging != target else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.move(dragging, before: target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        model.draggingID = nil
        model.save()
        return true
    }
}
