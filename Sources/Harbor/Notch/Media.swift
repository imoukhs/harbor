import AppKit
import SwiftUI

// MARK: - Streaming platforms

/// Where something is playing: a music app, or a video/music site open in a browser.
struct MediaPlatform: Equatable {
    let name: String
    let symbol: String
    let color: Color
    /// True for sites that are usually video (used to word the card "Watching" instead of "Listening").
    let isVideo: Bool

    static let spotify = MediaPlatform(name: "Spotify", symbol: "music.note", color: Color(red: 0.12, green: 0.84, blue: 0.38), isVideo: false)
    static let appleMusic = MediaPlatform(name: "Apple Music", symbol: "music.note", color: Color(red: 0.98, green: 0.24, blue: 0.35), isVideo: false)

    /// Known sites, matched against the tab's host (and path, where a site also has non-player pages).
    private static let sites: [(host: String, path: String?, platform: MediaPlatform)] = [
        ("music.youtube.com", nil, .init(name: "YouTube Music", symbol: "music.note", color: .red, isVideo: false)),
        ("youtube.com", "/watch", .init(name: "YouTube", symbol: "play.rectangle.fill", color: .red, isVideo: true)),
        ("youtube.com", "/shorts", .init(name: "YouTube", symbol: "play.rectangle.fill", color: .red, isVideo: true)),
        ("youtu.be", nil, .init(name: "YouTube", symbol: "play.rectangle.fill", color: .red, isVideo: true)),
        ("crunchyroll.com", "/watch", .init(name: "Crunchyroll", symbol: "play.tv.fill", color: .orange, isVideo: true)),
        ("netflix.com", "/watch", .init(name: "Netflix", symbol: "play.tv.fill", color: .red, isVideo: true)),
        ("primevideo.com", "/detail", .init(name: "Prime Video", symbol: "play.tv.fill", color: .cyan, isVideo: true)),
        ("amazon.com", "/gp/video/detail", .init(name: "Prime Video", symbol: "play.tv.fill", color: .cyan, isVideo: true)),
        ("disneyplus.com", "/video", .init(name: "Disney+", symbol: "play.tv.fill", color: .blue, isVideo: true)),
        ("disneyplus.com", "/play", .init(name: "Disney+", symbol: "play.tv.fill", color: .blue, isVideo: true)),
        ("max.com", "/video", .init(name: "Max", symbol: "play.tv.fill", color: .indigo, isVideo: true)),
        ("hulu.com", "/watch", .init(name: "Hulu", symbol: "play.tv.fill", color: .green, isVideo: true)),
        ("tv.apple.com", nil, .init(name: "Apple TV+", symbol: "appletv.fill", color: .white, isVideo: true)),
        ("twitch.tv", nil, .init(name: "Twitch", symbol: "dot.radiowaves.left.and.right", color: .purple, isVideo: true)),
        ("vimeo.com", nil, .init(name: "Vimeo", symbol: "play.rectangle.fill", color: .cyan, isVideo: true)),
        ("open.spotify.com", nil, .init(name: "Spotify Web", symbol: "music.note", color: .green, isVideo: false)),
        ("music.apple.com", nil, .init(name: "Apple Music Web", symbol: "music.note", color: .pink, isVideo: false)),
        ("soundcloud.com", nil, .init(name: "SoundCloud", symbol: "cloud.fill", color: .orange, isVideo: false)),
        ("deezer.com", nil, .init(name: "Deezer", symbol: "music.note", color: .purple, isVideo: false)),
        ("tidal.com", nil, .init(name: "TIDAL", symbol: "music.note", color: .white, isVideo: false)),
        ("audiomack.com", nil, .init(name: "Audiomack", symbol: "music.note", color: .orange, isVideo: false)),
        ("boomplay.com", nil, .init(name: "Boomplay", symbol: "music.note", color: .blue, isVideo: false)),
        ("music.amazon.com", nil, .init(name: "Amazon Music", symbol: "music.note", color: .cyan, isVideo: false)),
        ("pandora.com", nil, .init(name: "Pandora", symbol: "music.note", color: .blue, isVideo: false)),
        ("aniwatch", nil, .init(name: "Anime", symbol: "play.tv.fill", color: .pink, isVideo: true)),
        ("hianime", nil, .init(name: "HiAnime", symbol: "play.tv.fill", color: .pink, isVideo: true)),
    ]

    static func site(for urlString: String) -> MediaPlatform? {
        guard let url = URL(string: urlString), let host = url.host?.lowercased() else { return nil }
        for s in sites where host == s.host || host.hasSuffix("." + s.host) || (!s.host.contains(".") && host.contains(s.host)) {
            if let p = s.path, !url.path.contains(p) { continue }
            return s.platform
        }
        return nil
    }

