import AppKit

struct AppInfo: Hashable {
    let path: String
    let name: String
    var category = "Other"
    var url: URL { URL(fileURLWithPath: path) }
}

struct LauncherFolder: Codable, Equatable {
    var id: UUID
    var name: String
    var apps: [String]
}

enum LauncherEntry: Codable, Equatable, Identifiable {
    case app(String)
    case folder(LauncherFolder)

    var id: String {
        switch self {
        case .app(let path): path
        case .folder(let f): f.id.uuidString
        }
    }
}

enum LauncherFilter: Hashable {
    case all, running, clipboard, category(String)
    var label: String {
        switch self {
        case .all: "All"
        case .running: "Running"
        case .clipboard: "Clipboard"
        case .category(let c): c
        }
    }
}

enum AppCatalog {
    /// Readable category from the app's LSApplicationCategoryType ("public.app-category.developer-tools").
    static func category(_ path: String) -> String {
        let plist = URL(fileURLWithPath: path + "/Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plist),
              let raw = dict["LSApplicationCategoryType"] as? String,
              let last = raw.split(separator: ".").last else { return "Other" }
        let names = ["developer-tools": "Developer", "graphics-design": "Design", "photography": "Design",
                     "video": "Media", "music": "Media", "entertainment": "Media", "games": "Games",
                     "social-networking": "Social", "productivity": "Productivity", "business": "Productivity",
                     "utilities": "Utilities", "education": "Education", "reference": "Education",
                     "finance": "Finance", "news": "News", "lifestyle": "Lifestyle", "health-fitness": "Lifestyle",
                     "travel": "Lifestyle", "healthcare-fitness": "Lifestyle", "medical": "Lifestyle", "weather": "Utilities", "sports": "Games"]
        if let n = names[String(last)] { return n }
        if last.hasSuffix("-games") { return "Games" }
        return last.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
    }

    static func scan() -> [AppInfo] {
        let fm = FileManager.default
        let roots = ["/Applications", "/Applications/Utilities", "/System/Applications",
                     "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var seen = Set<String>()
        var out: [AppInfo] = []

        func add(_ path: String) {
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            guard seen.insert(real).inserted else { return }
            let name = (fm.displayName(atPath: path) as NSString).deletingPathExtension
            out.append(AppInfo(path: path, name: name, category: category(path)))
        }

        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items where !item.hasPrefix(".") {
                let path = root + "/" + item
                if item.hasSuffix(".app") {
                    add(path)
                } else if item != "Utilities" {
                    // One level deeper, for vendor folders like "/Applications/Adobe Photoshop/".
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
                       let sub = try? fm.contentsOfDirectory(atPath: path) {
                        for s in sub where s.hasSuffix(".app") { add(path + "/" + s) }
                    }
                }
            }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

@MainActor
final class IconCache {
    static let shared = IconCache()
    private var cache: [String: NSImage] = [:]

    func icon(_ path: String) -> NSImage {
        if let i = cache[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        cache[path] = i
        return i
    }
}

@MainActor
final class LauncherModel: ObservableObject {
    @Published var entries: [LauncherEntry] = []
    @Published var query = ""
    @Published var filter: LauncherFilter = .all
    @Published var page = 0
    @Published var openFolder: UUID?
    @Published var presented = false
    @Published var focusToken = 0
    /// Highlighted row in the Clipboard tab.
    @Published var clipSelection = 0
    var draggingID: String?
    private(set) var apps: [String: AppInfo] = [:]
    private let key = "launcher.layout"

    func reload() {
        let scanned = AppCatalog.scan()
        apps = Dictionary(scanned.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var saved: [LauncherEntry] = []
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([LauncherEntry].self, from: data) {
            saved = decoded
        }
        // Keep the saved order, drop apps that were deleted, append new ones at the end.
        var used = Set<String>()
        var merged: [LauncherEntry] = []
        for e in saved {
            switch e {
            case .app(let p) where apps[p] != nil && !used.contains(p):
                used.insert(p); merged.append(e)
            case .folder(var f):
                f.apps = f.apps.filter { apps[$0] != nil && used.insert($0).inserted }
                if !f.apps.isEmpty { merged.append(.folder(f)) }
            default: break
            }
        }
        for a in scanned where !used.contains(a.path) { merged.append(.app(a.path)) }
        entries = merged
        save()
    }

    func save() {
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: key) }
    }

    func name(_ path: String) -> String { apps[path]?.name ?? (path as NSString).lastPathComponent }

    func pages(perPage: Int) -> [[LauncherEntry]] {
        guard perPage > 0, !entries.isEmpty else { return [[]] }
        return stride(from: 0, to: entries.count, by: perPage).map {
            Array(entries[$0..<min($0 + perPage, entries.count)])
        }
    }

    /// True when the grid shows a flat, filtered list instead of the paged layout.
    var isFiltering: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty || filter != .all }

    /// Filter chips: All, Running, then categories (largest first), with Other last.
    var filters: [LauncherFilter] {
        var counts: [String: Int] = [:]
        let sizes = categorySizes
        for a in apps.values { counts[group(a, sizes), default: 0] += 1 }
        let cats = counts.keys.filter { $0 != "Other" }.sorted { (counts[$0]!, $1) > (counts[$1]!, $0) }
        let clip: [LauncherFilter] = AppSettings.shared.clipboardEnabled ? [.clipboard] : []
        return [.all, .running] + clip + cats.map { .category($0) } + (counts["Other"] != nil ? [.category("Other")] : [])
    }

    /// Small categories (under 3 apps) fold into "Other" so the chip row stays short.
    private var categorySizes: [String: Int] {
        var c: [String: Int] = [:]
        for a in apps.values { c[a.category, default: 0] += 1 }
        return c
    }

    private func group(_ a: AppInfo, _ sizes: [String: Int]? = nil) -> String {
        (sizes ?? categorySizes)[a.category, default: 0] >= 3 ? a.category : "Other"
    }

    private var runningPaths: Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.resolvingSymlinksInPath().path })
    }

