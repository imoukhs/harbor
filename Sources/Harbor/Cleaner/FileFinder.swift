import AppKit
import CryptoKit
import SwiftUI

struct FoundFile: Identifiable, Hashable {
    let url: URL
    let size: Int64
    let opened: Date?
    let modified: Date?
    var id: String { url.path }

    enum Kind: String, CaseIterable, Identifiable {
        case all = "All kinds", video = "Videos", image = "Images", audio = "Audio",
             archive = "Archives", diskImage = "Disk images", document = "Documents", other = "Other"
        var id: String { rawValue }
    }

    var kind: Kind {
        switch url.pathExtension.lowercased() {
        case "mp4", "mov", "mkv", "avi", "m4v", "webm", "braw", "mxf": .video
        case "jpg", "jpeg", "png", "heic", "tiff", "tif", "gif", "raw", "cr2", "nef", "arw", "psd", "webp": .image
        case "mp3", "wav", "aiff", "aif", "flac", "m4a", "aac": .audio
        case "zip", "rar", "7z", "tar", "gz", "tgz", "xz", "bz2": .archive
        case "dmg", "iso", "pkg", "xip", "img", "vmdk", "qcow2", "utm": .diskImage
        case "pdf", "doc", "docx", "ppt", "pptx", "key", "pages", "xls", "xlsx", "numbers": .document
        default: .other
        }
    }

    /// Last opened, or last changed when the Mac doesn't know.
    var lastUse: Date? { opened ?? modified }
}

/// Scans your home folder (not ~/Library, which the Cleaner handles) for big files and copies.
enum FileFinder {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let largeMinimum: Int64 = 50_000_000
    static let duplicateMinimum: Int64 = 1_000_000
    private static let skipped: Set<String> = ["Library", ".Trash"]
    private static let skippedFolders: Set<String> = ["node_modules", ".git", "DerivedData", "Pods", ".build", "venv", ".venv"]