    /// Strips the " - YouTube" style suffix sites add to tab titles.
    static func cleanTitle(_ title: String, platform: MediaPlatform) -> String {
        var t = title.replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
        for suffix in [" - " + platform.name, " | " + platform.name, " – " + platform.name, " - Crunchyroll", " | Netflix",
                       " - Watch on Crunchyroll", " | Crunchyroll"] where t.hasSuffix(suffix) {
            t = String(t.dropLast(suffix.count))
        }
        return t.trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Browsers

enum Browsers {
    /// Browsers Harbor can ask for their tabs (Chromium family share one AppleScript dictionary).
    static let chromium = ["company.thebrowser.Browser", "company.thebrowser.dia", "com.google.Chrome",
                           "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi", "com.operasoftware.Opera"]
    static let safari = ["com.apple.Safari"]
    static var all: Set<String> { Set(chromium + safari) }

    /// Apps whose full-screen windows are almost always video.
    static let videoPlayers: Set<String> = ["com.colliderli.iina", "org.videolan.vlc", "com.apple.QuickTimePlayerX",
                                            "com.apple.TV", "com.firecore.infuse", "com.netflix.Netflix",
                                            "com.plexapp.plexmediaplayer", "tv.plex.desktop", "com.movist.MovistPro"]

    struct Tab { let url: String; let title: String; let active: Bool; var windowID: CGWindowID? = nil; var imageURL: String? = nil }

    /// Tabs of a running browser. Runs AppleScript, so call it off the main thread.
    static func tabs(bundleID: String) -> [Tab] {
        let isSafari = safari.contains(bundleID)
        let nameKey = isSafari ? "name" : "title"
        let activeKey = isSafari ? "current tab" : "active tab"
        let src = """
        tell application id "\(bundleID)"
            if (count of windows) is 0 then return {}
            set out to {}
            try
                set a to \(activeKey) of front window
                set end of out to {URL of a, \(nameKey) of a, "1"}
            end try
            try
                repeat with w in windows
                    repeat with t in tabs of w
                        set end of out to {URL of t, \(nameKey) of t, "0"}
                    end repeat
                end repeat
            end try
            return out
        end tell
        """
        var err: NSDictionary?
        guard let d = NSAppleScript(source: src)?.executeAndReturnError(&err), d.numberOfItems > 0 else { return [] }
        var tabs: [Tab] = []
        for i in 1...d.numberOfItems {
            guard let row = d.atIndex(i), row.numberOfItems >= 3 else { continue }
            tabs.append(Tab(url: row.atIndex(1)?.stringValue ?? "", title: row.atIndex(2)?.stringValue ?? "",
                            active: row.atIndex(3)?.stringValue == "1"))
        }
        return tabs
    }

    /// Tabs read through Accessibility: each window's web page and its address. More reliable than
    /// AppleScript for browsers like Dia, whose scripting can report a stale tab. Main thread only.
    @MainActor
    static func axTabs(pid: pid_t) -> [Tab] {
        let app = AX.app(pid)
        // Chromium builds its accessibility tree only when asked.
        AX.set(app, "AXManualAccessibility", kCFBooleanTrue)
        var tabs: [Tab] = []
        for win in AX.elements(app, "AXWindows") {
            let main = AX.bool(win, "AXMain") ?? false
            let title = AX.string(win, "AXTitle") ?? ""
            if let (url, image) = webArea(win) {
                tabs.append(Tab(url: url, title: title, active: main, windowID: AX.windowID(win), imageURL: image))
            } else if !title.isEmpty {
                tabs.append(Tab(url: "", title: title, active: main, windowID: AX.windowID(win)))
            }
        }
        return tabs.sorted { $0.active && !$1.active }
    }

    /// Breadth-first search for the first AXWebArea under an element, returning its URL.
    @MainActor
    private static func webArea(_ root: AXUIElement) -> (String, String?)? {
        func url(_ el: AXUIElement) -> String? {
            (AX.value(el, "AXURL") as? URL)?.absoluteString ?? AX.value(el, "AXURL") as? String
        }
        var queue = [root]
        var seen = 0
        while !queue.isEmpty, seen < 600 {
            let el = queue.removeFirst()
            seen += 1
            if AX.string(el, "AXRole") == "AXWebArea", let page = url(el) {
                return (page, pageImage(el))
            }
            queue.append(contentsOf: AX.elements(el, "AXChildren"))
        }
        return nil
    }

    /// The largest photo on the page (episode thumbnail, poster), skipping icons and logos.
    @MainActor
    private static func pageImage(_ area: AXUIElement) -> String? {
        var queue = [area], seen = 0, best: (String, CGFloat)?
        while !queue.isEmpty, seen < 1500 {
            let el = queue.removeFirst()
            seen += 1
            if AX.string(el, "AXRole") == "AXImage",
               let src = (AX.value(el, "AXURL") as? URL)?.absoluteString ?? AX.value(el, "AXURL") as? String,
               src.hasPrefix("http"), !src.lowercased().contains(".svg"),
               let size = AX.size(el), size.width >= 120, size.height >= 68 {
                let area = size.width * size.height
                if area > (best?.1 ?? 0) { best = (src, area) }
            }
            queue.append(contentsOf: AX.elements(el, "AXChildren"))
        }
        return best?.0
    }

    /// Matches a platform from a window title when no address is available ("… - YouTube", "Crunchyroll").
    static func platform(forTitle title: String) -> MediaPlatform? {
        let t = title.lowercased()
        let pairs: [(String, String)] = [("youtube music", "https://music.youtube.com/"), ("youtube", "https://youtube.com/watch"),
                                         ("crunchyroll", "https://crunchyroll.com/watch"), ("netflix", "https://netflix.com/watch"),
                                         ("prime video", "https://primevideo.com/detail"), ("disney+", "https://disneyplus.com/video"),
                                         ("twitch", "https://twitch.tv/"), ("soundcloud", "https://soundcloud.com/")]
        guard !t.contains("watch popular anime"), !t.hasSuffix("| netflix") || t.contains("watch") else { return nil }
        return pairs.first { t.contains($0.0) }.flatMap { MediaPlatform.site(for: $0.1) }
    }

    /// Sends a hardware media key (play/pause, next, previous) to whatever is playing.
    static func mediaKey(_ key: Int32) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key << 16) | ((down ? 0xA : 0xB) << 8))
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
    static let playPauseKey: Int32 = 16, nextKey: Int32 = 17, previousKey: Int32 = 18
}

