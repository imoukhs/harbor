import AppKit
import SwiftUI

/// Checks GitHub Releases for a newer Harbor and installs it in place.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    static let repo = "imoukhs/harbor"

    struct Release: Equatable {
        let version: String
        let notes: String
        let download: URL
        let page: URL
    }

    enum State: Equatable {
        case idle, checking, upToDate, available(Release), installing, failed(String)
    }

    @Published var state: State = .idle
    @AppStorage("updates.autoCheck") var autoCheck = true
    @AppStorage("updates.lastCheck") private var lastCheck: Double = 0

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var available: Release? { if case .available(let r) = state { r } else { nil } }

    /// Checks at most once a day, shortly after launch.
    func startAutomaticChecks() {
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            MainActor.assumeIsolated { Updater.shared.checkIfDue() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self.checkIfDue() }
    }

    private func checkIfDue() {
        guard autoCheck, Date().timeIntervalSince1970 - lastCheck > 86_400 else { return }
        Task { await check() }
    }

    func check() async {
        state = .checking
        lastCheck = Date().timeIntervalSince1970
        do {
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("Harbor-Updater", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: req)
            if (response as? HTTPURLResponse)?.statusCode == 404 { state = .upToDate; return } // no releases yet
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  let page = (json["html_url"] as? String).flatMap(URL.init(string:)),
                  let assets = json["assets"] as? [[String: Any]],
                  let zip = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".zip") == true }),
                  let url = (zip["browser_download_url"] as? String).flatMap(URL.init(string:))
            else { state = .failed("Couldn't read the latest release."); return }
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            if Self.isNewer(version, than: Self.currentVersion) {
                state = .available(Release(version: version, notes: json["body"] as? String ?? "", download: url, page: page))
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed("No connection to GitHub.")
        }
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Downloads the release, swaps it in for the running app and relaunches.
    func install(_ release: Release) async {
        state = .installing
        do {
            let (zip, _) = try await URLSession.shared.download(from: release.download)
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("harbor-update-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
            let newApp = work.appendingPathComponent("Harbor.app")
            guard FileManager.default.fileExists(atPath: newApp.appendingPathComponent("Contents/MacOS/Harbor").path) else {
                state = .failed("The download didn't contain Harbor.app."); return
            }
            let target = Bundle.main.bundleURL
            // Replace the app once this process has quit, then reopen it.
            let script = """
            while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
            /bin/rm -rf "\(target.path)"
            /usr/bin/ditto "\(newApp.path)" "\(target.path)"
            /usr/bin/xattr -dr com.apple.quarantine "\(target.path)" 2>/dev/null
            /usr/bin/open "\(target.path)"
            /bin/rm -rf "\(work.path)"
            """
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", script]
            try p.run()
            NSApp.terminate(nil)
        } catch {
            state = .failed("Update failed: \(error.localizedDescription)")
        }
    }

    private func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw CocoaError(.fileReadCorruptFile) }
    }
}

/// Settings section for updates (shown on the About page).
struct UpdatesSection: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        Section("Updates") {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(statusText).fontWeight(.medium)
                    Text("You have version \(Updater.currentVersion)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let r = updater.available {
                    Button("Release Notes") { NSWorkspace.shared.open(r.page) }
                    Button("Install \(r.version)") { Task { await updater.install(r) } }.buttonStyle(.borderedProminent)
                } else if updater.state == .checking || updater.state == .installing {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Check Now") { Task { await updater.check() } }
                }
            }
            Toggle("Check for updates automatically", isOn: $updater.autoCheck)
        }
    }

    private var statusText: String {
        switch updater.state {
        case .idle: "Updates"
        case .checking: "Checking…"
        case .upToDate: "Harbor is up to date"
        case .available(let r): "Harbor \(r.version) is available"
        case .installing: "Installing… Harbor will reopen"
        case .failed(let msg): msg
        }
    }
}

/// Banner on the Home page when an update is ready.
struct UpdateBanner: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        if let r = updater.available {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 22)).foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Harbor \(r.version) is available").fontWeight(.semibold)
                    Text("You have \(Updater.currentVersion).").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("What's New") { NSWorkspace.shared.open(r.page) }
                Button(updater.state == .installing ? "Installing…" : "Update Now") { Task { await updater.install(r) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(updater.state == .installing)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.blue.opacity(0.12)))
        }
    }
}
