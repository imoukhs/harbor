import AppKit
import SwiftUI

struct InstalledApp: Identifiable, Hashable {
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    /// When you last opened it (Spotlight), and when it was installed.
    var lastUsed: Date?
    var added: Date?
    var id: String { url.path }
}

enum AppSort: String, CaseIterable, Identifiable {
    case name = "Name", size = "Largest", leastUsed = "Least used", recent = "Recently installed"
    var id: String { rawValue }
}

enum AppFilter: String, CaseIterable, Identifiable {
    case all = "All", unused = "Unused 3+ months", large = "Over 1 GB", running = "Running"
    var id: String { rawValue }
}

/// Something an app left in your Library: settings, caches, saved state, containers.
struct Leftover: Identifiable, Hashable {
    let url: URL
    let kind: String
    var size: Int64 = 0
    var id: String { url.path }
}

/// Finds apps you installed and the files they leave behind. Everything goes to the Trash,
/// so an uninstall can be undone with Put Back.
enum AppUninstaller {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let appFolders = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]

    /// Apps in /Applications and ~/Applications (one folder deep), without Apple's own.
    static func installedApps() -> [InstalledApp] {
        let fm = FileManager.default
        var found: [InstalledApp] = []
        func add(_ url: URL) {
            guard let b = Bundle(url: url), let id = b.bundleIdentifier,
                  !id.hasPrefix("com.apple."), id != Bundle.main.bundleIdentifier else { return }
            let name = url.deletingPathExtension().lastPathComponent
            let version = b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let md = MDItemCreateWithURL(nil, url as CFURL)
            let used = md.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
            let added = md.flatMap { MDItemCopyAttribute($0, kMDItemDateAdded) as? Date }
                ?? (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            found.append(InstalledApp(url: url, name: name, bundleID: id, version: version, lastUsed: used, added: added))
        }
        for folder in appFolders {
            for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                if item.pathExtension == "app" { add(item); continue }
                var dir: ObjCBool = false
                if fm.fileExists(atPath: item.path, isDirectory: &dir), dir.boolValue {
                    for sub in (try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil)) ?? []
                    where sub.pathExtension == "app" { add(sub) }
                }
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Writes what an uninstall would remove to ~/Library/Logs/Harbor-leftovers.txt (for troubleshooting).
    static func dump(bundleID: String) {
        let apps = installedApps()
        var out = ""
        if let app = apps.first(where: { $0.bundleID == bundleID }) {
            out += "\(app.name) \(app.url.path)\n"
            for l in leftovers(for: app, otherIDs: Set(apps.map(\.bundleID))) {
                out += "\(l.kind) | \(formatBytes(l.size)) | \(l.url.path)\n"
            }
        } else { out = "not found\n" }
        try? out.write(to: home.appendingPathComponent("Library/Logs/Harbor-leftovers.txt"), atomically: true, encoding: .utf8)
    }

    private static let places: [(path: String, kind: String, byName: Bool)] = [
        ("Library/Application Support", "App data", true),
        ("Library/Caches", "Cache", true),
        ("Library/Preferences", "Settings", false),
        ("Library/Preferences/ByHost", "Settings", false),
        ("Library/Saved Application State", "Saved windows", false),
        ("Library/Containers", "Container", false),
        ("Library/Group Containers", "Shared container", false),
        ("Library/Application Scripts", "Scripts", false),
        ("Library/HTTPStorages", "Web data", false),
        ("Library/WebKit", "Web data", false),
        ("Library/Cookies", "Cookies", false),
        ("Library/Logs", "Logs", true),
        ("Library/LaunchAgents", "Background item", false),
    ]

    /// Files in your Library that belong to `app`. Matches the bundle ID exactly (or followed
    /// by a dot), or the app's own folder name; never anything another installed app owns.
    static func leftovers(for app: InstalledApp, otherIDs: Set<String>) -> [Leftover] {
        let fm = FileManager.default
        let id = app.bundleID.lowercased()
        let name = app.name.lowercased()
        let others = otherIDs.map { $0.lowercased() }.filter { $0 != id }
        var out: [Leftover] = []
        for place in places {
            let dir = home.appendingPathComponent(place.path)
            for item in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                let file = item.lastPathComponent.lowercased()
                let stem = (file as NSString).deletingPathExtension
                // Settings and app data must match exactly; elsewhere "id.Something" is the app's own
                // helper (WhatsApp's ServiceExtension, Cursor's ShipIt).
                let exactOnly = place.path == "Library/Preferences" || place.path == "Library/Application Support"
                var match = stem == id || (!exactOnly && file.hasPrefix(id + "."))
                    || (place.path.contains("Group Containers") && (stem.hasSuffix("." + id) || stem.hasSuffix(id)))
                if !match, place.byName, name.count >= 4 { match = file == name }
                guard match else { continue }
                // Leave alone anything that's really another app's (com.google.Chrome vs com.google.Chrome.canary).
                if others.contains(where: { $0.count > id.count && (stem == $0 || file.hasPrefix($0 + ".")) }) { continue }
                guard CleanScanner.isSafe(item) else { continue }
                out.append(Leftover(url: item, kind: place.kind, size: CleanScanner.allocatedSize(item)))
            }
            // "Google Chrome" keeps its data in Google/Chrome, "Microsoft Edge" in Microsoft Edge/...
            let words = app.name.split(separator: " ", maxSplits: 1).map(String.init)
            if place.byName, words.count == 2, words[1].count >= 4 {
                let nested = dir.appendingPathComponent(words[0]).appendingPathComponent(words[1])
                if fm.fileExists(atPath: nested.path), CleanScanner.isSafe(nested), !out.contains(where: { $0.url == nested }) {
                    out.append(Leftover(url: nested, kind: place.kind, size: CleanScanner.allocatedSize(nested)))
                }
            }
        }
        return out.sorted { $0.size > $1.size }
    }
}

