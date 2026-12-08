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
    var isOn: Bool { until != nil }

    static let durations: [(label: String, seconds: TimeInterval?)] = [
        ("15 minutes", 15 * 60), ("1 hour", 3600), ("2 hours", 7200), ("5 hours", 5 * 3600), ("Until turned off", nil),
    ]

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
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { KeepAwake.shared.check() }
        }
    }

    func stop() {
        stopAssertion()
        timer?.invalidate(); timer = nil
        until = nil
    }

    func toggle() { isOn ? stop() : start(nil) }

    /// Re-applies the display choice when it changes in Settings.
    func refresh() {
        guard let until else { return }
        start(until == .distantFuture ? nil : max(1, until.timeIntervalSinceNow))
    }

    private func check() {
        if let until, until != .distantFuture, Date() >= until { stop(); return }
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

/// Off / duration buttons, for Settings.
struct KeepAwakeControls: View {
    @ObservedObject var awake = KeepAwake.shared

    var body: some View {
        HStack {
            // Redrawn every 30 seconds so the time left stays current.
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                Text(awake.isOn ? "On · \(awake.remaining)" : "Off")
                    .foregroundStyle(awake.isOn ? .orange : .secondary)
            }
            Spacer()
            Menu(awake.isOn ? "Change" : "Turn On") {
                ForEach(KeepAwake.durations, id: \.label) { d in
                    Button(d.label) { awake.start(d.seconds) }
                }
            }
            .fixedSize()
            if awake.isOn { Button("Turn Off") { awake.stop() } }
        }
    }
}
