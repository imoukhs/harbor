import AppKit
import IOKit.ps

// MARK: - Now playing (Music + Spotify via AppleScript)

struct TrackSnapshot: Sendable {
    let player: String
    let playing: Bool
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let position: Double
    let artworkURL: String?
}

/// A media tab found in a browser.
struct BrowserMedia: Sendable {
    let bundleID: String
    var url: String
    let title: String
    var windowID: CGWindowID? = nil
    var imageURL: String? = nil
}

/// What's playing: Spotify and Music (with full controls and lyrics) through AppleScript,
/// plus video and music sites open in browsers (Arc, Dia, Chrome, Safari…), controlled with media keys.
@MainActor
final class NowPlaying: ObservableObject {
    @Published var player: String?
    @Published var isPlaying = false
    @Published var title = ""
    @Published var artist = ""
    @Published var duration: Double = 0
    @Published var artwork: NSImage?
    /// The service it's playing on (Spotify, Apple Music, YouTube, Crunchyroll…).
    @Published var platform: MediaPlatform?
    /// The app it's playing in, for the badge icon.
    @Published var sourceBundleID: String?
    /// True for a browser tab: no play state or position, controls use media keys.
    @Published var isBrowser = false
    let lyrics = LyricsService()
    private var position: Double = 0
    private var stamp = Date()
    private var artKey = ""
    /// When each browser window first showed its current page (newest video wins).
    private var tabSeen: [String: Date] = [:]
    /// Full video titles and channels looked up from YouTube, by page address.
    private var fullTitles: [String: (title: String, channel: String)] = [:]
    /// The page the notch is showing now, so it stays put until you open another video.
    private var shownURL: String?
    private var snapshotWindow: CGWindowID?
    private var pageImage: URL?
    private var usingSnapshot = false
    private var lastSnapshot = Date.distantPast
    private var timer: Timer?
    private let queue = DispatchQueue(label: "harbor.nowplaying")

    var hasTrack: Bool { player != nil && !title.isEmpty }

    func elapsed(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        return min(duration, isPlaying ? position + date.timeIntervalSince(stamp) : position)
    }