@MainActor
final class UninstallerModel: ObservableObject {
    @Published var apps: [InstalledApp] = []
    @Published var sizes: [String: Int64] = [:]
    @Published var query = ""
    @Published var sort: AppSort = .name
    @Published var filter: AppFilter = .all
    @Published var selected: InstalledApp?
    @Published var leftovers: [Leftover] = []
    @Published var chosen: Set<String> = []
    @Published var scanning = false
    @Published var working = false
    @Published var message: String?

    var filtered: [InstalledApp] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let cutoff = Date().addingTimeInterval(-90 * 86400)
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var list = apps.filter { app in
            guard q.isEmpty || app.name.localizedCaseInsensitiveContains(q) else { return false }
            switch filter {
            case .all: return true
            case .unused: return (app.lastUsed ?? .distantPast) < cutoff
            case .large: return (sizes[app.id] ?? 0) > 1_000_000_000
            case .running: return running.contains(app.bundleID)
            }
        }
        switch sort {
        case .name: break
        case .size: list.sort { (sizes[$0.id] ?? 0) > (sizes[$1.id] ?? 0) }
        case .leastUsed: list.sort { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        case .recent: list.sort { ($0.added ?? .distantPast) > ($1.added ?? .distantPast) }
        }
        return list
    }

    /// Total size of the apps in the current list.
    var filteredSize: Int64 { filtered.reduce(0) { $0 + (sizes[$1.id] ?? 0) } }

    var totalChosen: Int64 {
        guard let app = selected else { return 0 }
        return (sizes[app.id] ?? 0) + leftovers.filter { chosen.contains($0.id) }.reduce(0) { $0 + $1.size }
    }

    func load() {
        Task.detached(priority: .userInitiated) {
            let list = AppUninstaller.installedApps()
            await MainActor.run { self.apps = list }
            for app in list {
                let size = CleanScanner.allocatedSize(app.url)
                await MainActor.run { self.sizes[app.id] = size }
            }
        }
    }

    func select(_ app: InstalledApp) {
        selected = app
        leftovers = []
        chosen = []
        message = nil
        scanning = true
        let others = Set(apps.map(\.bundleID))
        Task.detached(priority: .userInitiated) {
            let found = AppUninstaller.leftovers(for: app, otherIDs: others)
            await MainActor.run {
                guard self.selected == app else { return }
                self.leftovers = found
                self.chosen = Set(found.map(\.id))
                self.scanning = false
            }
        }
    }

    func uninstall() async {
        guard let app = selected else { return }
        working = true
        defer { working = false }
        // Quit it first so it can't recreate its files.
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID) {
            running.terminate()
        }
        for _ in 0..<30 where !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let freed = totalChosen
        // The Finder asks for your password when an app needs it (installed by an admin).
        do {
            _ = try await NSWorkspace.shared.recycle([app.url])
        } catch {
            message = "Couldn't move \(app.name) to the Trash. Drag it to the Trash in Finder instead."
            return
        }
        var failed = 0
        for item in leftovers where chosen.contains(item.id) {
            if (try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)) == nil { failed += 1 }
        }
        apps.removeAll { $0 == app }
        selected = nil
        leftovers = []
        message = "Moved \(app.name) and its files to the Trash (\(formatBytes(freed)))."
            + (failed > 0 ? " \(failed) file\(failed == 1 ? "" : "s") couldn't be moved." : "")
            + " Use Put Back in the Trash to undo."
    }
}

