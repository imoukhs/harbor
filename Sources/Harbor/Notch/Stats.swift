import AppKit
import Darwin
import SwiftUI

/// Live CPU, memory and network use, sampled only while the Stats tab is showing.
@MainActor
final class SystemStats: ObservableObject {
    static let shared = SystemStats()

    struct Proc: Identifiable, Equatable {
        let pid: pid_t
        let name: String
        let cpu: Double
        let memory: Int64
        var id: pid_t { pid }
    }

    @Published var cpu: Double = 0            // 0...1, all cores
    @Published var memoryUsed: Int64 = 0
    @Published var memoryTotal = Int64(ProcessInfo.processInfo.physicalMemory)
    @Published var download: Double = 0       // bytes per second
    @Published var upload: Double = 0
    @Published var top: [Proc] = []

    private var timer: Timer?
    private var users = 0
    private var lastTicks: [UInt32] = []
    private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?

    func start() {
        users += 1
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            MainActor.assumeIsolated { SystemStats.shared.sample() }
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        timer?.invalidate(); timer = nil
        lastTicks = []; lastNet = nil
    }

    private func sample() {
        cpu = readCPU() ?? cpu
        memoryUsed = Self.readMemory() ?? memoryUsed
        readNetwork()
        DispatchQueue.global(qos: .utility).async {
            let procs = Self.readTop()
            Task { @MainActor in SystemStats.shared.top = procs }
        }
    }

    private func readCPU() -> Double? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)) }
        let ticks = (0..<Int(infoCount)).map { UInt32(bitPattern: info[$0]) }
        defer { lastTicks = ticks }
        guard lastTicks.count == ticks.count else { return nil }
        var busy: UInt64 = 0, total: UInt64 = 0
        let states = Int(CPU_STATE_MAX)
        for core in 0..<Int(count) {
            for s in 0..<states {
                let d = UInt64(ticks[core * states + s] &- lastTicks[core * states + s])
                total += d
                if s != Int(CPU_STATE_IDLE) { busy += d }
            }
        }
        return total > 0 ? Double(busy) / Double(total) : nil
    }

    /// App memory + wired + compressed: close to what Activity Monitor calls "Memory Used".
    private static func readMemory() -> Int64? {
        var stats = vm_statistics64()
        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        guard ok == KERN_SUCCESS else { return nil }
        let page = Int64(vm_kernel_page_size)
        let app = Int64(stats.internal_page_count) - Int64(stats.purgeable_count)
        return (app + Int64(stats.wire_count) + Int64(stats.compressor_page_count)) * page
    }

    private func readNetwork() {
        var rx: UInt64 = 0, tx: UInt64 = 0
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let first = addrs else { return }
        defer { freeifaddrs(addrs) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let a = p {
            let name = String(cString: a.pointee.ifa_name)
            if a.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), (name.hasPrefix("en") || name.hasPrefix("pdp_ip")),
               let data = a.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                rx += UInt64(data.pointee.ifi_ibytes)
                tx += UInt64(data.pointee.ifi_obytes)
            }
            p = a.pointee.ifa_next
        }
        let now = Date()
        if let last = lastNet, rx >= last.rx, tx >= last.tx {
            let dt = max(0.1, now.timeIntervalSince(last.at))
            download = Double(rx - last.rx) / dt
            upload = Double(tx - last.tx) / dt
        }
        lastNet = (rx, tx, now)
    }

    /// The busiest apps right now, from `ps`. Helper processes count toward the app they belong
    /// to (Chrome's renderers are Chrome); CPU is a share of the whole Mac, like the gauge.
    nonisolated private static func readTop() -> [Proc] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-Ao", "pid=,pcpu=,rss=,comm="]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let own = ProcessInfo.processInfo.processIdentifier
        let cores = Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
        struct Group { var pid: pid_t; var name: String; var cpu: Double; var memory: Int64; var appPath: String? }
        var groups: [String: Group] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = pid_t(parts[0]), let cpu = Double(parts[1]), let rss = Int64(parts[2]),
                  pid != own else { continue }
            let path = String(parts[3])
            // The outermost .app the executable lives in.
            var appPath: String?
            if let r = path.range(of: ".app/") { appPath = String(path[..<r.lowerBound]) + ".app" }
            let key = appPath ?? path
            let name = appPath.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
                ?? (path as NSString).lastPathComponent
            if name == "ps" { continue }
            var g = groups[key] ?? Group(pid: pid, name: name, cpu: 0, memory: 0, appPath: appPath)
            g.cpu += cpu / cores
            g.memory += rss * 1024
            groups[key] = g
        }
        return groups.values.sorted { $0.cpu > $1.cpu }.prefix(4).map { g in
            // Point at the app's main process so the icon and Quit button work.
            var pid = g.pid
            if let path = g.appPath, let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == path }) {
                pid = app.processIdentifier
            }
            return Proc(pid: pid, name: g.name, cpu: g.cpu, memory: g.memory)
        }
    }
}

func formatRate(_ bytesPerSecond: Double) -> String {
    if bytesPerSecond < 1024 { return "0 KB/s" }
    return ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
}

struct StatsTab: View {
    @ObservedObject var stats = SystemStats.shared

    var body: some View {
        HStack(spacing: 22) {
            HStack(spacing: 18) {
                Gauge(title: "CPU", value: stats.cpu, label: "\(Int((stats.cpu * 100).rounded()))%", color: .green)
                Gauge(title: "Memory", value: Double(stats.memoryUsed) / Double(max(1, stats.memoryTotal)),
                      label: String(format: "%.1f GB", Double(stats.memoryUsed) / 1_073_741_824), color: .blue)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Network").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                    Label(formatRate(stats.download), systemImage: "arrow.down")
                    Label(formatRate(stats.upload), systemImage: "arrow.up")
                }
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .frame(width: 92, alignment: .leading)
            }
            Divider().overlay(Color.white.opacity(0.12))
            VStack(alignment: .leading, spacing: 5) {
                Text("Busiest right now").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                ForEach(stats.top) { ProcRow(proc: $0) }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { stats.start() }
        .onDisappear { stats.stop() }
    }
}

private struct Gauge: View {
    let title: String
    let value: Double
    let label: String
    let color: Color

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.1), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: min(1, max(0.01, value)))
                    .stroke(value > 0.85 ? Color.red : color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: value)
                Text(label).font(.system(size: 11.5, weight: .semibold).monospacedDigit())
            }
            .frame(width: 62, height: 62)
            Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
        }
    }
}

private struct ProcRow: View {
    let proc: SystemStats.Proc
    @State private var hovering = false

    var body: some View {
        let app = NSRunningApplication(processIdentifier: proc.pid)
        HStack(spacing: 8) {
            if let icon = app?.icon {
                Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            } else {
                Image(systemName: "gearshape").font(.system(size: 11)).frame(width: 16, height: 16).foregroundStyle(.white.opacity(0.5))
            }
            Text(app?.localizedName ?? proc.name).font(.system(size: 12)).lineLimit(1)
            Spacer(minLength: 4)
            Text(String(format: "%.0f%%", proc.cpu)).font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(proc.cpu > 50 ? .red : .white.opacity(0.75))
            // Only apps you can see can be quit from here; system processes are left alone.
            if let app, app.activationPolicy == .regular {
                Button { app.terminate() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(hovering ? 0.9 : 0.35))
                    .help("Quit \(app.localizedName ?? "")")
            } else {
                Color.clear.frame(width: 13, height: 13)
            }
        }
        .onHover { hovering = $0 }
    }
}