    /// Every file of 1 MB or more under your home folder. `progress` gets the running file count.
    static func scan(progress: @escaping @Sendable (Int) -> Void) -> [FoundFile] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey,
                                         .contentAccessDateKey, .contentModificationDateKey, .isSymbolicLinkKey]
        var out: [FoundFile] = []
        var count = 0
        let tops = (try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for top in tops where !skipped.contains(top.lastPathComponent) {
            guard let e = fm.enumerator(at: top, includingPropertiesForKeys: Array(keys),
                                        options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                        errorHandler: { _, _ in true }) else { continue }
            while let url = e.nextObject() as? URL {
                guard let v = try? url.resourceValues(forKeys: keys), v.isSymbolicLink != true else { continue }
                if v.isDirectory == true {
                    if skippedFolders.contains(url.lastPathComponent) { e.skipDescendants() }
                    continue
                }
                guard v.isRegularFile == true else { continue }
                count += 1
                if count % 2000 == 0 { progress(count) }
                let size = Int64(v.totalFileAllocatedSize ?? 0)
                guard size >= duplicateMinimum else { continue }
                out.append(FoundFile(url: url, size: size, opened: v.contentAccessDate, modified: v.contentModificationDate))
            }
        }
        progress(count)
        return out
    }

    /// Groups of identical files: same size, then same first 64 KB, then same full contents.
    static func duplicates(in files: [FoundFile]) -> [[FoundFile]] {
        var groups: [[FoundFile]] = []
        for (_, sameSize) in Dictionary(grouping: files, by: \.size) where sameSize.count > 1 {
            for (_, sameStart) in Dictionary(grouping: sameSize, by: { hash($0.url, limit: 65_536) }) where sameStart.count > 1 {
                for (key, same) in Dictionary(grouping: sameStart, by: { hash($0.url, limit: nil) }) where same.count > 1 && key != nil {
                    // Oldest first: that's the one kept by default.
                    groups.append(same.sorted { ($0.modified ?? .distantFuture) < ($1.modified ?? .distantFuture) })
                }
            }
        }
        return groups.sorted { $0[0].size * Int64($0.count - 1) > $1[0].size * Int64($1.count - 1) }
    }

    private static func hash(_ url: URL, limit: Int?) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var sha = SHA256()
        var read = 0
        while true {
            let want = limit.map { min(1 << 20, $0 - read) } ?? (1 << 20)
            guard want > 0, let chunk = try? h.read(upToCount: want), !chunk.isEmpty else { break }
            sha.update(data: chunk)
            read += chunk.count
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class FileFinderModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable { case large = "Large Files", duplicates = "Duplicates"; var id: String { rawValue } }
    enum Age: String, CaseIterable, Identifiable {
        case any = "Any age", six = "Not opened in 6 months", year = "Not opened in a year"
        var id: String { rawValue }
    }
    enum Phase: Equatable { case idle, scanning(Int), hashing, ready }

    @Published var mode: Mode = .large
    @Published var phase: Phase = .idle
    @Published var files: [FoundFile] = []
    @Published var groups: [[FoundFile]] = []
    @Published var kind: FoundFile.Kind = .all
    @Published var age: Age = .any
    @Published var query = ""
    @Published var chosen: Set<String> = []
    @Published var message: String?

    var large: [FoundFile] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let cutoff: Date? = switch age {
        case .any: nil
        case .six: Date().addingTimeInterval(-182 * 86400)
        case .year: Date().addingTimeInterval(-365 * 86400)
        }
        return files.filter { f in
            f.size >= FileFinder.largeMinimum
                && (kind == .all || f.kind == kind)
                && (cutoff == nil || (f.lastUse ?? .distantPast) < cutoff!)
                && (q.isEmpty || f.url.lastPathComponent.localizedCaseInsensitiveContains(q))
        }
        .sorted { $0.size > $1.size }
    }

    var wasted: Int64 { groups.reduce(0) { $0 + $1[0].size * Int64($1.count - 1) } }

    var chosenBytes: Int64 {
        var seen = Set<String>(), total: Int64 = 0
        for f in files + groups.flatMap({ $0 }) where chosen.contains(f.id) && seen.insert(f.id).inserted { total += f.size }
        return total
    }

    func scan() {
        phase = .scanning(0)
        chosen = []
        message = nil
        Task.detached(priority: .userInitiated) {
            let found = FileFinder.scan { n in Task { @MainActor in self.phase = .scanning(n) } }
            await MainActor.run { self.files = found; self.phase = .hashing }
            let dupes = FileFinder.duplicates(in: found)
            await MainActor.run {
                self.groups = dupes
                self.phase = .ready
            }
        }
    }

    /// Ticks every copy except the oldest in each group.
    func chooseExtraCopies() {
        for g in groups { for f in g.dropFirst() { chosen.insert(f.id) } }
    }

    var extraCopyCount: Int { groups.reduce(0) { $0 + $1.count - 1 } }

    /// One click: keeps the oldest copy in every set and moves the rest to the Trash.
    func trashExtraCopies() {
        chosen = Set(groups.flatMap { $0.dropFirst().map(\.id) })
        trashChosen()
    }

    func trashChosen() {
        var moved = 0, failed = 0, bytes: Int64 = 0
        let all = Dictionary((files + groups.flatMap { $0 }).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in chosen {
            guard let f = all[id], f.url.path.hasPrefix(FileFinder.home.path + "/") else { continue }
            if (try? FileManager.default.trashItem(at: f.url, resultingItemURL: nil)) != nil {
                moved += 1; bytes += f.size
            } else { failed += 1 }
        }
        let gone = Set(chosen)
        files.removeAll { gone.contains($0.id) }
        groups = groups.map { $0.filter { !gone.contains($0.id) } }.filter { $0.count > 1 }
        chosen = []
        message = "Moved \(moved) file\(moved == 1 ? "" : "s") (\(formatBytes(bytes))) to the Trash."
            + (failed > 0 ? " \(failed) couldn't be moved." : "") + " Use Put Back in the Trash to undo."
    }
}