struct UninstallerView: View {
    @StateObject private var model = UninstallerModel()
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 0) {
            appList.frame(width: 300)
            Divider().opacity(0.4)
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if model.apps.isEmpty { model.load() } }
        .alert("Uninstall \(model.selected?.name ?? "")?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive) { Task { await model.uninstall() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The app and \(model.chosen.count) related item\(model.chosen.count == 1 ? "" : "s") (\(formatBytes(model.totalChosen))) go to the Trash. The app quits first. You can put them back from the Trash.")
        }
    }

    private var appList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search apps", text: $model.query).textFieldStyle(.plain)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
            .padding([.horizontal, .top], 12)
            HStack(spacing: 8) {
                Picker("Show", selection: $model.filter) {
                    ForEach(AppFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Sort", selection: $model.sort) {
                    ForEach(AppSort.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            Text("\(model.filtered.count) apps · \(formatBytes(model.filteredSize))")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.top, 6)
            List(model.filtered, selection: Binding(get: { model.selected?.id }, set: { id in
                if let app = model.apps.first(where: { $0.id == id }) { model.select(app) }
            })) { app in
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name).lineLimit(1)
                        Text(usedText(app)).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if let s = model.sizes[app.id] {
                        Text(formatBytes(s)).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .tag(app.id)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder private var detail: some View {
        if let app = model.selected {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 16) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.system(size: 20, weight: .bold))
                        Text([app.version.isEmpty ? nil : "Version \(app.version)", app.bundleID].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        Text(app.url.deletingLastPathComponent().path).font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                    Spacer()
                }
                .padding(22)
                Divider().opacity(0.4)
                if model.scanning {
                    ProgressView("Looking for its files…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            row(title: "\(app.name).app", kind: "Application", size: model.sizes[app.id], url: app.url, toggle: nil)
                            ForEach(model.leftovers) { item in
                                row(title: item.url.lastPathComponent, kind: item.kind, size: item.size, url: item.url,
                                    toggle: Binding(get: { model.chosen.contains(item.id) }, set: { on in
                                        if on { model.chosen.insert(item.id) } else { model.chosen.remove(item.id) }
                                    }))
                            }
                            if model.leftovers.isEmpty {
                                Text("No leftover files found in your Library.")
                                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 8)
                            }
                        }
                        .padding(18)
                    }
                }
                Divider().opacity(0.4)
                HStack {
                    if let m = model.message { Text(m).font(.system(size: 12)).foregroundStyle(.red) }
                    Spacer()
                    Button {
                        confirming = true
                    } label: {
                        Text(model.working ? "Uninstalling…" : "Uninstall · \(formatBytes(model.totalChosen))").frame(minWidth: 140)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
                    .disabled(model.scanning || model.working)
                }
                .padding(16)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "trash.square").font(.system(size: 40, weight: .light)).foregroundStyle(.secondary)
                Text("Choose an app to uninstall").font(.system(size: 16, weight: .semibold))
                Text("Harbor finds the settings, caches and data it left in your Library, and moves everything to the Trash.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 320)
                if let m = model.message {
                    Text(m).font(.system(size: 12)).foregroundStyle(.green).multilineTextAlignment(.center)
                        .frame(maxWidth: 360).padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func usedText(_ app: InstalledApp) -> String {
        guard let d = app.lastUsed else { return "Never opened" }
        if Date().timeIntervalSince(d) < 86400 { return "Used today" }
        return "Used " + d.formatted(.relative(presentation: .named))
    }

    private func row(title: String, kind: String, size: Int64?, url: URL, toggle: Binding<Bool>?) -> some View {
        HStack(spacing: 10) {
            if let toggle { Toggle("", isOn: toggle).labelsHidden().toggleStyle(.checkbox) }
            else { Image(systemName: "checkmark.square.fill").foregroundStyle(.secondary) }
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Text(kind).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if let size { Text(formatBytes(size)).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit() }
            Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Show in Finder")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }
}
