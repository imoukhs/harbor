import AppKit
import Darwin
import SwiftUI

/// Local servers listening on TCP ports (dev servers, databases), with the project folder they run from.
@MainActor
final class PortScanner: ObservableObject {
    static let shared = PortScanner()

    struct Server: Identifiable, Equatable {
        let pid: pid_t
        let name: String          // "Next.js", "postgres", "node"…
        let ports: [Int]
        let folder: String?       // working directory
        let isApp: Bool           // part of a regular app (Spotify, Figma…), hidden unless "Show all"
        var id: pid_t { pid }
        var project: String? { folder.flatMap { $0 == "/" ? nil : ($0 as NSString).lastPathComponent } }
    }

    @Published private(set) var servers: [Server] = []
    @Published private(set) var scanned = false
    @Published var showAll = false
    private var timer: Timer?
    private var users = 0

    var shown: [Server] { showAll ? servers : servers.filter { !$0.isApp } }
    var hiddenCount: Int { servers.count - servers.filter { !$0.isApp }.count }

    func start() {
        users += 1
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        users = max(0, users - 1)
        if users == 0 { timer?.invalidate(); timer = nil }
    }

    func refresh() {
        Task.detached(priority: .utility) {
            let list = Self.scan()
            await MainActor.run {
                if list != self.servers { withAnimation(.easeOut(duration: 0.2)) { self.servers = list } }
                self.scanned = true
            }
        }
    }

    /// SIGTERM, then SIGKILL if it's still there after 2 seconds.
    func kill(_ s: Server) {
        Darwin.kill(s.pid, SIGTERM)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if Darwin.kill(s.pid, 0) == 0 { Darwin.kill(s.pid, SIGKILL) }
            self?.refresh()
        }
        withAnimation { servers.removeAll { $0.pid == s.pid } }
    }

    static func url(_ port: Int) -> URL { URL(string: "http://localhost:\(port)")! }

    // MARK: Scanning (off the main thread)

    nonisolated static func scan() -> [Server] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        var ports: [pid_t: Set<Int>] = [:]
        var names: [pid_t: String] = [:]
        var pid: pid_t = 0
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p": pid = pid_t(value) ?? 0
            case "c": names[pid] = value
            case "n":
                if let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]) {
                    ports[pid, default: []].insert(port)
                }
            default: break
            }
        }

        let me = getpid()
        return ports.compactMap { pid, set -> Server? in
            guard pid != me else { return nil }
            let path = executablePath(pid) ?? ""
            if path.hasPrefix("/System/") || path.hasPrefix("/usr/libexec/") || path.hasPrefix("/usr/sbin/") { return nil }
            let args = arguments(pid)
            // Inside a regular app (not a language runtime like Python.framework/…/Python.app).
            let inApp = path.contains(".app/Contents/") && !path.contains(".framework/")
                && !devApps.contains { path.contains($0) }
            return Server(pid: pid, name: label(args: args, fallback: names[pid] ?? "?"),
                          ports: set.sorted(), folder: workingDirectory(pid), isApp: inApp)
        }
        .sorted { ($0.isApp ? 1 : 0, $0.ports.first ?? 0) < ($1.isApp ? 1 : 0, $1.ports.first ?? 0) }
    }

    /// Apps whose servers are dev tools, so they count as dev servers.
    nonisolated private static let devApps = ["Docker.app", "Postgres.app", "OrbStack.app", "Xcode.app", "Visual Studio Code.app", "Cursor.app", "Ollama.app", "LM Studio.app"]

    /// A friendly name from the command line: "Next.js" rather than "node".
    nonisolated static func label(args: [String], fallback: String) -> String {
        let line = args.joined(separator: " ").lowercased()
        let known: [(String, String)] = [
            ("next", "Next.js"), ("vite", "Vite"), ("expo", "Expo"), ("metro", "Metro"), ("react-scripts", "React"),
            ("astro", "Astro"), ("nuxt", "Nuxt"), ("remix", "Remix"), ("svelte-kit", "SvelteKit"), ("wrangler", "Wrangler"),
            ("vercel", "Vercel"), ("firebase", "Firebase"), ("supabase", "Supabase"), ("storybook", "Storybook"),
            ("webpack", "webpack"), ("nest", "NestJS"), ("uvicorn", "Uvicorn"), ("gunicorn", "Gunicorn"),
            ("manage.py", "Django"), ("flask", "Flask"), ("http.server", "Python server"), ("rails", "Rails"),
            ("jupyter", "Jupyter"), ("ollama", "Ollama"),
        ]
        for (needle, name) in known where line.contains("/\(needle)") || line.contains(" \(needle)") || line.hasPrefix(needle) {
            return name
        }
        return fallback
    }

    nonisolated static func executablePath(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
    }

    nonisolated static func workingDirectory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            let s = String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            return s.isEmpty ? nil : s
        }
    }

    nonisolated static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
        let argc = buf.withUnsafeBytes { Int($0.load(as: Int32.self)) }
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }      // executable path
        while i < size, buf[i] == 0 { i += 1 }      // padding
        var args: [String] = []
        while i < size, args.count < argc {
            let start = i
            while i < size, buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }
}

// MARK: - Notch tab

struct PortsTab: View {
    @ObservedObject var scanner = PortScanner.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Local servers").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                Spacer()
                if scanner.hiddenCount > 0 {
                    Button(scanner.showAll ? "Dev only" : "Show apps (\(scanner.hiddenCount))") {
                        withAnimation { scanner.showAll.toggle() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                }
            }
            if scanner.shown.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "powerplug").font(.system(size: 22))
                    Text(scanner.scanned ? "No local servers running" : "Looking…").font(.system(size: 12.5, weight: .medium))
                    Text("Start a dev server and it shows up here.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
                }
                .foregroundStyle(.white.opacity(0.55))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 4) { ForEach(scanner.shown) { ServerRow(server: $0) } }
                }
                .scrollIndicators(.never)
            }
        }
        .onAppear { scanner.start() }
        .onDisappear { scanner.stop() }
    }
}

private struct ServerRow: View {
    let server: PortScanner.Server
    @ObservedObject var scanner = PortScanner.shared
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Color.green).frame(width: 7, height: 7).shadow(color: .green.opacity(0.7), radius: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(server.project ?? server.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Text(server.project == nil ? "pid \(server.pid)" : server.name)
                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                ForEach(server.ports.prefix(3), id: \.self) { port in
                    Button { NSWorkspace.shared.open(PortScanner.url(port)) } label: {
                        Text(":\(String(port))").font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.blue.opacity(0.35)))
                    }
                    .buttonStyle(.plain)
                    .help("Open localhost:\(String(port)) in your browser")
                }
                if server.ports.count > 3 {
                    Text("+\(server.ports.count - 3)").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                }
            }
            Button { scanner.kill(server) } label: {
                Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 22)
                    .background(Capsule().fill(Color.red.opacity(hovering ? 0.75 : 0.3)))
            }
            .buttonStyle(.plain)
            .help("Stop this server")
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hovering ? 0.09 : 0.05)))
        .onHover { hovering = $0 }
        .contextMenu {
            if let port = server.ports.first {
                Button("Open localhost:\(String(port))") { NSWorkspace.shared.open(PortScanner.url(port)) }
                Button("Copy URL") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(PortScanner.url(port).absoluteString, forType: .string)
                }
            }
            if let folder = server.folder, folder != "/" {
                Button("Show Folder in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)]) }
            }
            Divider()
            Button("Stop Server") { scanner.kill(server) }
        }
    }
}