    var searchResults: [AppInfo] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard isFiltering, filter != .clipboard else { return [] }
        let running = filter == .running ? runningPaths : []
        let sizes = categorySizes
        let all = apps.values.filter { a in
            let passes: Bool
            switch filter {
            case .all: passes = true
            case .running: passes = running.contains(URL(fileURLWithPath: a.path).resolvingSymlinksInPath().path)
            case .category(let c): passes = group(a, sizes) == c
            case .clipboard: passes = false
            }
            return passes && (q.isEmpty || a.name.localizedCaseInsensitiveContains(q))
        }
        return all.sorted { a, b in
            let pa = a.name.lowercased().hasPrefix(q.lowercased())
            let pb = b.name.lowercased().hasPrefix(q.lowercased())
            if pa != pb { return pa }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    func folder(_ id: UUID) -> LauncherFolder? {
        for e in entries { if case .folder(let f) = e, f.id == id { return f } }
        return nil
    }

    var folders: [LauncherFolder] {
        entries.compactMap { if case .folder(let f) = $0 { f } else { nil } }
    }

    private func updateFolder(_ id: UUID, _ change: (inout LauncherFolder) -> Void) {
        guard let i = entries.firstIndex(where: { $0.id == id.uuidString }),
              case .folder(var f) = entries[i] else { return }
        change(&f)
        if f.apps.isEmpty { entries.remove(at: i); if openFolder == id { openFolder = nil } }
        else { entries[i] = .folder(f) }
        save()
    }

    func newFolder(with path: String) {
        guard let i = entries.firstIndex(of: .app(path)) else { return }
        let f = LauncherFolder(id: UUID(), name: "New Folder", apps: [path])
        entries[i] = .folder(f)
        save()
        openFolder = f.id
    }

    func add(_ path: String, to id: UUID) {
        entries.removeAll { $0 == .app(path) }
        updateFolder(id) { $0.apps.append(path) }
    }

    func remove(_ path: String, from id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id.uuidString }) else { return }
        entries.insert(.app(path), at: i + 1)
        updateFolder(id) { $0.apps.removeAll { $0 == path } }
    }

    func rename(_ id: UUID, to name: String) {
        updateFolder(id) { $0.name = name.isEmpty ? "Folder" : name }
    }

    func ungroup(_ id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id.uuidString }),
              case .folder(let f) = entries[i] else { return }
        entries.replaceSubrange(i...i, with: f.apps.map { .app($0) })
        save()
    }

    func move(_ id: String, before target: String) {
        guard id != target, let from = entries.firstIndex(where: { $0.id == id }) else { return }
        let item = entries.remove(at: from)
        let to = entries.firstIndex(where: { $0.id == target }) ?? entries.count
        entries.insert(item, at: to >= from ? min(to + 1, entries.count) : to)
    }

    func resetToAlphabetical() {
        UserDefaults.standard.removeObject(forKey: key)
        reload()
    }
}
