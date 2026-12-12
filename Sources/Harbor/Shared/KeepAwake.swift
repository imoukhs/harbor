import AppKit
import SwiftUI
import IOKit.ps
import IOKit.pwr_mgt

/// Keeps the Mac from sleeping (like `caffeinate`), for a set time or until you turn it off.
@MainActor
final class KeepAwake: ObservableObject {
    static let shared = KeepAwake()

    /// When it ends; `.distantFuture` means until you turn it off. Nil when off.
    @Published private(set) var until: Date?
    /// When it was turned on, for the time-left ring.
    @Published private(set) var started: Date?
    /// The duration last picked, so the matching chip stays lit. Nil means until turned off.
    @Published private(set) var picked: TimeInterval?
    var isOn: Bool { until != nil }

    static let durations: [(label: String, seconds: TimeInterval?)] = [
        ("15 minutes", 15 * 60), ("1 hour", 3600), ("2 hours", 7200), ("5 hours", 5 * 3600), ("Until turned off", nil),
    ]
    /// Short labels for chips and the Touch Bar.
    static let chips: [(label: String, seconds: TimeInterval?)] = [
        ("15m", 15 * 60), ("30m", 30 * 60), ("1h", 3600), ("2h", 7200), ("5h", 5 * 3600), ("∞", nil),
    ]

    /// 0...1 of the time used up; 0 while it runs until turned off.
    var progress: Double {
        guard let until, let started, until != .distantFuture else { return 0 }
        let total = until.timeIntervalSince(started)
        return total > 0 ? min(1, max(0, Date().timeIntervalSince(started) / total)) : 1
    }

    /// "Awake until 4:35 PM" / "Awake until you turn it off".
    var endsText: String {
        guard let until else { return "Your Mac sleeps as usual" }
        if until == .distantFuture { return "Awake until you turn it off" }
        return "Awake until " + until.formatted(date: .omitted, time: .shortened)
    }

    private var assertion: IOPMAssertionID = 0
    private var timer: Timer?

    /// Starts keeping the Mac awake; `seconds` nil means until turned off.
    func start(_ seconds: TimeInterval?) {
        stopAssertion()
        let display = AppSettings.shared.keepAwakeDisplay
        let type = (display ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString
        guard IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          "Harbor Keep Awake" as CFString, &assertion) == kIOReturnSuccess else { return }
        until = seconds.map { Date().addingTimeInterval($0) } ?? .distantFuture
        if started == nil || !refreshing { started = Date(); picked = seconds }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
            MainActor.assumeIsolated { KeepAwake.shared.check() }
        }
    }

    func stop() {
        stopAssertion()
        timer?.invalidate(); timer = nil
        until = nil
        started = nil
        picked = nil
    }

    /// Adds time to a timed session (or starts one).
    func extend(_ seconds: TimeInterval) {
        guard let until, until != .distantFuture else { start(seconds); return }
        let s = started, p = picked
        refreshing = true
        start(until.timeIntervalSinceNow + seconds)
        refreshing = false
        started = s; picked = p
    }

    private var refreshing = false

    func toggle() { isOn ? stop() : start(nil) }

    /// Re-applies the display choice when it changes in Settings.
    func refresh() {
        guard let until else { return }
        refreshing = true
        start(until == .distantFuture ? nil : max(1, until.timeIntervalSinceNow))
        refreshing = false
    }

    private func check() {
        if let until, until != .distantFuture, Date() >= until { stop(); return }
        objectWillChange.send()
        if AppSettings.shared.keepAwakeBatteryStop, let level = Self.batteryLevel(), level <= 20, !Self.pluggedIn() { stop() }
    }

    private func stopAssertion() {
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
    }

    /// "Until turned off", "45 min left", "1 h 20 min left".
    var remaining: String {
        guard let until else { return "Off" }
        if until == .distantFuture { return "Until turned off" }
        let mins = max(1, Int(until.timeIntervalSinceNow / 60))
        return mins >= 60 ? "\(mins / 60) h \(mins % 60) min left" : "\(mins) min left"
    }

    nonisolated static func batteryLevel() -> Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            if let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
               let cap = d[kIOPSCurrentCapacityKey] as? Int { return cap }
        }
        return nil
    }

    nonisolated static func pluggedIn() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return true }
        return type == kIOPMACPowerKey
    }
}

/// The Keep Awake card: a cup inside a time-left ring, how-long chips, and when it ends.
struct KeepAwakeControls: View {
    @ObservedObject var awake = KeepAwake.shared
    @State private var steam = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            HStack(spacing: 16) {
                Button { awake.toggle() } label: { dial }
                    .buttonStyle(.plain)
                    .help(awake.isOn ? "Turn Keep Awake off" : "Keep your Mac awake until you turn it off")
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(awake.isOn ? "Keeping your Mac awake" : "Keep Awake is off")
                            .font(.system(size: 14, weight: .semibold))
                        if awake.isOn, awake.until != .distantFuture {
                            Text(awake.remaining).font(.system(size: 12)).foregroundStyle(.orange).monospacedDigit()
                        }
                    }
                    Text(awake.endsText).font(.system(size: 12)).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(KeepAwake.chips, id: \.label) { c in chip(c.label, c.seconds) }
                        if awake.isOn, awake.until != .distantFuture {
                            Button("+30m") { awake.extend(30 * 60) }
                                .buttonStyle(ChipStyle(lit: false)).help("Add 30 minutes")
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: awake.isOn ? [Color.orange.opacity(0.22), Color.brown.opacity(0.12)]
                                                            : [Color.primary.opacity(0.05), Color.primary.opacity(0.03)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(awake.isOn ? Color.orange.opacity(0.35) : Color.primary.opacity(0.08)))
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: awake.isOn)
        }
    }

    private var dial: some View {
        ZStack {
            Circle().fill(awake.isOn ? Color.orange.opacity(0.18) : Color.primary.opacity(0.06))
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 4)
            if awake.isOn {
                Circle()
                    .trim(from: 0, to: awake.until == .distantFuture ? 1 : 1 - awake.progress)
                    .stroke(AngularGradient(colors: [.yellow, .orange, .orange], center: .center),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: awake.isOn ? "cup.and.heat.waves.fill" : "cup.and.saucer")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(awake.isOn ? AnyShapeStyle(LinearGradient(colors: [.orange, .brown], startPoint: .top, endPoint: .bottom))
                                            : AnyShapeStyle(Color.secondary))
                .symbolEffect(.pulse, options: .repeating, isActive: awake.isOn)
        }
        .frame(width: 64, height: 64)
        .contentShape(Circle())
    }

    private func chip(_ label: String, _ seconds: TimeInterval?) -> some View {
        Button(label) { awake.start(seconds) }
            .buttonStyle(ChipStyle(lit: awake.isOn && awake.picked == seconds))
            .help(seconds == nil ? "Until you turn it off" : "For " + (KeepAwake.durations.first { $0.seconds == seconds }?.label ?? label))
    }
}

private struct ChipStyle: ButtonStyle {
    let lit: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold)).monospacedDigit()
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(lit ? Color.orange : Color.primary.opacity(configuration.isPressed ? 0.16 : 0.08)))
            .foregroundStyle(lit ? Color.white : Color.primary)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}