struct FileFinderView: View {
    @StateObject private var model = FileFinderModel()
    @State private var confirming = false
    @State private var confirmingDupes = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().opacity(0.4)
            footer
        }
        .alert("Move \(model.chosen.count) file\(model.chosen.count == 1 ? "" : "s") to the Trash?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive) { model.trashChosen() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(formatBytes(model.chosenBytes)) goes to the Trash. You can put the files back until you empty it.")
        }
        .alert("Delete all \(model.extraCopyCount) duplicate\(model.extraCopyCount == 1 ? "" : "s")?", isPresented: $confirmingDupes) {
            Button("Move Duplicates to Trash", role: .destructive) { model.trashExtraCopies() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Harbor keeps the oldest copy of each file and moves the other \(model.extraCopyCount) to the Trash, freeing \(formatBytes(model.wasted)). You can put them back until you empty the Trash.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Picker("", selection: $model.mode) {
                ForEach(FileFinderModel.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            if model.mode == .large {
                Picker("", selection: $model.kind) { ForEach(FoundFile.Kind.allCases) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().fixedSize()
                Picker("", selection: $model.age) { ForEach(FileFinderModel.Age.allCases) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().fixedSize()
                TextField("Search", text: $model.query).textFieldStyle(.roundedBorder).frame(maxWidth: 180)
            }
            Spacer()
            Button(model.phase == .idle ? "Scan" : "Scan Again") { model.scan() }
                .disabled(isBusy)
        }
        .controlSize(.small)
        .padding(14)
    }

    private var isBusy: Bool {
        if case .scanning = model.phase { return true }
        return model.phase == .hashing
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle:
            VStack(spacing: 10) {
                Image(systemName: "doc.text.magnifyingglass").font(.system(size: 40, weight: .light)).foregroundStyle(.secondary)
                Text("Find what's taking up space").font(.system(size: 16, weight: .semibold))
                Text("Harbor looks through your home folder for files over 50 MB and for identical copies. macOS may ask to let Harbor see Desktop, Documents and Downloads.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
                Button("Scan") { model.scan() }.buttonStyle(.borderedProminent).padding(.top, 6)
            }
        case .scanning(let n):
            ProgressView("Looking through \(n.formatted()) files…")
        case .hashing:
            ProgressView("Comparing files to find copies…")
        case .ready:
            if model.mode == .large { largeList } else { duplicateList }
        }
    }

    private var largeList: some View {
        let items = model.large
        return Group {
            if items.isEmpty {
                Text("No files over 50 MB match.").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { fileRow($0, note: lastUse($0)) }
                    }
                    .padding(14)
                }
            }
        }
    }

    private var duplicateList: some View {
        Group {
            if model.groups.isEmpty {
                Text("No duplicate files over 1 MB found.").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.on.doc.fill").font(.system(size: 22)).foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(formatBytes(model.wasted)) in duplicates").font(.system(size: 15, weight: .semibold))
                                Text("\(model.extraCopyCount) extra cop\(model.extraCopyCount == 1 ? "y" : "ies") across \(model.groups.count) file\(model.groups.count == 1 ? "" : "s"). The oldest copy of each is kept.")
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Select Extra Copies") { model.chooseExtraCopies() }.controlSize(.small)
                            Button { confirmingDupes = true } label: {
                                Label("Delete All Duplicates", systemImage: "trash")
                            }
                            .buttonStyle(.borderedProminent).tint(.red).controlSize(.regular)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.08)))
                        ForEach(model.groups, id: \.first!.id) { g in
                            VStack(spacing: 4) {
                                ForEach(Array(g.enumerated()), id: \.element.id) { i, f in
                                    fileRow(f, note: i == 0 ? "Oldest copy" : "Copy")
                                }
                            }
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func lastUse(_ f: FoundFile) -> String {
        guard let d = f.lastUse else { return "" }
        return "Opened " + d.formatted(.relative(presentation: .named))
    }

    private func fileRow(_ f: FoundFile, note: String) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { model.chosen.contains(f.id) }, set: { on in
                if on { model.chosen.insert(f.id) } else { model.chosen.remove(f.id) }
            }))
            .labelsHidden().toggleStyle(.checkbox)
            Image(nsImage: NSWorkspace.shared.icon(forFile: f.url.path)).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(f.url.lastPathComponent).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Text(f.url.deletingLastPathComponent().path.replacingOccurrences(of: FileFinder.home.path, with: "~"))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer()
            Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(formatBytes(f.size)).font(.system(size: 12, weight: .medium)).monospacedDigit().frame(width: 72, alignment: .trailing)
            Button { NSWorkspace.shared.activateFileViewerSelecting([f.url]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Show in Finder")
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }

    private var footer: some View {
        HStack {
            if let m = model.message { Text(m).font(.system(size: 12)).foregroundStyle(.green) }
            Spacer()
            Button("Move to Trash · \(formatBytes(model.chosenBytes))") { confirming = true }
                .buttonStyle(.borderedProminent).tint(.red).controlSize(.large)
                .disabled(model.chosen.isEmpty)
        }
        .padding(14)
    }
}