    func start() {
        guard timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.poll() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    /// Writes what each browser reports to ~/Library/Logs/Harbor-media.txt (for troubleshooting).
    func dumpBrowsers() {
        var out = "Accessibility trusted: \(AXIsProcessTrusted())\n"
        for app in NSWorkspace.shared.runningApplications where Browsers.all.contains(app.bundleIdentifier ?? "") {
            out += "== \(app.localizedName ?? "") windows: \(AX.elements(AX.app(app.processIdentifier), "AXWindows").count)\n"
            for t in Browsers.tabs(bundleID: app.bundleIdentifier ?? "") { out += "  script: \(t.active ? "*" : " ") \(t.url) | \(t.title)\n" }
            out += "== \(app.localizedName ?? "") (Accessibility)\n"
            for t in Browsers.axTabs(pid: app.processIdentifier) { out += "\(t.active ? "*" : " ") \(t.url) | \(t.title)\n" }
        }
        out += "-> now: \(platform?.name ?? "none") | \(title)\n"
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Harbor-media.txt")
        try? out.write(to: url, atomically: true, encoding: .utf8)
    }

    func poll() {
        let running = NSWorkspace.shared.runningApplications
        let ids = Set(running.compactMap(\.bundleIdentifier))
        let spotify = ids.contains("com.spotify.client"), music = ids.contains("com.apple.Music")
        // Front-most browser first, so the tab you're looking at wins.
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let browsers = AppSettings.shared.browserMedia
            ? running.compactMap(\.bundleIdentifier).filter { Browsers.all.contains($0) }
                .sorted { a, _ in a == front }
            : []
        guard spotify || music || !browsers.isEmpty else { apply(nil); return }
        // Accessibility first (main thread): every browser window showing a video or music site.
        // With several open, the window you're looking at wins, then whichever video started last;
        // an old tab left open in another window no longer sticks.
        var candidates: [(media: BrowserMedia, focused: Bool, seen: Date)] = []
        var live = Set<String>()
        for b in browsers {
            guard let app = running.first(where: { $0.bundleIdentifier == b }) else { continue }
            for t in Browsers.axTabs(pid: app.processIdentifier) {
                var media: BrowserMedia?
                if MediaPlatform.site(for: t.url) != nil {
                    media = BrowserMedia(bundleID: b, url: t.url, title: t.title, windowID: t.windowID, imageURL: t.imageURL)
                } else if let p = Browsers.platform(forTitle: t.title) {
                    media = BrowserMedia(bundleID: b, url: t.url.isEmpty ? Self.siteURL(p) : t.url, title: t.title, windowID: t.windowID)
                }
                guard var m = media else { continue }
                if MediaPlatform.site(for: m.url) == nil, let p = Browsers.platform(forTitle: t.title) { m.url = Self.siteURL(p) }
                let key = "\(b)|\(t.windowID.map(String.init) ?? "")|\(t.title)"
                live.insert(key)
                let seen = tabSeen[key] ?? Date()
                tabSeen[key] = seen
                candidates.append((m, b == front && t.active, seen))
            }
        }
        tabSeen = tabSeen.filter { live.contains($0.key) }
        let shown = shownURL
        let axFound = (candidates.first(where: \.focused)
            ?? candidates.first(where: { $0.media.url == shown })
            ?? candidates.max(by: { $0.seen < $1.seen }))?.media
        queue.async { [weak self] in
            var found: [TrackSnapshot] = []
            if spotify, let t = Self.read("Spotify") { found.append(t) }
            if music, let t = Self.read("Music") { found.append(t) }
            if let playing = found.first(where: \.playing) {
                Task { @MainActor in self?.apply(playing) }
                return
            }
            // No window on screen shows a video: ask the browsers for their tabs. Only the tab
            // in front counts, or the video already showing if it's still open (picture in
            // picture, another Space). Old videos in background tabs never take over.
            var tab: BrowserMedia? = axFound
            if tab == nil {
                var kept: BrowserMedia?
                for b in browsers {
                    let tabs = Browsers.tabs(bundleID: b)
                    if let t = tabs.first(where: { $0.active && MediaPlatform.site(for: $0.url) != nil }) {
                        tab = BrowserMedia(bundleID: b, url: t.url, title: t.title)
                        break
                    }
                    if kept == nil, let shown, let t = tabs.first(where: { $0.url == shown }) {
                        kept = BrowserMedia(bundleID: b, url: t.url, title: t.title)
                    }
                }
                if tab == nil { tab = kept }
            }
            // Which browsers are actually making sound right now.
            let audible = AudioActivity.audibleApps()
            if tab == nil, let b = browsers.first(where: { audible.contains($0) }) {
                // Sound from a browser with no video in front: a video playing in a background tab.
                let tabs = Browsers.tabs(bundleID: b)
                if let t = tabs.first(where: { $0.url == shown }) ?? tabs.last(where: { MediaPlatform.site(for: $0.url) != nil }) {
                    tab = BrowserMedia(bundleID: b, url: t.url, title: t.title)
                }
            }
            let app = found.first
            let tabPlaying = tab.map { audible.contains($0.bundleID) } ?? false
            Task { @MainActor in self?.choose(app: app, tab: tab, tabPlaying: tabPlaying) }
        }
    }

    // MARK: Choosing between Spotify/Music and a browser video

    /// When each source last played (or first showed up), and when its current play started.
    private var lastActive: [String: Date] = [:]
    private var playStart: [String: Date] = [:]

    private func mark(_ key: String, playing: Bool, firstSeen: Date) {
        if playing {
            if playStart[key] == nil { playStart[key] = Date() }
            lastActive[key] = Date()
        } else {
            playStart[key] = nil
            if lastActive[key] == nil { lastActive[key] = firstSeen }
        }
    }

    /// Whatever is making sound wins; if both are, the one that started last; if neither, the one used last.
    /// A paused song never pushes out a video you just opened, and vice versa.
    private func choose(app: TrackSnapshot?, tab: BrowserMedia?, tabPlaying: Bool) {
        let appKey = "app:" + (app?.player ?? "")
        let tabKey = "tab:" + (tab?.url ?? "")
        // A paused app track first seen now counts as old; a tab first seen now counts as new.
        if let app { mark(appKey, playing: app.playing, firstSeen: .distantPast) }
        if tab != nil { mark(tabKey, playing: tabPlaying, firstSeen: Date()) }
        let live = Set([app.map { _ in appKey }, tab.map { _ in tabKey }].compactMap { $0 })
        lastActive = lastActive.filter { live.contains($0.key) }
        playStart = playStart.filter { live.contains($0.key) }

        guard let tab else { apply(app); return }
        guard let app else { applyBrowser(tab, playing: tabPlaying); return }
        let useTab: Bool
        switch (app.playing, tabPlaying) {
        case (true, false): useTab = false
        case (false, true): useTab = true
        case (true, true): useTab = (playStart[tabKey] ?? .distantPast) > (playStart[appKey] ?? .distantPast)
        case (false, false): useTab = (lastActive[tabKey] ?? .distantPast) >= (lastActive[appKey] ?? .distantPast)
        }
        if useTab { applyBrowser(tab, playing: tabPlaying) } else { apply(app) }
    }

    private func apply(_ t: TrackSnapshot?) {
        guard let t else {
            shownURL = nil
            if player != nil {
                player = nil; isPlaying = false; title = ""; artist = ""; artwork = nil; artKey = ""
                platform = nil; sourceBundleID = nil; isBrowser = false
                lyrics.clear()
            }
            return
        }
        player = t.player
        isBrowser = false; shownURL = nil
        platform = t.player == "Spotify" ? .spotify : .appleMusic
        sourceBundleID = t.player == "Spotify" ? "com.spotify.client" : "com.apple.Music"
        isPlaying = t.playing
        title = t.title
        artist = t.artist
        duration = t.duration
        position = t.position
        stamp = Date()
        let key = t.player + t.title + t.artist + t.album
        if key != artKey {
            artKey = key
            loadArtwork(t, key: key)
        }
        lyrics.load(title: t.title, artist: t.artist, album: t.album, duration: t.duration)
    }

    private func applyBrowser(_ m: BrowserMedia, playing: Bool = false) {
        guard let site = MediaPlatform.site(for: m.url) else { apply(nil); return }
        shownURL = m.url
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: m.bundleID).first
        player = app?.localizedName ?? "Browser"
        isBrowser = true
        platform = site
        sourceBundleID = m.bundleID
        isPlaying = playing // from the browser's sound output
        let raw = m.title.replacingOccurrences(of: #"^Space \d+:\s*"#, with: "", options: .regularExpression)
        let cleaned = MediaPlatform.cleanTitle(raw, platform: site)
        // Browsers cut long window titles ("Season 2 Slash…"); the page address often has the full name.
        var name = cleaned
        if name.isEmpty || name.hasSuffix("…"), let slug = URL(string: m.url)?.lastPathComponent,
           slug.contains("-"), slug.count > 3 {
            name = slug.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        title = name.isEmpty ? site.name : name
        artist = site.name
        if let full = fullTitles[m.url] { title = full.title; artist = full.channel }
        duration = 0
        position = 0
        let key = "browser" + m.url
        if key != artKey {
            artKey = key
            loadFullTitle(m.url)
            usingSnapshot = false
            artwork = nil
            snapshotWindow = m.windowID
            pageImage = m.imageURL.flatMap(URL.init(string:))
            loadPageArtwork(m.url, key: key)
        } else if usingSnapshot, let id = m.windowID, Date().timeIntervalSince(lastSnapshot) > 8 {
            // Keep the frame fresh while the video plays.
            snapshot(id, key: key)
        }
        lyrics.clear()
    }

    /// Browsers shorten window titles; YouTube's oEmbed endpoint gives the full title and channel.
    private func loadFullTitle(_ page: String) {
        guard fullTitles[page] == nil, let url = URL(string: page), Self.youTubeID(url) != nil,
              var c = URLComponents(string: "https://www.youtube.com/oembed") else { return }
        c.queryItems = [URLQueryItem(name: "url", value: page), URLQueryItem(name: "format", value: "json")]
        guard let api = c.url else { return }
        Task {
            guard let data = try? await URLSession.shared.data(from: api).0,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let t = json["title"] as? String, !t.isEmpty else { return }
            self.fullTitles[page] = (t, json["author_name"] as? String ?? "YouTube")
            if self.artKey == "browser" + page {
                self.title = t
                self.artist = self.fullTitles[page]!.channel
            }
        }
    }

    nonisolated private static func siteURL(_ p: MediaPlatform) -> String {
        ["YouTube Music": "https://music.youtube.com/", "YouTube": "https://www.youtube.com/watch",
         "Crunchyroll": "https://www.crunchyroll.com/watch", "Netflix": "https://www.netflix.com/watch",
         "Prime Video": "https://www.primevideo.com/detail", "Disney+": "https://www.disneyplus.com/video",
         "Twitch": "https://www.twitch.tv/", "SoundCloud": "https://soundcloud.com/"][p.name] ?? "https://example.com/"
    }

    /// Artwork for a browser video: YouTube's thumbnail, else the page's preview image (og:image),
    /// else the site's icon.
    private func loadPageArtwork(_ page: String, key: String) {
        guard let url = URL(string: page), let host = url.host else { return }
        Task {
            var candidates: [URL] = []
            if let id = Self.youTubeID(url) {
                candidates.append(URL(string: "https://i.ytimg.com/vi/\(id)/maxresdefault.jpg")!)
                candidates.append(URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")!)
            } else if let og = await Self.previewImage(url) {
                candidates.append(og)
            }
            if let img = self.pageImage { candidates.append(img) }
            for c in candidates {
                if let data = try? await URLSession.shared.data(from: c).0, let img = NSImage(data: data), img.size.width > 120 {
                    if self.artKey == key { self.artwork = img }
                    return
                }
            }
            guard self.artKey == key else { return }
            // Sites that block outside requests (Crunchyroll, Netflix…): snapshot the video in the browser window.
            if let id = self.snapshotWindow { self.snapshot(id, key: key, fallbackHost: host) }
            else { self.loadFavicon(host: host, key: key) }
        }
    }

    private func snapshot(_ id: CGWindowID, key: String, fallbackHost: String? = nil) {
        lastSnapshot = Date()
        Task {
            if let cg = await Thumbnailer.shared.image(for: id, maxWidth: 360), let frame = Self.videoArea(cg),
               !Self.isDark(frame) {
                if self.artKey == key { self.usingSnapshot = true; self.artwork = NSImage(cgImage: frame, size: .zero) }
            } else if let host = fallbackHost, self.artKey == key {
                self.loadFavicon(host: host, key: key)
            }
        }
    }

    /// Protected (DRM) video captures as solid black.
    nonisolated private static func isDark(_ img: CGImage) -> Bool {
        let n = 10
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        var bright = 0
        for i in stride(from: 0, to: px.count, by: 4) where Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2]) > 60 { bright += 1 }
        return bright < 4
    }

    /// The middle of the window, where a video sits, as a square-ish crop (drops the toolbar and edges).
    nonisolated private static func videoArea(_ img: CGImage) -> CGImage? {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        let top = h * 0.12
        let side = min(w * 0.8, (h - top) * 0.95)
        let rect = CGRect(x: (w - side * 1.33) / 2, y: top + (h - top - side) / 2, width: min(w, side * 1.33), height: side)
        return img.cropping(to: rect.integral)
    }

    nonisolated private static func youTubeID(_ url: URL) -> String? {
        let host = url.host ?? ""
        if host.hasSuffix("youtu.be") { return url.pathComponents.dropFirst().first }
        guard host.contains("youtube.com") else { return nil }
        if url.path.hasPrefix("/shorts/") { return url.pathComponents.dropFirst(2).first }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
    }

    /// Reads <meta property="og:image"> (or twitter:image) from the page.
    nonisolated private static func previewImage(_ url: URL) async -> URL? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        let html = String(decoding: data.prefix(400_000), as: UTF8.self)
        for pattern in [#"<meta[^>]+(?:property|name)=["'](?:og:image(?::secure_url)?|twitter:image)["'][^>]*content=["']([^"']+)["']"#,
                        #"<meta[^>]+content=["']([^"']+)["'][^>]*(?:property|name)=["'](?:og:image|twitter:image)["']"#] {
            if let r = html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                let tag = String(html[r])
                if let m = tag.range(of: #"content=["']([^"']+)["']"#, options: .regularExpression) {
                    let value = tag[m].dropFirst(9).dropLast().replacingOccurrences(of: "&amp;", with: "&")
                    return URL(string: value, relativeTo: url)?.absoluteURL
                }
            }
        }
        return nil
    }

    private func loadFavicon(host: String, key: String) {
        guard let url = URL(string: "https://\(host)/apple-touch-icon.png") else { return }
        Task {
            let data = try? await URLSession.shared.data(from: url).0
            if self.artKey == key, let img = data.flatMap(NSImage.init(data:)), img.size.width > 16 { self.artwork = img }
        }
    }

    private func loadArtwork(_ t: TrackSnapshot, key: String) {
        if let s = t.artworkURL, let url = URL(string: s) {
            Task {
                let data = try? await URLSession.shared.data(from: url).0
                if self.artKey == key { self.artwork = data.flatMap(NSImage.init(data:)) }
            }
        } else if t.player == "Music" {
            queue.async { [weak self] in
                let data = Self.script("tell application \"Music\" to get raw data of artwork 1 of current track")?.data
                Task { @MainActor in
                    guard let self, self.artKey == key else { return }
                    self.artwork = data.flatMap(NSImage.init(data:))
                }
            }
        } else {
            artwork = nil
        }
    }

    nonisolated private static func script(_ source: String) -> NSAppleEventDescriptor? {
        var err: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&err)
    }

    nonisolated private static func read(_ app: String) -> TrackSnapshot? {
        let extra = app == "Spotify" ? ", artwork url of current track" : ""
        let durationExpr = app == "Spotify" ? "(duration of current track) / 1000" : "duration of current track"
        let src = """
        tell application "\(app)"
            if player state is stopped then return {}
            set s to (player state as text)
            return {s, name of current track, artist of current track, album of current track, \(durationExpr), player position\(extra)}
        end tell
        """
        guard let d = script(src), d.numberOfItems >= 6 else { return nil }
        func str(_ i: Int) -> String { d.atIndex(i)?.stringValue ?? "" }
        func num(_ i: Int) -> Double { Double(str(i).replacingOccurrences(of: ",", with: ".")) ?? d.atIndex(i)?.doubleValue ?? 0 }
        return TrackSnapshot(player: app, playing: str(1) == "playing", title: str(2), artist: str(3), album: str(4),
                             duration: num(5), position: num(6), artworkURL: d.numberOfItems >= 7 ? str(7) : nil)
    }

    func send(_ command: String) {
        guard let player else { return }
        if isBrowser {
            switch command {
            case "playpause": Browsers.mediaKey(Browsers.playPauseKey)
            case "next track": Browsers.mediaKey(Browsers.nextKey)
            case "previous track": Browsers.mediaKey(Browsers.previousKey)
            default: break
            }
            return
        }
        queue.async { _ = Self.script("tell application \"\(player)\" to \(command)") }
        if command == "playpause" { isPlaying.toggle(); position = elapsed(at: Date()); stamp = Date() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.poll() }
    }

    func seek(to fraction: Double) {
        guard !isBrowser else { return }
        let t = max(0, min(1, fraction)) * duration
        position = t
        stamp = Date()
        send("set player position to \(t)")
    }
}

