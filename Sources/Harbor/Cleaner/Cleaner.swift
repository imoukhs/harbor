import AppKit
import SwiftUI

// MARK: - Categories

/// What happens to a category's items when cleaned.
enum CleanMode {
    case delete      // rebuilt automatically by the apps that use them
    case trash       // moved to the Trash, recoverable
    case emptyTrash  // permanently empties the Trash
}

enum CleanCategory: String, CaseIterable, Identifiable {
    case appCaches, logs, devCaches, xcode, installers, trash
    var id: String { rawValue }

    var title: String {
        switch self {
        case .appCaches: "App caches"
        case .logs: "Logs and crash reports"
        case .devCaches: "Developer caches"
        case .xcode: "Xcode build data"
        case .installers: "Old installers in Downloads"
        case .trash: "Trash"
        }
    }

    var detail: String {
        switch self {
        case .appCaches: "Temporary files apps rebuild when needed. Apps that are open are skipped."
        case .logs: "Old app logs and crash reports."
        case .devCaches: "npm, uv, pip, Gradle, Bun, pnpm and Yarn download caches. They re-download on demand."
        case .xcode: "DerivedData, simulator caches and old device support files."
        case .installers: ".dmg, .pkg, .xip and .iso files older than 3 days. Moved to the Trash."
        case .trash: "Permanently deletes everything in the Trash."
        }
    }

    var symbol: String {
        switch self {
        case .appCaches: "shippingbox.fill"
        case .logs: "doc.text.fill"
        case .devCaches: "hammer.fill"
        case .xcode: "swift"
        case .installers: "arrow.down.app.fill"
        case .trash: "trash.fill"
        }
    }

    var color: Color {
        switch self {
        case .appCaches: .blue
        case .logs: .gray
        case .devCaches: .orange
        case .xcode: .cyan
        case .installers: .purple
        case .trash: .red
        }
    }

    var mode: CleanMode {
        switch self {
        case .installers: .trash
        case .trash: .emptyTrash
        default: .delete
        }
    }

    /// Safe to clean without review: regenerable data only.
    var isRoutine: Bool { mode == .delete }

    var defaultOn: Bool { self != .trash }
}

struct CleanItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let bytes: Int64
    var id: URL { url }
}

struct CategoryResult: Identifiable {
    let category: CleanCategory
    var items: [CleanItem]
    var unreadable = false
    var id: CleanCategory { category }
    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

// MARK: - Scanner

enum CleanScanner {
    static let home = FileManager.default.homeDirectoryForCurrentUser

    static func scan(_ category: CleanCategory) -> CategoryResult {
        let fm = FileManager.default
        func children(_ rel: String) -> [URL] {
            let dir = home.appendingPathComponent(rel)
            return (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [])) ?? []
        }
        func existing(_ rels: [String]) -> [URL] {
            rels.map { home.appendingPathComponent($0) }.filter { fm.fileExists(atPath: $0.path) }
        }

        var urls: [URL] = []
        switch category {
        case .appCaches:
            let running = runningAppKeys()
            urls = children("Library/Caches").filter { url in
                let name = url.lastPathComponent.lowercased()
                if name.hasPrefix("com.apple.") || name == "cloudkit" || name.hasPrefix(".") { return false }
                if let me = Bundle.main.bundleIdentifier?.lowercased(), name == me { return false }
                return !running.contains(name)
            }
        case .logs:
            urls = children("Library/Logs").filter { !$0.lastPathComponent.hasPrefix(".") }
        case .devCaches:
            urls = existing([".npm/_cacache", ".cache/uv", ".cache/pip", ".gradle/caches", ".bun/install/cache",
                             "Library/pnpm/store", ".yarn/berry/cache", ".cache/yarn", ".pnpm-store"])
        case .xcode:
            urls = existing(["Library/Developer/Xcode/DerivedData", "Library/Developer/CoreSimulator/Caches",
                             "Library/Developer/Xcode/iOS DeviceSupport", "Library/Developer/Xcode/watchOS DeviceSupport",
                             "Library/Developer/Xcode/macOS DeviceSupport"])
            // Clean what's inside, not the folders themselves (Xcode expects them to exist).
            urls = urls.flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        case .installers:
            let cutoff = Date().addingTimeInterval(-3 * 86_400)
            let exts: Set<String> = ["dmg", "pkg", "xip", "iso", "mpkg"]
            urls = children("Downloads").filter { url in
                guard exts.contains(url.pathExtension.lowercased()) else { return false }
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return date < cutoff
            }
        case .trash:
            let dir = home.appendingPathComponent(".Trash")
            guard let list = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                return CategoryResult(category: category, items: [], unreadable: true)
            }
            urls = list.filter { $0.lastPathComponent != ".DS_Store" }
        }