// MARK: - Lyrics

struct LyricLine: Equatable, Identifiable {
    let id: Int
    let time: Double
    let text: String
}

/// Time-synced lyrics from LRCLIB (lrclib.net), a free, open lyrics database.
@MainActor
final class LyricsService: ObservableObject {
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var plain: String?
    @Published private(set) var loading = false
    private var key = ""
    private var cache: [String: ([LyricLine], String?)] = [:]

    var hasSynced: Bool { !lines.isEmpty }

    func index(at time: Double) -> Int? {
        guard !lines.isEmpty, time >= lines[0].time - 0.3 else { return nil }
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].time <= time + 0.3 { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    func line(at time: Double) -> String? {
        index(at: time).map { lines[$0].text }.flatMap { $0.isEmpty ? nil : $0 }
    }

    func load(title: String, artist: String, album: String, duration: Double) {
        let k = "\(title)|\(artist)"
        guard k != key else { return }
        key = k
        lines = []; plain = nil
        guard AppSettings.shared.lyricsEnabled, !title.isEmpty else { return }
        if let hit = cache[k] { lines = hit.0; plain = hit.1; return }
        loading = true
        Task {
            let result = await Self.fetch(title: title, artist: artist, album: album, duration: duration)
            guard self.key == k else { return }
            self.cache[k] = result
            self.lines = result.0
            self.plain = result.1
            self.loading = false
        }
    }

    func clear() { key = ""; lines = []; plain = nil; loading = false }

    private nonisolated static func fetch(title: String, artist: String, album: String, duration: Double) async -> ([LyricLine], String?) {
        func get(_ path: String, _ items: [URLQueryItem]) async -> Any? {
            var c = URLComponents(string: "https://lrclib.net/api/" + path)!
            c.queryItems = items
            var req = URLRequest(url: c.url!)
            req.setValue("Harbor (macOS notch app)", forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 8
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try? JSONSerialization.jsonObject(with: data)
        }
        var items = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        if !album.isEmpty { items.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        var record = await get("get", items) as? [String: Any]
        if record?["syncedLyrics"] as? String == nil {
            let found = await get("search", [URLQueryItem(name: "track_name", value: title),
                                             URLQueryItem(name: "artist_name", value: artist)]) as? [[String: Any]]
            record = found?.first { $0["syncedLyrics"] is String } ?? found?.first ?? record
        }
        guard let record else { return ([], nil) }
        let synced = (record["syncedLyrics"] as? String).map(parse) ?? []
        return (synced, record["plainLyrics"] as? String)
    }

    /// Parses LRC lines like "[01:23.45] text" (a line may carry several time tags).
    private nonisolated static func parse(_ lrc: String) -> [LyricLine] {
        var out: [(Double, String)] = []
        let tag = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
        for raw in lrc.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            let ns = line as NSString
            let matches = tag.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard let last = matches.last else { continue }
            let text = ns.substring(from: last.range.location + last.range.length).trimmingCharacters(in: .whitespaces)
            for m in matches {
                let t = (Double(ns.substring(with: m.range(at: 1))) ?? 0) * 60 + (Double(ns.substring(with: m.range(at: 2))) ?? 0)
                out.append((t, text))
            }
        }
        return out.sorted { $0.0 < $1.0 }.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }
}