// MARK: - Battery

@MainActor
final class BatteryMonitor: ObservableObject {
    @Published var level = 100
    @Published var charging = false
    @Published var pluggedIn = false
    @Published var hasBattery = false
    @Published var justPluggedIn = false
    private var timer: Timer?

    func start() {
        read()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.read() }
        }
    }

    private func read() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            hasBattery = true
            level = d[kIOPSCurrentCapacityKey] as? Int ?? level
            charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let plugged = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            if plugged && !pluggedIn && timer != nil {
                justPluggedIn = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.justPluggedIn = false }
            }
            pluggedIn = plugged
        }
    }
}

// MARK: - File shelf

@MainActor
final class Shelf: ObservableObject {
    @Published var files: [URL] = []
    private let key = "shelf.paths"

    init() {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        files = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(_ urls: [URL]) {
        for u in urls where !files.contains(u) { files.append(u) }
        save()
    }

    func remove(_ url: URL) { files.removeAll { $0 == url }; save() }
    func clear() { files.removeAll(); save() }

    func airDrop() {
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: files)
    }

    private func save() { UserDefaults.standard.set(files.map(\.path), forKey: key) }
}

// MARK: - Screenshots

/// Spots new screenshots and screen recordings wherever macOS saves them (Desktop, Documents, a custom folder),
/// using the kMDItemIsScreenCapture tag macOS puts on each one. Only files made after Harbor started count.
@MainActor
final class ScreenshotWatcher {
    var onNew: (([URL]) -> Void)?
    private var query: NSMetadataQuery?
    private var seen = Set<String>()