        let items = urls.compactMap { url -> CleanItem? in
            guard isSafe(url) else { return nil }
            let size = allocatedSize(url)
            return size > 0 ? CleanItem(url: url, name: displayName(url), bytes: size) : nil
        }
        return CategoryResult(category: category, items: items.sorted { $0.bytes > $1.bytes })
    }

    /// Never touch anything outside the home folder or reached through a symlink.
    static func isSafe(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(home.path + "/"), !path.contains("/../") else { return false }
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        return parent.hasPrefix(home.resolvingSymlinksInPath().path)
    }

    private static func displayName(_ url: URL) -> String {
        let name = url.lastPathComponent
        switch name {
        case "_cacache": return "npm"
        case "uv": return "uv (Python)"
        case "caches" where url.path.contains(".gradle"): return "Gradle"
        case "cache" where url.path.contains(".bun"): return "Bun"
        case "store" where url.path.contains("pnpm"): return "pnpm"
        default:
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name),
               let n = FileManager.default.displayName(atPath: app.path) as String? {
                return n.replacingOccurrences(of: ".app", with: "")
            }
            return name
        }
    }

    private static func runningAppKeys() -> Set<String> {
        var keys = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier?.lowercased() { keys.insert(id) }
            if let n = app.localizedName?.lowercased() { keys.insert(n) }
        }
        return keys
    }

    static func allocatedSize(_ url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .isSymbolicLinkKey]
        if let v = try? url.resourceValues(forKeys: Set(keys)), v.isSymbolicLink == true { return 0 }
        if let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
            return Int64(v.totalFileAllocatedSize ?? 0)
        }
        var total: Int64 = 0
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        while let f = e?.nextObject() as? URL {
            if let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
                total += Int64(v.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }
}

// MARK: - Model

@MainActor
final class CleanerModel: ObservableObject {
    enum Phase: Equatable { case idle, scanning, ready, cleaning, done(freed: Int64) }

    @Published var phase: Phase = .idle
    @Published var results: [CleanCategory: CategoryResult] = [:]
    @Published var selected: Set<CleanCategory> = CleanerSettings.shared.categories

    var selectedBytes: Int64 {
        selected.reduce(0) { $0 + (results[$1]?.bytes ?? 0) }
    }

    func scan() async {
        phase = .scanning
        results = [:]
        await withTaskGroup(of: CategoryResult.self) { group in
            for c in CleanCategory.allCases {
                group.addTask(priority: .utility) { CleanScanner.scan(c) }
            }
            for await r in group { results[r.category] = r }
        }
        phase = .ready
    }

    func toggle(_ c: CleanCategory) {
        if selected.contains(c) { selected.remove(c) } else { selected.insert(c) }
        CleanerSettings.shared.categories = selected
    }

    /// Cleans the selected categories (or `only` these) and returns bytes freed.
    @discardableResult
    func clean(only: Set<CleanCategory>? = nil) async -> Int64 {
        let cats = only ?? selected
        let work = cats.compactMap { results[$0] }
        phase = .cleaning
        let freed = await Task.detached(priority: .utility) { () -> Int64 in
            var freed: Int64 = 0
            let fm = FileManager.default
            for r in work {
                for item in r.items where CleanScanner.isSafe(item.url) {
                    do {
                        switch r.category.mode {
                        case .delete, .emptyTrash: try fm.removeItem(at: item.url)
                        case .trash: try fm.trashItem(at: item.url, resultingItemURL: nil)
                        }
                        freed += item.bytes
                    } catch { continue }
                }
            }
            return freed
        }.value
        // Without Full Disk Access Harbor can't list the Trash; ask Finder to empty it instead.
        if cats.contains(.trash), results[.trash]?.unreadable == true {
            NSAppleScript(source: "tell application \"Finder\" to empty trash")?.executeAndReturnError(nil)
        }
        CleanerSettings.shared.lastCleaned = Date()
        CleanerSettings.shared.totalFreed += freed
        phase = .done(freed: freed)
        return freed
    }
}

func formatBytes(_ b: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
}