    func setEnabled(_ on: Bool) { on ? start() : stop() }

    private func start() {
        guard query == nil else { return }
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1 AND kMDItemFSCreationDate >= %@", Date() as NSDate)
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        NotificationCenter.default.addObserver(self, selector: #selector(updated(_:)),
                                               name: .NSMetadataQueryDidUpdate, object: q)
        q.start()
        query = q
    }

    private func stop() {
        guard let q = query else { return }
        q.stop()
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: q)
        query = nil
    }

    @objc private func updated(_ note: Notification) {
        let added = (note.userInfo?[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem]) ?? []
        let urls = added.compactMap { $0.value(forAttribute: NSMetadataItemPathKey) as? String }
            .filter { !seen.contains($0) && !($0 as NSString).lastPathComponent.hasPrefix(".")
                      && FileManager.default.fileExists(atPath: $0) }
        seen.formUnion(urls)
        if !urls.isEmpty { onNew?(urls.map { URL(fileURLWithPath: $0) }) }
    }

    /// Dev: pretend these files were just captured.
    func simulate(_ urls: [URL]) { onNew?(urls) }
}

// MARK: - Timer

@MainActor
final class NotchTimer: ObservableObject {
    @Published var endDate: Date?
    @Published var finished = false
    /// Full length of the running timer, for progress rings.
    @Published var total: TimeInterval = 0
    var onFinish: (() -> Void)?
    private var tick: Timer?

    var isRunning: Bool { endDate != nil }

    func remaining(at date: Date) -> TimeInterval { max(0, (endDate ?? date).timeIntervalSince(date)) }

    func start(minutes: Double) {
        endDate = Date().addingTimeInterval(minutes * 60)
        total = minutes * 60
        finished = false
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.check() }
        }
    }

    func add(minutes: Double) {
        if let e = endDate { endDate = e.addingTimeInterval(minutes * 60); total += minutes * 60 } else { start(minutes: minutes) }
    }

    func stop() { endDate = nil; tick?.invalidate(); tick = nil }

    private func check() {
        guard let e = endDate, e <= Date() else { return }
        stop()
        finished = true
        NSSound(named: "Glass")?.play()
        onFinish?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.finished = false }
    }
}

/// Formats seconds as m:ss or h:mm:ss.
func formatClock(_ t: Double) -> String {
    let s = Int(t.rounded(.down))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                     : String(format: "%d:%02d", s / 60, s % 60)
}

// MARK: - Which apps are making sound

import CoreAudio

/// Asks Core Audio which processes are playing sound right now (macOS 14.2+), mapped to their app
/// (a browser's sound comes from a helper process, so it's traced back to the browser).
enum AudioActivity {
    nonisolated static func audibleApps() -> Set<String> {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        var out = Set<String>()
        for id in ids {
            var running: UInt32 = 0, pid: pid_t = 0
            guard read(id, kAudioProcessPropertyIsRunningOutput, &running), running != 0,
                  read(id, kAudioProcessPropertyPID, &pid), pid > 0 else { continue }
            if let b = appBundleID(for: pid) { out.insert(b) }
        }
        return out
    }

    private static func read<T>(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ value: inout T) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0) } == noErr
    }

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }

    /// The app a process belongs to: itself, the app responsible for it, or its parent.
    private static func appBundleID(for pid: pid_t) -> String? {
        var candidates = [pid]
        if let r = responsible?(pid), r > 0 { candidates.append(r) }
        var info = proc_bsdinfo()
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 {
            candidates.append(pid_t(info.pbi_ppid))
        }
        for p in candidates {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular, let b = app.bundleIdentifier {
                return b
            }
        }
        return nil
    }
}
